import XCTest
import SQLite3
@testable import Senko

@MainActor
final class ProviderConfigBulkSaveTests: XCTestCase {
    private func withDatabase(_ run: @MainActor (ProviderConfigDB, OpaquePointer) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("providers.db")
        let store = try ProviderConfigDB(url: url)
        _ = try await store.testLoadAllGroupRows()
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        try await run(store, db)
    }

    private func sql(_ db: OpaquePointer, _ value: String) throws {
        guard sqlite3_exec(db, value, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "BulkSaveFixture", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func rows(_ db: OpaquePointer, _ query: String) throws -> [[String?]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else {
            throw NSError(domain: "BulkSaveFixture", code: 2)
        }
        var result: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append((0..<sqlite3_column_count(statement)).map {
                sqlite3_column_type(statement, $0) == SQLITE_NULL ? nil : sqlite3_column_text(statement, $0).map { String(cString: $0) }
            })
        }
        return result
    }

    private func provider(_ id: String, optional: Bool = false) -> ProviderInstance {
        ProviderInstance(id: id, label: id, providerType: .openAI, credentialType: .apiKey,
            createdAt: Date(timeIntervalSince1970: 1), customBaseURL: optional ? "https://example.test" : nil,
            imageEndpointResolved: optional ? .chatCompletions : nil, customUserAgent: optional ? "UA" : nil)
    }

    private func entry(_ id: String, provider: String = "p", optional: Bool = false) -> ModelEntry {
        ModelEntry(uuid: id, providerInstanceId: provider, model: LLMModel(id: "model", displayName: id, provider: "test"),
            overrides: optional ? ModelOverrides(displayName: "override", maxOutputTokens: 1024) : ModelOverrides(),
            isHidden: optional, userModifiedAt: optional ? Date(timeIntervalSince1970: 9) : nil)
    }

    private func config(_ ids: [String] = ["p"]) -> ProviderConfig {
        ProviderConfig(instances: ids.map { provider($0) }, modelEntries: [], modelGroups: [],
                       defaultPrimaryGroupId: nil, defaultSubGroupId: nil, sessionBindings: [:])
    }

    func testEachRowBindsNullsInsteadOfRetainingPreviousOptionalValues() async throws {
        try await withDatabase { store, db in
            var config = self.config()
            config.instances = [self.provider("p", optional: true), self.provider("q")]
            config.modelEntries = [self.entry("a", optional: true), self.entry("b")]
            config.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: [], defaultThinkingLevel: .ultra,
                contextLimitTokens: Int.max, lastContextLimitTokens: 42), ModelGroup(id: "h", name: "h", memberEntryIds: [])]
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT custom_base_url,image_endpoint_resolved,custom_user_agent FROM provider_instances ORDER BY sort_order"),
                           [["https://example.test", "chat_completions", "UA"], [nil, nil, nil]])
            XCTAssertEqual(try self.rows(db, "SELECT is_hidden,user_modified_at,overrides_json IS NULL FROM provider_model_entries ORDER BY sort_order"),
                           [["1", "9.0", "0"], ["0", nil, "1"]])
            XCTAssertEqual(try self.rows(db, "SELECT default_thinking_level,context_limit_tokens,context_limit_remembered FROM provider_model_groups ORDER BY sort_order"),
                           [["ultra", "9223372036854775807", "42"], [nil, nil, nil]])
        }
    }

    func testRejectedRowDoesNotPoisonFollowingRowsOrLaterSaves() async throws {
        try await withDatabase { store, db in
            try self.sql(db, "CREATE TRIGGER reject_bad BEFORE INSERT ON provider_instances WHEN NEW.id='bad' BEGIN SELECT RAISE(ABORT,'fixture'); END")
            var config = self.config(["first", "bad", "last"])
            config.modelEntries = [self.entry("orphan", provider: "bad"), self.entry("valid", provider: "last")]
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_instances ORDER BY sort_order"), [["first"], ["last"]])
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_model_entries"), [["valid"]])
            try self.sql(db, "DROP TRIGGER reject_bad")
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_instances ORDER BY sort_order"), [["first"], ["bad"], ["last"]])
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_model_entries ORDER BY sort_order"), [["orphan"], ["valid"]])
        }
    }

    func testMissingTableFailureDoesNotPreventOtherTablesOrLaterRepair() async throws {
        try await withDatabase { store, db in
            let schema = try XCTUnwrap(try self.rows(db, "SELECT sql FROM sqlite_master WHERE name='provider_model_entries'").first?.first ?? nil)
            try self.sql(db, "DROP TABLE provider_model_entries")
            var config = self.config()
            config.modelEntries = [self.entry("a"), self.entry("b")]
            config.defaultPrimaryGroupId = "selected"
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_instances"), [["p"]])
            XCTAssertEqual(try self.rows(db, "SELECT value FROM provider_local_kv"), [["selected"]])
            try self.sql(db, schema)
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_model_entries ORDER BY sort_order"), [["a"], ["b"]])
        }
    }

    func testDuplicateIdsKeepLastRowAndUUIDIdentityWithoutChangingReferences() async throws {
        try await withDatabase { store, db in
            var config = self.config(["p", "p"])
            config.instances[1].label = "last"
            config.modelEntries = [self.entry("uuid", optional: true), self.entry("uuid"), self.entry("orphan", provider: "absent")]
            config.modelGroups = [ModelGroup(id: "g", name: "first", memberEntryIds: ["old"]),
                                  ModelGroup(id: "g", name: "last", memberEntryIds: ["uuid", "p/model", "absent"])]
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT label,sort_order FROM provider_instances"), [["last", "1"]])
            XCTAssertEqual(try self.rows(db, "SELECT id,sort_order,is_hidden FROM provider_model_entries"), [["uuid", "1", "0"]])
            let snapshot = await store.dumpProviderConfig()
            XCTAssertEqual(snapshot.modelGroups.first?.memberEntryIds, ["uuid", "p/model", "absent"])
            XCTAssertEqual(snapshot.modelGroups.first?.name, "last")
        }
    }

    func testInboundGuardPreservesOnlyCompletelyEmptyAgentSelection() async throws {
        try await withDatabase { store, db in
            var config = self.config()
            config.agentLoopModelEntryIds = ["first", "last", "first"]
            config.agentLoopGroupIds = ["g"]
            await store.bulkReplace(from: config)
            config.agentLoopModelEntryIds = []
            config.agentLoopGroupIds = []
            await store.bulkReplace(from: config, preserveLocalOnlyStateIfEmpty: true)
            XCTAssertEqual(try self.rows(db, "SELECT kind,target_id,sort_order FROM provider_agent_loop_ids ORDER BY kind,sort_order"),
                           [["entry", "last", "1"], ["entry", "first", "2"], ["group", "g", "0"]])
            config.agentLoopGroupIds = ["replacement"]
            await store.bulkReplace(from: config, preserveLocalOnlyStateIfEmpty: true)
            XCTAssertEqual(try self.rows(db, "SELECT kind,target_id FROM provider_agent_loop_ids"), [["group", "replacement"]])
            config.agentLoopGroupIds = []
            await store.bulkReplace(from: config)
            XCTAssertTrue(try self.rows(db, "SELECT * FROM provider_agent_loop_ids").isEmpty)
        }
    }

    func testBulkReplacementClearsTransientFieldsAndLocalKeysButKeepsThinkingRules() async throws {
        try await withDatabase { store, db in
            var config = self.config()
            config.modelEntries = [self.entry("e")]
            config.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["e"])]
            await store.bulkReplace(from: config)
            try self.sql(db, """
                UPDATE provider_instances SET secret_blob='secret',secret_kind='key',secret_updated_at=2,extras_json='future';
                UPDATE provider_model_entries SET extras_json='future';
                UPDATE provider_model_groups SET extras_json='future';
                INSERT INTO provider_local_kv VALUES ('unknown','value');
                INSERT INTO provider_thinking_rules(id,instance_id,sort_order,scope_kind,wire_format_json) VALUES ('rule','p',0,'all','{}');
                """)
            await store.bulkReplace(from: config)
            XCTAssertEqual(try self.rows(db, "SELECT secret_blob,secret_kind,secret_updated_at,extras_json FROM provider_instances"), [[nil,nil,nil,nil]])
            XCTAssertEqual(try self.rows(db, "SELECT extras_json FROM provider_model_entries"), [[nil]])
            XCTAssertEqual(try self.rows(db, "SELECT extras_json FROM provider_model_groups"), [[nil]])
            XCTAssertTrue(try self.rows(db, "SELECT * FROM provider_local_kv").isEmpty)
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_thinking_rules"), [["rule"]])
        }
    }

    func testBulkReplacementKeepsOpaqueAliasMetadataWhileClearingOtherLocalKeys() async throws {
        try await withDatabase { store, db in
            for preserve in [false, true] {
                // Retain the metadata bytes even when a future version changes
                // their shape; this snapshot writer does not own alias decoding.
                let json = "{\"old\":\"p/model\",\"future\":{\"version\":2}}"
                await store.setLegacyUuidMapKV(json)
                try self.sql(db, "INSERT OR REPLACE INTO provider_local_kv VALUES ('unknown','discard'),('defaultPrimaryGroupId','old'),('voiceInputGroupId','old'),(NULL,'null-key')")
                await store.bulkReplace(from: .empty, preserveLocalOnlyStateIfEmpty: preserve)
                XCTAssertEqual(try self.rows(db, "SELECT key,value FROM provider_local_kv"), [["legacyUuidMap", json]])
            }
        }
    }

    func testStatementsAreReleasedBeforeExternalSchemaChangesAndInboundWrites() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.config())
            try self.sql(db, "ALTER TABLE provider_instances ADD COLUMN future TEXT; CREATE INDEX future_index ON provider_instances(future)")
            let accepted = await store.upsertInstanceFromInbound(id: "p", label: "inbound", providerType: "openAI", credentialType: nil,
                customBaseURL: nil, appendV1Suffix: true, imageEndpointMode: nil, imageEndpointResolved: nil,
                isEnabled: true, sortOrder: 0, secretBlob: "new", secretKind: "key", secretUpdatedAt: 1,
                createdAt: 1, updatedAt: 9e20, extrasJson: "future", customUserAgent: nil)
            XCTAssertTrue(accepted)
            XCTAssertEqual(try self.rows(db, "SELECT label,secret_blob FROM provider_instances"), [["inbound", "new"]])
            await store.bulkReplace(from: self.config())
            XCTAssertEqual(try self.rows(db, "SELECT label,secret_blob,future FROM provider_instances"), [["p",nil,nil]])
        }
    }
    func testTriggerRollbackKeepsHistoricalBestEffortContinuation() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.config(["old"]))
            try self.sql(db, "CREATE TRIGGER rollback_bad BEFORE INSERT ON provider_instances WHEN NEW.id='bad' BEGIN SELECT RAISE(ROLLBACK,'fixture'); END")
            await store.bulkReplace(from: self.config(["first", "bad", "last"]))
            // The existing API ignores a write error and continues: rollback restores
            // the original snapshot, then following writes execute in autocommit mode.
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_instances ORDER BY id"), [["last"], ["old"]])
            try self.sql(db, "DROP TRIGGER rollback_bad")
            await store.bulkReplace(from: self.config())
            XCTAssertEqual(try self.rows(db, "SELECT id FROM provider_instances"), [["p"]])
        }
    }

    func testMissingSessionTableDoesNotHideOtherSessionDataAndCanRecover() async throws {
        try await withDatabase { store, db in
            var config = self.config()
            let binding = SessionModelBinding(sessionId: "s", primarySource: .directEntry(modelEntryId: "e", compositeKey: "p/m"), subModelSource: nil)
            config.sessionBindings["s"] = binding
            config.sessionInferenceConfigs["s"] = SessionInferenceConfig()
            let schema = try XCTUnwrap(try self.rows(db, "SELECT sql FROM sqlite_master WHERE name='provider_session_inference_configs'").first?.first ?? nil)
            try self.sql(db, "DROP TABLE provider_session_inference_configs")
            await store.bulkReplace(from: config)
            var snapshot = await store.dumpProviderConfig()
            XCTAssertEqual(snapshot.sessionBindings, ["s": binding])
            XCTAssertTrue(snapshot.sessionInferenceConfigs.isEmpty)
            try self.sql(db, schema)
            await store.bulkReplace(from: config)
            snapshot = await store.dumpProviderConfig()
            XCTAssertEqual(snapshot.sessionBindings, config.sessionBindings)
            XCTAssertEqual(snapshot.sessionInferenceConfigs, config.sessionInferenceConfigs)
        }
    }

}
