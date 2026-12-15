import XCTest
import SQLite3
@testable import Senko

@MainActor
final class ProviderConfigInboundMergeTests: XCTestCase {
    private func withDatabase(_ run: @MainActor (ProviderConfigDB, OpaquePointer) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProviderConfigDB(url: directory.appendingPathComponent("providers.db"))
        _ = try await store.testLoadAllGroupRows()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("providers.db").path, &db), SQLITE_OK)
        let connection = try XCTUnwrap(db)
        defer { sqlite3_close(connection) }
        try await run(store, connection)
    }

    @discardableResult
    private func merge(_ store: ProviderConfigDB, id: String = "group", timestamp: Double = 1,
                       order: [String] = [], added: [String: Date] = [:], removed: [String: Date] = [:]) async throws -> Bool {
        let json = String(decoding: try JSONEncoder().encode(order), as: UTF8.self)
        return await store.upsertGroupFromInbound(id: id, name: "name \(timestamp)", strategy: "fallback",
            fallbackStrategy: "limited", defaultThinkingLevel: "", contextLimitTokens: Int.max,
            contextLimitRemembered: nil, memberEntryIdsJson: json, sortOrder: 7,
            updatedAt: timestamp, extrasJson: "{\"future\":1}", inboundAddedMembers: added, inboundRemovedMembers: removed)
    }

    private func members(_ store: ProviderConfigDB, id: String = "group") async throws -> [String] {
        let row = try await store.testGroupRow(id: id)
        let json = try XCTUnwrap(row?["member_entry_ids_json"] as? String)
        return try JSONDecoder().decode([String].self, from: Data(json.utf8))
    }

    func testOlderUnchangedGroupWithImplicitMemberClocksDoesNotWrite() async throws {
        try await withDatabase { store, db in
            let config = ProviderConfig(instances: [], modelEntries: [],
                modelGroups: [.init(id: "group", name: "Local", memberEntryIds: ["p/m"])],
                defaultPrimaryGroupId: nil, defaultSubGroupId: nil, sessionBindings: [:])
            await store.bulkReplace(from: config)
            try self.execute(db, "UPDATE provider_model_groups SET updated_at=100, added_members_json='{}', removed_members_json='{}'")
            for timestamp in [99.0, 100.0] {
                let changed = try await self.merge(store, timestamp: timestamp, order: ["p/m"])
                XCTAssertFalse(changed)
            }
            XCTAssertEqual(try self.scalar(db, "SELECT added_members_json FROM provider_model_groups WHERE id='group'"), "{}")
        }
    }

    func testUnlistedMembersHaveStableOrderAfterExplicitPriority() async throws {
        try await withDatabase { store, _ in
            let keys = ["z", "b", "h", "c", "f", "a", "y", "e"]
            var observed = Set<String>()
            for n in 0..<40 {
                var timestamps: [String: Date] = [:]
                for offset in 0..<keys.count {
                    timestamps[keys[(n + offset) % keys.count]] = Date(timeIntervalSince1970: 1)
                }
                try await self.merge(store, id: "g\(n)", order: ["lead", "last-explicit"], added: timestamps)
                observed.insert(try await self.members(store, id: "g\(n)").joined(separator: ","))
            }
            XCTAssertEqual(observed, [(["lead", "last-explicit"] + keys.sorted()).joined(separator: ",")])
        }
    }
    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SQLiteFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func scalar(_ db: OpaquePointer, _ sql: String) throws -> String {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
            throw NSError(domain: "SQLiteFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: sql])
        }
        return String(cString: text)
    }

    func testScalarTimestampSelectsExplicitPriorityAndRepeatedMergeIsNoOp() async throws {
        try await withDatabase { store, _ in
            try await self.merge(store, timestamp: 10, order: ["a", "b"])
            let older = try await self.merge(store, timestamp: 9, order: ["b", "c", "a"])
            XCTAssertTrue(older)
            var order = try await self.members(store)
            XCTAssertEqual(order, ["a", "b", "c"])
            let equal = try await self.merge(store, timestamp: 10, order: ["c", "b", "a"])
            XCTAssertFalse(equal)
            let newer = try await self.merge(store, timestamp: 11, order: ["c", "b", "a", "c"])
            XCTAssertTrue(newer)
            order = try await self.members(store)
            XCTAssertEqual(order, ["c", "b", "a"])
            let row = try await store.testGroupRow(id: "group")
            XCTAssertEqual(row?["name"] as? String, "name 11.0")
            XCTAssertEqual(row?["updated_at"] as? Double, 11)
            let repeated = try await self.merge(store, timestamp: 11, order: ["c", "b", "a"])
            XCTAssertFalse(repeated)
        }
    }

    func testRemovalWinsLegacyPresenceAddWinsTieAndReaddClearsTombstone() async throws {
        try await withDatabase { store, _ in
            func date(_ value: Double) -> Date { Date(timeIntervalSince1970: value) }
            try await self.merge(store, timestamp: 10, order: ["a", "b", "legacy"], added: ["a": date(1), "b": date(2)])
            try await self.merge(store, timestamp: 9, added: ["a": date(2)],
                                 removed: ["a": date(2), "b": date(3), "legacy": date(0), "unseen": date(5)])
            var order = try await self.members(store)
            XCTAssertEqual(order, ["a"])
            var row = try await store.testGroupRow(id: "group")
            XCTAssertEqual(ProviderConfigDB.decodeMemberTimestamps(row?["removed_members_json"] as? String),
                           ["b": date(3), "legacy": date(0), "unseen": date(5)])
            XCTAssertEqual(ProviderConfigDB.decodeMemberTimestamps(row?["added_members_json"] as? String), ["a": date(2)])
            try await self.merge(store, timestamp: 8, order: ["b"], added: ["b": date(4)])
            order = try await self.members(store)
            XCTAssertEqual(order, ["a", "b"])
            row = try await store.testGroupRow(id: "group")
            XCTAssertEqual(row?["updated_at"] as? Double, 10)
            XCTAssertEqual(row?["name"] as? String, "name 10.0")
            XCTAssertNil(ProviderConfigDB.decodeMemberTimestamps(row?["removed_members_json"] as? String)["b"])
        }
    }

    func testMalformedOrderRecoversMetadataMembersWithoutReorderingIncomingPriority() async throws {
        try await withDatabase { store, db in
            try await self.merge(store, timestamp: 10, order: ["z", "a"], added: ["z": Date(), "a": Date()])
            try self.execute(db, "UPDATE provider_model_groups SET member_entry_ids_json = 'not an array'")
            try await self.merge(store, timestamp: 11, order: ["explicit"])
            let order = try await self.members(store)
            XCTAssertEqual(order, ["explicit", "a", "z"])
        }
    }

    func testPartialScalarSchemaPreservesTimestampDecisionAndFailedWriteBehavior() async throws {
        try await withDatabase { store, db in
            try await self.merge(store, timestamp: 10, order: ["a"])
            try self.execute(db, "ALTER TABLE provider_model_groups DROP COLUMN name")
            let unchanged = try await self.merge(store, timestamp: 9, order: ["a"])
            XCTAssertFalse(unchanged)
            let changed = try await self.merge(store, timestamp: 9, order: ["b"])
            XCTAssertTrue(changed) // Historical API reports acceptance even when SQLite cannot write.
            XCTAssertEqual(try self.scalar(db, "SELECT member_entry_ids_json FROM provider_model_groups"), "[\"a\"]")
            XCTAssertEqual(try self.scalar(db, "SELECT updated_at FROM provider_model_groups"), "10.0")
        }
    }

    func testMissingMemberColumnPreservesExistingReadFailureFallback() async throws {
        try await withDatabase { store, db in
            try await self.merge(store, timestamp: 10, order: ["a"])
            try self.execute(db, "ALTER TABLE provider_model_groups DROP COLUMN added_members_json")
            let accepted = try await self.merge(store, timestamp: 1, order: ["a"])
            XCTAssertTrue(accepted)
            XCTAssertEqual(try self.scalar(db, "SELECT updated_at FROM provider_model_groups"), "10.0")
        }
    }

    func testInboundIdentifiersKeepSQLiteByteEqualityAndCStringBinding() async throws {
        try await withDatabase { store, db in
            try await self.merge(store, id: "caf\u{00e9}", timestamp: 10, order: ["a"])
            let different = try await self.merge(store, id: "cafe\u{0301}", timestamp: 1, order: ["b"])
            XCTAssertTrue(different)
            XCTAssertEqual(try self.scalar(db, "SELECT COUNT(*) FROM provider_model_groups"), "2")
            try await self.merge(store, timestamp: 10, order: ["a"])
            let truncated = try await self.merge(store, id: "group\0suffix", timestamp: 1, order: ["a"])
            XCTAssertFalse(truncated)
        }
    }

}
