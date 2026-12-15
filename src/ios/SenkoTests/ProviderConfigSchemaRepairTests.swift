import XCTest
import SQLite3
@testable import Senko

@MainActor
final class ProviderConfigSchemaRepairTests: XCTestCase {
    private func withDatabase(_ run: @MainActor (ProviderConfigDB, OpaquePointer, URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("providers.db")
        let store = try ProviderConfigDB(url: url)
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        try await run(store, db, url)
    }

    private func sql(_ db: OpaquePointer, _ text: String) throws {
        guard sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SchemaFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func rows(_ db: OpaquePointer, _ query: String) throws -> [[String?]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw NSError(domain: "SchemaFixture", code: 2) }
        var result: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_text(statement, column).map { String(cString: $0) }
            })
        }
        return result
    }

    private func groupConfig() -> ProviderConfig {
        var config = ProviderConfig.empty
        config.modelGroups = [ModelGroup(id: "group", name: "First group", memberEntryIds: ["member"],
            addedMembers: ["member": Date(timeIntervalSince1970: 1)], removedMembers: ["gone": Date(timeIntervalSince1970: 2)])]
        return config
    }

    func testFreshDatabaseHasCompleteGroupColumnsBeforeAnyRead() async throws {
        try await withDatabase { _, db, _ in
            let columns = try self.rows(db, "PRAGMA table_info(provider_model_groups)")
            for name in ["removed_members_json", "added_members_json"] {
                let column = try XCTUnwrap(columns.first { $0[1] == name })
                XCTAssertEqual(column[2], "TEXT")
                XCTAssertEqual(column[3], "1")
                XCTAssertEqual(column[4], "'{}'")
            }
            XCTAssertEqual(try self.rows(db, "PRAGMA user_version"), [["2"]])
            XCTAssertEqual(ProviderConfigDB.schemaVersion, 2)
        }
    }

    func testFirstInboundGroupWritePersistsWithoutReadRepair() async throws {
        try await withDatabase { store, db, _ in
            let saved = await store.upsertGroupFromInbound(id: "group", name: "First group", strategy: "fallback", fallbackStrategy: "limited",
                defaultThinkingLevel: nil, contextLimitTokens: nil, contextLimitRemembered: nil,
                memberEntryIdsJson: "[\"member\"]", sortOrder: 0, updatedAt: 1, extrasJson: nil,
                inboundAddedMembers: ["member": Date(timeIntervalSince1970: 1)])
            XCTAssertTrue(saved)
            XCTAssertEqual(try self.rows(db, "SELECT id,member_entry_ids_json FROM provider_model_groups"), [["group", "[\"member\"]"]])
        }
    }

    func testFirstBulkGroupSavePersistsWithoutReadRepair() async throws {
        try await withDatabase { store, db, _ in
            await store.bulkReplace(from: self.groupConfig())
            XCTAssertEqual(try self.rows(db, "SELECT id,member_entry_ids_json FROM provider_model_groups"), [["group", "[\"member\"]"]])
        }
    }

    func testFirstLegacyJSONMigrationPreservesGroupsAndTimestamps() async throws {
        try await withDatabase { store, db, url in
            let jsonURL = url.appendingPathExtension("json")
            try JSONEncoder().encode(self.groupConfig()).write(to: jsonURL)
            let migrated = await store.migrateFromLegacyJSON(at: jsonURL)
            XCTAssertTrue(migrated)
            XCTAssertEqual(try self.rows(db, "SELECT id,member_entry_ids_json FROM provider_model_groups"), [["group", "[\"member\"]"]])
            let hydrated = await store.dumpProviderConfig()
            XCTAssertEqual(hydrated.modelGroups, self.groupConfig().modelGroups)
        }
    }

    func testPartialColumnsRepairAcrossLegacyCurrentAndFutureVersionsWithoutDataLoss() async throws {
        let repairs = [("provider_instances", "custom_user_agent"), ("provider_instances", "azure_mode"),
                       ("provider_model_groups", "removed_members_json"), ("provider_model_groups", "added_members_json")]
        for version in [0, 1, 2, 7] {
            for mask in 0..<16 {
                try await withDatabase { seed, db, url in
                    _ = try await seed.testLoadAllGroupRows() // Establish a complete fixture even against the original implementation.
                    try self.sql(db, """
                        INSERT INTO provider_instances(id,label,provider_type,created_at,updated_at,custom_user_agent,azure_mode)
                        VALUES ('p','Provider','future-provider',1,2,'Custom UA',1);
                        ALTER TABLE provider_instances ADD COLUMN future_field TEXT;
                        UPDATE provider_instances SET future_field='keep';
                        INSERT INTO provider_model_groups(id,name,strategy,fallback_strategy,member_entry_ids_json,updated_at,removed_members_json,added_members_json)
                        VALUES ('g','Group','fallback','limited','["member"]',2,'{"gone":4}','{"member":3}');
                        INSERT INTO provider_agent_loop_ids VALUES ('entry','selected',0);
                        INSERT INTO provider_thinking_rules(id,instance_id,sort_order,scope_kind,wire_format_json) VALUES ('rule','p',0,'allModels','future');
                        PRAGMA user_version=\(version);
                        """)
                    for (bit, repair) in repairs.enumerated() where mask & (1 << bit) != 0 {
                        try self.sql(db, "ALTER TABLE \(repair.0) DROP COLUMN \(repair.1)")
                    }
                    if mask%2==0 { try self.sql(db, "DROP TABLE provider_agent_loop_ids; DROP TABLE provider_thinking_rules") }
                    let reopened = try ProviderConfigDB(url: url)
                    XCTAssertEqual(try self.rows(db, "PRAGMA user_version"), [[String(max(version, 2))]])
                    XCTAssertEqual(try self.rows(db, "SELECT id,label,provider_type,custom_user_agent,azure_mode,future_field FROM provider_instances"),
                        [["p","Provider","future-provider",mask & 1 == 0 ? "Custom UA" : nil,mask & 2 == 0 ? "1" : "0","keep"]])
                    XCTAssertEqual(try self.rows(db, "SELECT id,name,member_entry_ids_json,removed_members_json,added_members_json FROM provider_model_groups"),
                        [["g","Group","[\"member\"]",mask & 4 == 0 ? "{\"gone\":4}" : "{}",mask & 8 == 0 ? "{\"member\":3}" : "{}"]])
                    let snapshot = await reopened.dumpProviderConfig()
                    XCTAssertEqual(snapshot.modelGroups.count, 1)
                    XCTAssertEqual(snapshot.agentLoopModelEntryIds, mask%2==0 ? [] : ["selected"])
                    XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_thinking_rules"), mask%2==0 ? [] : [["rule"]])
                }
            }
        }
    }

    func testRepeatedOpenDoesNotChangeSchemaOrGroupMaps() async throws {
        try await withDatabase { seed, db, url in
            _ = try await seed.testLoadAllGroupRows()
            await seed.bulkReplace(from: self.groupConfig())
            let schemaVersion = try self.rows(db, "PRAGMA schema_version")
            let schema = try self.rows(db, "SELECT type,name,sql FROM sqlite_master ORDER BY type,name")
            for _ in 0..<3 {
                let reopened = try ProviderConfigDB(url: url)
                let config = await reopened.dumpProviderConfig()
                XCTAssertEqual(config.modelGroups, self.groupConfig().modelGroups)
                XCTAssertEqual(try self.rows(db, "PRAGMA schema_version"), schemaVersion)
                XCTAssertEqual(try self.rows(db, "SELECT type,name,sql FROM sqlite_master ORDER BY type,name"), schema)
            }
        }
    }

    func testLockedRepairLeavesGroupReadableAndNextOpenRepairsIt() async throws {
        try await withDatabase { seed, db, url in
            _ = try await seed.testLoadAllGroupRows()
            await seed.bulkReplace(from: self.groupConfig())
            try self.sql(db, "ALTER TABLE provider_model_groups DROP COLUMN added_members_json; BEGIN IMMEDIATE")
            let locked = try ProviderConfigDB(url: url)
            let groups = try await locked.testLoadAllGroupRows()
            XCTAssertEqual(groups.first?["id"] as? String, "group")
            XCTAssertEqual(groups.first?["added_members_json"] as? String, "{}")
            try self.sql(db, "ROLLBACK")
            let repaired = try ProviderConfigDB(url: url)
            let config = await repaired.dumpProviderConfig()
            XCTAssertEqual(config.modelGroups.first?.id, "group")
            XCTAssertEqual(try self.rows(db, "SELECT added_members_json FROM provider_model_groups"), [["{}"]])
        }
    }

    func testReadOnlyViewKeepsCoreGroupFallbackDuringOpen() async throws {
        try await withDatabase { seed, db, url in
            _ = try await seed.testLoadAllGroupRows()
            await seed.bulkReplace(from: self.groupConfig())
            try self.sql(db, """
                ALTER TABLE provider_model_groups RENAME TO saved_groups;
                CREATE VIEW provider_model_groups AS SELECT id,name,strategy,fallback_strategy,default_thinking_level,
                    context_limit_tokens,context_limit_remembered,member_entry_ids_json,sort_order,updated_at,extras_json FROM saved_groups;
                """)
            let reopened = try ProviderConfigDB(url: url)
            let groups = try await reopened.testLoadAllGroupRows()
            XCTAssertEqual(groups.first?["id"] as? String, "group")
            XCTAssertEqual(groups.first?["removed_members_json"] as? String, "{}")
            XCTAssertEqual(try self.rows(db, "SELECT added_members_json,removed_members_json FROM saved_groups"), [["{\"member\":1}", "{\"gone\":2}"]])
        }
    }
}
