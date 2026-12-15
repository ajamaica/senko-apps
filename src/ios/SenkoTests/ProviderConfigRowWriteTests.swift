import XCTest
import SQLite3
@testable import Senko

@MainActor
final class ProviderConfigRowWriteTests: XCTestCase {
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

    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        let code = sqlite3_exec(db, sql, nil, nil, nil)
        guard code == SQLITE_OK else {
            throw NSError(domain: "SQLiteFixture", code: Int(code), userInfo: [
                NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db)),
            ])
        }
    }

    private func rows(_ db: OpaquePointer, _ sql: String) throws -> [[String?]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw NSError(domain: "SQLiteFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: sql])
        }
        var result: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append((0..<sqlite3_column_count(statement)).map { column in
                guard sqlite3_column_type(statement, column) != SQLITE_NULL,
                      let value = sqlite3_column_text(statement, column) else { return nil }
                return String(cString: value)
            })
        }
        return result
    }

    @discardableResult
    private func instance(_ store: ProviderConfigDB, id: String = "provider", timestamp: Double = 1,
                          label: String = "label", secret: String? = nil, order: Int = 0) async -> Bool {
        await store.upsertInstanceFromInbound(id: id, label: label, providerType: "future-type",
            credentialType: "", customBaseURL: nil, appendV1Suffix: false,
            imageEndpointMode: "future-mode", imageEndpointResolved: nil, isEnabled: true, sortOrder: order,
            secretBlob: secret, secretKind: secret == nil ? nil : "future-secret", secretUpdatedAt: 0.125,
            createdAt: -10, updatedAt: timestamp, extrasJson: "{\"future\":1}", customUserAgent: "", azureMode: true)
    }

    @discardableResult
    private func entry(_ store: ProviderConfigDB, id: String = "entry", provider: String = "provider",
                       timestamp: Double = 1, userTimestamp: Double? = nil, hidden: Bool = false,
                       overrides: String? = nil) async -> Bool {
        await store.upsertEntryFromInbound(id: id, providerInstanceId: provider,
            baseModelJson: "{\"future-model\":\(timestamp)}", overridesJson: overrides,
            isCustom: true, isHidden: hidden, userModifiedAt: userTimestamp,
            sortOrder: -3, updatedAt: timestamp, extrasJson: "")
    }

    @discardableResult
    private func group(_ store: ProviderConfigDB, id: String = "group", timestamp: Double = 1,
                       members: String = "[\"a\"]", added: [String: Date] = [:], removed: [String: Date] = [:]) async -> Bool {
        await store.upsertGroupFromInbound(id: id, name: "name \(timestamp)", strategy: "future-strategy",
            fallbackStrategy: "future-fallback", defaultThinkingLevel: "", contextLimitTokens: Int.max,
            contextLimitRemembered: Int.min, memberEntryIdsJson: members, sortOrder: -4,
            updatedAt: timestamp, extrasJson: "{\"future\":true}",
            inboundAddedMembers: added, inboundRemovedMembers: removed)
    }

    func testInstanceWritesEveryFieldAndPreservesNullEmptyAndIntegerWidth() async throws {
        try await withDatabase { store, db in
            let saved = await self.instance(store, timestamp: 2.5, secret: "secret ' 雪", order: Int(Int32.min))
            XCTAssertTrue(saved)
            XCTAssertEqual(try self.rows(db, """
                SELECT id, label, provider_type, credential_type, custom_base_url, append_v1_suffix,
                    image_endpoint_mode, image_endpoint_resolved, is_enabled, sort_order, secret_blob,
                    secret_kind, secret_updated_at, created_at, updated_at, extras_json, custom_user_agent, azure_mode
                FROM provider_instances
                """), [["provider", "label", "future-type", "", nil, "0", "future-mode", nil, "1",
                        "-2147483648", "secret ' 雪", "future-secret", "0.125", "-10.0", "2.5",
                        "{\"future\":1}", "", "1"]])
            let equal = await self.instance(store, timestamp: 2.5, label: "should not replace")
            let older = await self.instance(store, timestamp: 1, label: "older")
            XCTAssertFalse(equal)
            XCTAssertFalse(older)
            let fresh = await self.instance(store, timestamp: 3, order: Int(Int32.max))
            XCTAssertTrue(fresh)
            XCTAssertEqual(try self.rows(db, "SELECT secret_blob, secret_kind, sort_order FROM provider_instances"),
                           [[nil, nil, "2147483647"]])
        }
    }

    func testBoundTextHandlesQuotesUnicodeLargeValuesAndLegacyNulTruncation() async throws {
        try await withDatabase { store, db in
            let long = String(repeating: "雪'🦊", count: 10_000)
            let id = "x'); DROP TABLE provider_instances; --"
            await self.instance(store, id: id, label: long, secret: "before\0after")
            XCTAssertEqual(try self.rows(db, "SELECT id, label, hex(secret_blob) FROM provider_instances"),
                           [[id, long, "6265666F7265"]])
            await store.deleteInstanceRow(id: id)
            XCTAssertTrue(try self.rows(db, "SELECT id FROM provider_instances").isEmpty)
        }
    }

    func testEntryWritesRetainNewerUserOverlayAndOpaqueModelJSON() async throws {
        try await withDatabase { store, db in
            await self.instance(store)
            await self.entry(store, timestamp: 10, userTimestamp: 9, hidden: true, overrides: "unknown overlay")
            let saved = await self.entry(store, timestamp: 11)
            XCTAssertTrue(saved)
            XCTAssertEqual(try self.rows(db, """
                SELECT id, provider_instance_id, base_model_json, overrides_json, is_custom, is_hidden,
                    user_modified_at, sort_order, updated_at, extras_json FROM provider_model_entries
                """), [["entry", "provider", "{\"future-model\":11.0}", "unknown overlay", "1", "1", "9.0", "-3", "11.0", ""]])
            let stale = await self.entry(store, timestamp: 10, userTimestamp: 20, overrides: "stale")
            XCTAssertFalse(stale)
            await self.entry(store, timestamp: 12, userTimestamp: 10, overrides: "")
            XCTAssertEqual(try self.rows(db, "SELECT overrides_json, is_hidden, user_modified_at FROM provider_model_entries"),
                           [["", "0", "10.0"]])
        }
    }

    func testGroupWritesRetainScalarLwwWideLimitsAndMemberTombstones() async throws {
        try await withDatabase { store, db in
            let first = await self.group(store, timestamp: 10, added: ["a": Date(timeIntervalSince1970: 1)])
            XCTAssertTrue(first)
            let merged = await self.group(store, timestamp: 9, members: "[\"b\"]",
                added: ["b": Date(timeIntervalSince1970: 3)], removed: ["a": Date(timeIntervalSince1970: 2)])
            XCTAssertTrue(merged)
            XCTAssertEqual(try self.rows(db, """
                SELECT id, name, strategy, fallback_strategy, default_thinking_level, context_limit_tokens,
                    context_limit_remembered, member_entry_ids_json, sort_order, updated_at, extras_json,
                    removed_members_json, added_members_json FROM provider_model_groups
                """), [["group", "name 10.0", "future-strategy", "future-fallback", nil,
                        "9223372036854775807", "-9223372036854775808", "[\"b\"]", "-4", "10.0",
                        "{\"future\":true}", "{\"a\":2}", "{\"b\":3}"]])
        }
    }

    func testInstanceUpdatesKeepEntriesAndExplicitDeletesStillCascade() async throws {
        try await withDatabase { store, db in
            await self.instance(store)
            await self.instance(store, id: "other")
            await self.entry(store, id: "first")
            await self.entry(store, id: "second", provider: "other")
            // Updating provider metadata must preserve its existing model rows.
            await self.instance(store, timestamp: 2)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_model_entries ORDER BY id"), [["first"], ["second"]])
            await self.entry(store, id: "third")
            await store.deleteInstanceRow(id: "provider")
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_model_entries"), [["second"]])
            await store.deleteEntryRow(id: "second")
            await self.group(store)
            await self.group(store, id: "other")
            await store.deleteGroupRow(id: "group")
            XCTAssertTrue(try self.rows(db, "SELECT id FROM provider_model_entries").isEmpty)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_model_groups"), [["other"]])
        }
    }

    func testLocalMapWriteReplacesAndKeepsEmptyTextInStorage() async throws {
        try await withDatabase { store, db in
            await store.setLegacyUuidMapKV("{\"legacy\":\"provider/model\"}")
            await store.setLegacyUuidMapKV("")
            XCTAssertEqual(try self.rows(db, "SELECT key, value, typeof(value) FROM provider_local_kv"),
                           [["legacyUuidMap", "", "text"]])
        }
    }

    func testBulkLocalWritesAndInboundEmptyGuardPreserveSessionAndAgentSelections() async throws {
        try await withDatabase { store, db in
            let binding = SessionModelBinding(sessionId: "session", primarySource: .directEntry(modelEntryId: "uuid", compositeKey: "p/m"),
                                              subModelSource: .group(groupId: "g", resolvedEntryId: "p/s"))
            var inference = SessionInferenceConfig()
            inference.thinkingLevel = .ultra
            var config = ProviderConfig(instances: [], modelEntries: [], modelGroups: [],
                defaultPrimaryGroupId: "primary", defaultSubGroupId: "",
                sessionBindings: ["session": binding], agentLoopModelEntryIds: ["a", "b", "a"],
                agentLoopGroupIds: ["g"], voiceInputGroupId: "input", voiceOutputGroupId: "output", visionGroupId: "vision",
                sessionInferenceConfigs: ["session": inference])
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT key, value FROM provider_local_kv ORDER BY key"),
                           [["defaultPrimaryGroupId", "primary"], ["defaultSubGroupId", ""], ["visionGroupId", "vision"],
                            ["voiceInputGroupId", "input"], ["voiceOutputGroupId", "output"]])
            let storedBinding = try XCTUnwrap(try self.rows(db, "SELECT binding_json FROM provider_session_bindings").first?.first ?? nil)
            XCTAssertEqual(try JSONDecoder().decode(SessionModelBinding.self, from: Data(storedBinding.utf8)), binding)
            let storedInference = try XCTUnwrap(try self.rows(db, "SELECT config_json FROM provider_session_inference_configs").first?.first ?? nil)
            XCTAssertEqual(try JSONDecoder().decode(SessionInferenceConfig.self, from: Data(storedInference.utf8)), inference)
            let pins = [["entry", "b", "1"], ["entry", "a", "2"], ["group", "g", "0"]]
            XCTAssertEqual(try self.rows(db, "SELECT kind, target_id, sort_order FROM provider_agent_loop_ids ORDER BY kind, sort_order"), pins)
            config.agentLoopModelEntryIds = []
            config.agentLoopGroupIds = []
            await store.bulkReplace(from: config, preserveLocalOnlyStateIfEmpty: true)
            XCTAssertEqual(try self.rows(db, "SELECT kind, target_id, sort_order FROM provider_agent_loop_ids ORDER BY kind, sort_order"), pins)
            await store.bulkReplace(from: config)
            XCTAssertTrue(try self.rows(db, "SELECT target_id FROM provider_agent_loop_ids").isEmpty)
        }
    }

    func testFailedStatementsLeaveNoPartialRowsAndLaterWritesStillWork() async throws {
        try await withDatabase { store, db in
            // Public inbound methods historically report acceptance even if their write fails.
            let missingParent = await self.entry(store)
            XCTAssertTrue(missingParent)
            XCTAssertTrue(try self.rows(db, "SELECT id FROM provider_model_entries").isEmpty)
            try self.execute(db, "CREATE TRIGGER reject_provider BEFORE INSERT ON provider_instances BEGIN SELECT RAISE(ABORT, 'fixture'); END")
            let rejected = await self.instance(store)
            XCTAssertTrue(rejected)
            XCTAssertTrue(try self.rows(db, "SELECT id FROM provider_instances").isEmpty)
            try self.execute(db, "DROP TRIGGER reject_provider")
            await self.instance(store)
            await self.entry(store)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_model_entries"), [["entry"]])
            try self.execute(db, "DROP TABLE provider_model_entries")
            let missingTable = await self.entry(store, timestamp: 2)
            XCTAssertTrue(missingTable)
            await store.deleteEntryRow(id: "entry")
            await store.setLegacyUuidMapKV("still writable")
            XCTAssertEqual(try self.rows(db, "SELECT value FROM provider_local_kv"), [["still writable"]])
        }
    }
}
