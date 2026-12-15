import XCTest
import SQLite3
@testable import Senko

@MainActor
final class ProviderConfigRowReadTests: XCTestCase {
    private func withDatabase(_ run: @MainActor (ProviderConfigDB, OpaquePointer) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("providers.db")
        let store = try ProviderConfigDB(url: url)
        // Existing fresh-database behavior adds group tombstone columns on first read.
        _ = try await store.testLoadAllGroupRows()
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let connection = try XCTUnwrap(handle)
        defer { sqlite3_close(connection) }
        try await run(store, connection)
    }

    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &error)
        defer { sqlite3_free(error) }
        guard result == SQLITE_OK else {
            throw NSError(domain: "ProviderConfigRowReadTests", code: Int(result), userInfo: [
                NSLocalizedDescriptionKey: error.map { String(cString: $0) } ?? sql,
            ])
        }
    }

    private func insertInstance(_ db: OpaquePointer, id: String, order: Int = 0, created: Int = 0) throws {
        let escaped = id.replacingOccurrences(of: "'", with: "''")
        try execute(db, """
            INSERT INTO provider_instances(id, label, provider_type, sort_order, created_at, updated_at)
            VALUES ('\(escaped)', 'label', 'future-provider', \(order), \(created), 12.5)
            """)
    }

    func testInstanceColumnsRetainNullEmptyBooleanAndNumericPolicies() async throws {
        try await withDatabase { store, db in
            try self.insertInstance(db, id: "instance")
            try self.execute(db, """
                UPDATE provider_instances SET credential_type = '', custom_base_url = 'https://例.example',
                    append_v1_suffix = -2, image_endpoint_mode = '', image_endpoint_resolved = 'future',
                    is_enabled = 0, sort_order = 2147483648, secret_blob = 'secret', secret_kind = NULL,
                    secret_updated_at = 0.125, extras_json = '{"future":true}', custom_user_agent = '', azure_mode = 9
                """)
            let rows = try await store.testLoadAllInstanceRows()
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.count, 18)
            XCTAssertEqual(row["id"] as? String, "instance")
            XCTAssertEqual(row["provider_type"] as? String, "future-provider")
            XCTAssertNotNil(row["credential_type"])
            XCTAssertNil(row["credential_type"] as? String)
            XCTAssertNil(row["secret_kind"] as? String)
            XCTAssertNil(row["custom_user_agent"] as? String)
            XCTAssertEqual(row["custom_base_url"] as? String, "https://例.example")
            XCTAssertEqual(row["append_v1_suffix"] as? Bool, true)
            XCTAssertEqual(row["is_enabled"] as? Bool, false)
            XCTAssertEqual(row["azure_mode"] as? Bool, true)
            XCTAssertEqual(row["sort_order"] as? Int, Int(Int32.min))
            XCTAssertEqual(row["secret_updated_at"] as? Double, 0.125)
            XCTAssertEqual(row["updated_at"] as? Double, 12.5)
            XCTAssertEqual(row["extras_json"] as? String, "{\"future\":true}")
        }
    }

    func testBulkOrderingAndUUIDSingleReads() async throws {
        try await withDatabase { store, db in
            let first = "11111111-1111-4111-8111-111111111111"
            let second = "22222222-2222-4222-8222-222222222222"
            let third = "33333333-3333-4333-8333-333333333333"
            try self.insertInstance(db, id: third, order: 1, created: 0)
            try self.insertInstance(db, id: second, order: 0, created: 2)
            try self.insertInstance(db, id: first, order: 0, created: 1)
            let rows = try await store.testLoadAllInstanceRows()
            XCTAssertEqual(rows.compactMap { $0["id"] as? String }, [first, second, third])
            for id in [first, second, third] {
                let row = try await store.testInstanceRow(id: id)
                XCTAssertEqual(row?["id"] as? String, id)
                XCTAssertEqual(row?.count, rows.first?.count)
            }
            let absent = try await store.testInstanceRow(id: UUID().uuidString)
            XCTAssertNil(absent)
        }
    }

    func testNonUUIDLookupPreservesCanonicalEqualityAndFirstRowOrder() async throws {
        try await withDatabase { store, db in
            try self.insertInstance(db, id: "caf\u{00e9}", order: 2)
            try self.insertInstance(db, id: "cafe\u{0301}", order: 1)
            try self.execute(db, "UPDATE provider_instances SET label = id")
            let row = try await store.testInstanceRow(id: "caf\u{00e9}")
            XCTAssertEqual(Array((row?["label"] as? String ?? "").utf8), Array("cafe\u{0301}".utf8))
            let missing = try await store.testInstanceRow(id: "' OR 1=1 --")
            XCTAssertNil(missing)
        }
    }

    func testEntryProjectionOrderingAndOpaqueJSON() async throws {
        try await withDatabase { store, db in
            try self.execute(db, """
                INSERT INTO provider_model_entries
                    (id, provider_instance_id, base_model_json, overrides_json, is_custom, is_hidden,
                     user_modified_at, sort_order, updated_at, extras_json)
                VALUES ('third', 'b', 'unreadable', NULL, 0, 0, NULL, 0, 1, NULL),
                       ('second', 'a', '{"unknown":1}', '', 0, 3, 0.5, 1, 2, ''),
                       ('first', 'a', '[]', '{"override":true}', 2, 0, NULL, -1, 3, 'future')
                """)
            let rows = try await store.testLoadAllEntryRows()
            XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["first", "second", "third"])
            XCTAssertEqual(rows[0].count, 10)
            XCTAssertEqual(rows[0]["is_custom"] as? Bool, true)
            XCTAssertEqual(rows[1]["is_hidden"] as? Bool, true)
            XCTAssertNil(rows[1]["overrides_json"] as? String)
            XCTAssertEqual(rows[1]["user_modified_at"] as? Double, 0.5)
            let row = try await store.testEntryRow(id: "third")
            XCTAssertEqual(row?["base_model_json"] as? String, "unreadable")
            let missing = try await store.testEntryRow(id: "missing")
            XCTAssertNil(missing)
        }
    }

    func testGroupProjectionPreserves64BitLimitsAndTombstoneText() async throws {
        try await withDatabase { store, db in
            try self.execute(db, """
                INSERT INTO provider_model_groups
                    (id, name, strategy, fallback_strategy, default_thinking_level, context_limit_tokens,
                     context_limit_remembered, member_entry_ids_json, sort_order, updated_at, extras_json,
                     removed_members_json, added_members_json)
                VALUES ('second', 'name', 'future', 'future', '', 9223372036854775807,
                        -9223372036854775808, 'unreadable', 1, 0.25, '', 'future', ''),
                       ('first', 'other', 'fallback', 'limited', NULL, NULL, NULL, '[]', 0, 1, NULL, '{}', '{}')
                """)
            let rows = try await store.testLoadAllGroupRows()
            XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["first", "second"])
            let loaded = try await store.testGroupRow(id: "second")
            let row = try XCTUnwrap(loaded)
            XCTAssertEqual(row.count, 13)
            XCTAssertEqual(row["context_limit_tokens"] as? Int, Int.max)
            XCTAssertEqual(row["context_limit_remembered"] as? Int, Int.min)
            XCTAssertNil(row["default_thinking_level"] as? String)
            XCTAssertEqual(row["removed_members_json"] as? String, "future")
            XCTAssertEqual(row["added_members_json"] as? String, "")
            XCTAssertNil(rows[0]["context_limit_tokens"] as? Int)
        }
    }

    func testGroupReadRepairsPartialMigrationForBulkAndSingleQueries() async throws {
        for single in [false, true] {
            try await withDatabase { store, db in
                try self.execute(db, """
                    ALTER TABLE provider_model_groups DROP COLUMN added_members_json;
                    INSERT INTO provider_model_groups(id, name, strategy, fallback_strategy, member_entry_ids_json,
                        updated_at, removed_members_json) VALUES ('group', 'name', 'fallback', 'limited', '[]', 1, '{"a":2}')
                    """)
                let rows: [ProviderConfigTestRow]
                if single { rows = try await store.testGroupRow(id: "group").map { [$0] } ?? [] }
                else { rows = try await store.testLoadAllGroupRows() }
                XCTAssertEqual(rows.count, 1)
                XCTAssertEqual(rows[0]["removed_members_json"] as? String, "{\"a\":2}")
                XCTAssertEqual(rows[0]["added_members_json"] as? String, "{}")
                // The repair is persisted, not merely supplied by the decoder.
                try self.execute(db, "UPDATE provider_model_groups SET added_members_json = '{\"b\":3}'")
            }
        }
    }

    func testUnrepairableGroupViewFallsBackToCoreForBulkAndSingleReads() async throws {
        try await withDatabase { store, db in
            try self.execute(db, """
                DROP TABLE provider_model_groups;
                CREATE VIEW provider_model_groups AS SELECT 'group' AS id, 'name' AS name,
                    'fallback' AS strategy, 'limited' AS fallback_strategy, NULL AS default_thinking_level,
                    NULL AS context_limit_tokens, NULL AS context_limit_remembered, '[]' AS member_entry_ids_json,
                    0 AS sort_order, 1.5 AS updated_at, NULL AS extras_json
                """)
            let all = try await store.testLoadAllGroupRows()
            let one = try await store.testGroupRow(id: "group")
            XCTAssertEqual(all.count, 1)
            XCTAssertEqual(one?["name"] as? String, "name")
            XCTAssertEqual(one?["removed_members_json"] as? String, "{}")
            XCTAssertEqual(one?["added_members_json"] as? String, "{}")
            let missing = try await store.testGroupRow(id: "missing")
            XCTAssertNil(missing)
        }
    }

    func testUUIDEntryAndGroupLookupsAndNullTombstones() async throws {
        try await withDatabase { store, db in
            let id = "44444444-4444-4444-8444-444444444444"
            try self.execute(db, """
                INSERT INTO provider_model_entries(id, provider_instance_id, base_model_json, updated_at)
                VALUES ('\(id)', 'provider', '{"unknown":1}', 1);
                DROP TABLE provider_model_groups;
                CREATE VIEW provider_model_groups AS SELECT '\(id)' AS id, 'name' AS name,
                    'fallback' AS strategy, 'limited' AS fallback_strategy, NULL AS default_thinking_level,
                    NULL AS context_limit_tokens, NULL AS context_limit_remembered, '[]' AS member_entry_ids_json,
                    0 AS sort_order, 1 AS updated_at, NULL AS extras_json,
                    NULL AS removed_members_json, NULL AS added_members_json
                """)
            let entry = try await store.testEntryRow(id: id)
            let group = try await store.testGroupRow(id: id)
            XCTAssertEqual(entry?["id"] as? String, id)
            XCTAssertEqual(group?["id"] as? String, id)
            XCTAssertEqual(group?["removed_members_json"] as? String, "{}")
            XCTAssertEqual(group?["added_members_json"] as? String, "{}")
            let absentEntry = try await store.testEntryRow(id: UUID().uuidString)
            let absentGroup = try await store.testGroupRow(id: UUID().uuidString)
            XCTAssertNil(absentEntry)
            XCTAssertNil(absentGroup)
        }
    }

    func testMissingTablesReturnExistingEmptyResults() async throws {
        try await withDatabase { store, db in
            try self.execute(db, "DROP TABLE provider_model_entries; DROP TABLE provider_instances; DROP TABLE provider_model_groups")
            let instances = try await store.testLoadAllInstanceRows()
            let entries = try await store.testLoadAllEntryRows()
            let groups = try await store.testLoadAllGroupRows()
            XCTAssertTrue(instances.isEmpty && entries.isEmpty && groups.isEmpty)
            let instance = try await store.testInstanceRow(id: UUID().uuidString)
            let entry = try await store.testEntryRow(id: "id")
            let group = try await store.testGroupRow(id: "id")
            XCTAssertNil(instance)
            XCTAssertNil(entry)
            XCTAssertNil(group)
        }
    }
}
