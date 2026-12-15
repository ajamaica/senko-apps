import XCTest
import SQLite3
@testable import Senko

@MainActor
final class ThinkingRuleStorageTests: XCTestCase {
    private func withDatabase(_ run: @MainActor (ProviderConfigDB, OpaquePointer) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("rules.db")
        let store = try ProviderConfigDB(url: url)
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        try await run(store, db)
    }

    private func sql(_ db: OpaquePointer, _ text: String) throws {
        guard sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "RuleFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func rows(_ db: OpaquePointer, _ query: String) throws -> [[String?]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw NSError(domain: "RuleFixture", code: 2) }
        var result: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_text(statement, column).map { String(cString: $0) }
            })
        }
        return result
    }

    @discardableResult
    private func inbound(_ store: ProviderConfigDB, id: String = "r", instance: String = "p", order: Int = 0,
                         created: Double = 1, updated: Double = 2, json: String = "{\"kind\":\"omitEverything\"}",
                         pattern: String? = nil, echo: String? = nil, timing: String? = nil) async -> Bool {
        await store.upsertThinkingRuleFromInbound(id: id, instanceId: instance, sortOrder: order,
            scopeKind: "modelPattern", scopePattern: pattern, wireFormatJson: json, echoField: echo, echoTiming: timing,
            label: "label \(updated)", createdAt: created, updatedAt: updated)
    }

    func testLocalEditKeepsCreationTimeAndStoresCompleteRule() async throws {
        try await withDatabase { store, db in
            await self.inbound(store, created: -5)
            let rule = ThinkingRule(kind: .custom, scope: .modelPattern("claude.*"),
                wireFormat: .customPath(path: "nested.value", values: [.low: "lo", .ultra: "hi"], offValue: nil),
                reasoningEcho: .init(fieldName: "reasoning", timing: .never), label: "Edited", id: "r")
            let before = Date().timeIntervalSince1970
            let saved = await store.upsertThinkingRule(rule, instanceId: "other", sortOrder: Int(Int32.min))
            let after = Date().timeIntervalSince1970
            XCTAssertTrue(saved)
            let loaded = await store.loadThinkingRules(instanceId: "other")
            XCTAssertEqual(loaded, [rule])
            let row = try await store.testThinkingRuleRow(id: "r")
            XCTAssertEqual(row?["created_at"] as? Double, -5)
            XCTAssertEqual(row?["sort_order"] as? Int, Int(Int32.min))
            let timestamp = try XCTUnwrap(row?["updated_at"] as? Double)
            XCTAssertTrue((before...after).contains(timestamp))
            XCTAssertEqual(try self.rows(db, "SELECT is_builtin FROM provider_thinking_rules"), [["0"]])
        }
    }

    func testInboundTimestampGuardAndConflictKeepCreatedTimeAndBuiltinFlag() async throws {
        try await withDatabase { store, db in
            await self.inbound(store, created: -5, updated: 10)
            let equal = await self.inbound(store, created: 99, updated: 10)
            let older = await self.inbound(store, updated: 9)
            let newer = await self.inbound(store, created: 99, updated: 11)
            XCTAssertFalse(equal)
            XCTAssertFalse(older)
            XCTAssertTrue(newer)
            XCTAssertEqual(try self.rows(db, "SELECT created_at,updated_at FROM provider_thinking_rules"), [["-5.0", "11.0"]])
            try self.sql(db, "UPDATE provider_thinking_rules SET is_builtin=1")
            let builtinUpdate = await self.inbound(store, updated: 12)
            XCTAssertTrue(builtinUpdate) // Existing conflict update does not change is_builtin.
            let row = try await store.testThinkingRuleRow(id: "r")
            let ids = await store.allCustomThinkingRuleIds()
            XCTAssertNil(row)
            XCTAssertTrue(ids.isEmpty)
            XCTAssertEqual(try self.rows(db, "SELECT is_builtin,updated_at FROM provider_thinking_rules"), [["1", "12.0"]])
        }
    }

    func testRawSyncKeepsOpaqueJSONAndDistinguishesEmptyFromNull() async throws {
        try await withDatabase { store, _ in
            let opaque = " {\"kind\":\"future\",\"unknown\":[1,true]} "
            await self.inbound(store, json: opaque, pattern: "", echo: "", timing: "")
            var row = try await store.testThinkingRuleRow(id: "r")
            XCTAssertEqual(row?["wire_format_json"] as? String, opaque)
            for key in ["scope_pattern", "echo_field", "echo_timing"] { XCTAssertEqual(row?[key] as? String, "") }
            let rules = await store.loadThinkingRules(instanceId: "p")
            XCTAssertTrue(rules.isEmpty)
            await self.inbound(store, updated: 3)
            row = try await store.testThinkingRuleRow(id: "r")
            for key in ["scope_pattern", "echo_field", "echo_timing"] { XCTAssertFalse(row?.keys.contains(key) ?? true) }
        }
    }

    func testTypedReadsSkipOnlyMalformedOrBuiltinRowsAndApplyLegacyFallbacks() async throws {
        try await withDatabase { store, db in
            await self.inbound(store, id: "first", order: 1, pattern: "", echo: "reasoning", timing: "future-timing")
            await self.inbound(store, id: "bad", order: 0, json: "invalid")
            await self.inbound(store, id: "future", order: 2, json: "{\"kind\":\"future\"}")
            await self.inbound(store, id: "builtin", order: -1)
            await self.inbound(store, id: "last", order: 3, echo: "", timing: "everyTurn")
            try self.sql(db, "UPDATE provider_thinking_rules SET is_builtin=1 WHERE id='builtin'")
            let rules = await store.loadThinkingRules(instanceId: "p")
            XCTAssertEqual(rules.map(\.id), ["first", "last"])
            XCTAssertEqual(rules.first?.scope, .allModels)
            XCTAssertEqual(rules.first?.reasoningEcho, .init(fieldName: "reasoning", timing: .afterToolUseOnly))
            XCTAssertNil(rules.last?.reasoningEcho)
            let ids = await store.allCustomThinkingRuleIds()
            XCTAssertEqual(Set(ids), ["first", "bad", "future", "last"])
        }
    }

    func testReorderKeepsInstanceBoundaryDuplicatesGapsAndTimestamps() async throws {
        try await withDatabase { store, db in
            await self.inbound(store, id: "a", order: 0)
            await self.inbound(store, id: "b", order: 1)
            await self.inbound(store, id: "other", instance: "q", order: 7)
            let saved = await store.reorderThinkingRules(instanceId: "p", orderedIds: ["b", "missing", "a", "b", "other"])
            XCTAssertTrue(saved)
            XCTAssertEqual(try self.rows(db, "SELECT id,sort_order,updated_at FROM provider_thinking_rules ORDER BY id"),
                           [["a", "2", "2.0"], ["b", "3", "2.0"], ["other", "7", "2.0"]])
        }
    }

    func testReorderRollsBackEarlierRowsOnFailureAndLaterRetryWorks() async throws {
        try await withDatabase { store, db in
            await self.inbound(store, id: "a", order: 0)
            await self.inbound(store, id: "b", order: 1)
            try self.sql(db, "CREATE TRIGGER reject_b BEFORE UPDATE ON provider_thinking_rules WHEN NEW.id='b' BEGIN SELECT RAISE(ABORT,'fixture'); END")
            let failed = await store.reorderThinkingRules(instanceId: "p", orderedIds: ["missing", "a", "b"])
            XCTAssertFalse(failed)
            XCTAssertEqual(try self.rows(db, "SELECT id,sort_order FROM provider_thinking_rules ORDER BY id"), [["a", "0"], ["b", "1"]])
            let inboundFailure = await self.inbound(store, id: "b", updated: 3)
            XCTAssertFalse(inboundFailure)
            try self.sql(db, "DROP TRIGGER reject_b")
            let saved = await store.reorderThinkingRules(instanceId: "p", orderedIds: ["b", "a"])
            XCTAssertTrue(saved)
        }
    }

    func testMissingTimestampColumnsDoNotDisableTypedReadsAndPrepareFailureAvoidsOverflow() async throws {
        try await withDatabase { store, db in
            await self.inbound(store)
            try self.sql(db, "ALTER TABLE provider_thinking_rules DROP COLUMN created_at; ALTER TABLE provider_thinking_rules DROP COLUMN updated_at")
            let rules = await store.loadThinkingRules(instanceId: "p")
            XCTAssertEqual(rules.map(\.id), ["r"])
            let row = try await store.testThinkingRuleRow(id: "r")
            XCTAssertNil(row)
            let inbound = await self.inbound(store, order: Int.max)
            let local = await store.upsertThinkingRule(ThinkingRule(kind: .custom, scope: .allModels, wireFormat: nil, label: "x", id: "r"), instanceId: "p", sortOrder: Int.max)
            XCTAssertFalse(inbound)
            XCTAssertFalse(local)
        }
    }

    func testIdentifiersRetainBinaryEqualityAndCStringTruncation() async throws {
        try await withDatabase { store, db in
            await self.inbound(store, id: "caf\u{00e9}", updated: 10)
            let distinct = await self.inbound(store, id: "cafe\u{0301}", updated: 1)
            XCTAssertTrue(distinct)
            await self.inbound(store, id: "prefix", updated: 10)
            let truncated = await self.inbound(store, id: "prefix\0suffix", updated: 1)
            XCTAssertFalse(truncated)
            let row = try await store.testThinkingRuleRow(id: "prefix\0suffix")
            XCTAssertEqual(row?["id"] as? String, "prefix")
            XCTAssertEqual(try self.rows(db, "SELECT COUNT(*) FROM provider_thinking_rules"), [["3"]])
        }
    }

    func testDeleteReturnValuesAndMissingTableReadFallbacks() async throws {
        try await withDatabase { store, db in
            await self.inbound(store)
            let missing = await store.deleteThinkingRule(id: "absent")
            XCTAssertTrue(missing)
            try self.sql(db, "CREATE TRIGGER deny_delete BEFORE DELETE ON provider_thinking_rules BEGIN SELECT RAISE(ABORT,'fixture'); END")
            let rejected = await store.deleteThinkingRule(id: "r")
            XCTAssertFalse(rejected)
            try self.sql(db, "DROP TABLE provider_thinking_rules")
            let deleted = await store.deleteThinkingRule(id: "r")
            let rules = await store.loadThinkingRules(instanceId: "p")
            let ids = await store.allCustomThinkingRuleIds()
            let emptyOrder = await store.reorderThinkingRules(instanceId: "p", orderedIds: [])
            let nonemptyOrder = await store.reorderThinkingRules(instanceId: "p", orderedIds: ["r"])
            XCTAssertFalse(deleted)
            XCTAssertTrue(rules.isEmpty)
            XCTAssertTrue(ids.isEmpty)
            XCTAssertTrue(emptyOrder)
            XCTAssertFalse(nonemptyOrder)
        }
    }
}
