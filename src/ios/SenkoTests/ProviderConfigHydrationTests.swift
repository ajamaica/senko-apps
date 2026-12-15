import XCTest
import SQLite3
@testable import Senko

@MainActor
final class ProviderConfigHydrationTests: XCTestCase {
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
            throw NSError(domain: "HydrationFixture", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func sample() -> ProviderConfig {
        let provider = ProviderInstance(id: "p", label: "Provider 雪", providerType: .openAIResponses,
            credentialType: .oauth, isEnabled: false, createdAt: Date(timeIntervalSince1970: -123.5),
            customBaseURL: "https://example.test", appendV1Suffix: false,
            imageEndpointMode: .chatCompletions, imageEndpointResolved: .imagesGenerations,
            customUserAgent: "Test/1", azureMode: true)
        var model = LLMModel(id: "m", displayName: "Model", provider: "Provider", modalityOverride: [.audioInput, .textOutput],
            contextWindow: 123456, maxOutputTokens: 8192, supportsReasoning: true,
            interleavedReasoningField: "reasoning", reasoningEffortValues: ["high", "max"], declaresNoEffortTiers: false)
        model.effortDeclarationIsAuthoritative = true
        let entry = ModelEntry(uuid: "uuid", providerInstanceId: "p", model: model,
            overrides: ModelOverrides(displayName: "Renamed", maxOutputTokens: 1024, modalityOverride: .vision,
                contextWindow: 42, supportsReasoning: false, maxThinkingLevel: .ultra),
            isCustom: true, isHidden: true, userModifiedAt: Date(timeIntervalSince1970: 5.25))
        let group = ModelGroup(id: "g", name: "Group", memberEntryIds: ["uuid", "p/m", "missing", "uuid"],
            strategy: .loadBalance, fallbackStrategy: .always, defaultThinkingLevel: .high,
            contextLimitTokens: Int.max, lastContextLimitTokens: Int.min,
            addedMembers: ["uuid": Date(timeIntervalSince1970: 1.5)], removedMembers: ["old": Date(timeIntervalSince1970: 2.5)])
        var inference = SessionInferenceConfig()
        inference.thinkingLevel = .ultra
        return ProviderConfig(instances: [provider], modelEntries: [entry], modelGroups: [group],
            defaultPrimaryGroupId: "g", defaultSubGroupId: "sub",
            sessionBindings: ["s": SessionModelBinding(sessionId: "s", primarySource: .directEntry(modelEntryId: "uuid", compositeKey: "p/m"),
                                                       subModelSource: .group(groupId: "g", resolvedEntryId: "p/m"))],
            agentLoopModelEntryIds: ["uuid", "missing"], agentLoopGroupIds: ["g"],
            voiceInputGroupId: "in", voiceOutputGroupId: "out", visionGroupId: "vision",
            sessionInferenceConfigs: ["s": inference])
    }

    func testCompleteSnapshotRoundTripRetainsModelsReferencesAndLocalState() async throws {
        try await withDatabase { store, _ in
            let expected = self.sample()
            await store.bulkReplace(from: expected)
            let actual = await store.dumpProviderConfig()
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(actual.modelEntries.first?.uuid, "uuid")
            XCTAssertEqual(actual.modelEntries.first?.id, "p/m")
            let readFailed = await store.agentLoopReadFailed
            XCTAssertFalse(readFailed)
        }
    }

    func testUnknownProviderAndOptionalEnumFallbacksSurviveResave() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.sample())
            try self.sql(db, """
                UPDATE provider_instances SET provider_type='future-provider', credential_type='future-credential',
                    image_endpoint_mode='future-mode', image_endpoint_resolved='future-resolved',
                    custom_base_url='', custom_user_agent='';
                """)
            var config = await store.dumpProviderConfig()
            let instance = try XCTUnwrap(config.instances.first)
            XCTAssertEqual(instance.providerType, .unsupported)
            XCTAssertEqual(instance.unknownProviderTypeRaw, "future-provider")
            XCTAssertEqual(instance.credentialType, .apiKey)
            XCTAssertEqual(instance.imageEndpointMode, .auto)
            XCTAssertNil(instance.imageEndpointResolved)
            XCTAssertNil(instance.customBaseURL)
            XCTAssertNil(instance.customUserAgent)
            await store.bulkReplace(from: config)
            config = await store.dumpProviderConfig()
            XCTAssertEqual(config.instances.first, instance)
            try self.sql(db, "UPDATE provider_instances SET provider_type='unsupported'")
            config = await store.dumpProviderConfig()
            XCTAssertNil(config.instances.first?.unknownProviderTypeRaw)
        }
    }

    func testInvalidEntryJSONIsSkippedWithoutDeletingRowsAndInvalidOverridesAreEmpty() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.sample())
            try self.sql(db, """
                UPDATE provider_model_entries SET overrides_json='{"maxOutputTokens":"bad"}';
                INSERT INTO provider_model_entries(id,provider_instance_id,base_model_json,sort_order,updated_at)
                VALUES ('bad','p','{"id":"incomplete"}',-1,0);
                """)
            var config = await store.dumpProviderConfig()
            XCTAssertEqual(config.modelEntries.map(\.uuid), ["uuid"])
            XCTAssertEqual(config.modelEntries.first?.overrides, ModelOverrides())
            let rows = try await store.testLoadAllEntryRows()
            XCTAssertEqual(rows.count, 2)
            try self.sql(db, "UPDATE provider_model_entries SET base_model_json='null'")
            config = await store.dumpProviderConfig()
            XCTAssertTrue(config.modelEntries.isEmpty)
            let remaining = try await store.testLoadAllEntryRows()
            XCTAssertEqual(remaining.count, 2)
        }
    }

    func testGroupDecodeRejectsInvalidRoutingAndOrderButKeepsUnresolvedMembers() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.sample())
            try self.sql(db, """
                UPDATE provider_model_groups SET default_thinking_level='future-level',
                    added_members_json='broken', removed_members_json='{"old":2.5}';
                INSERT INTO provider_model_groups(id,name,strategy,fallback_strategy,member_entry_ids_json,updated_at)
                VALUES ('bad-strategy','bad','future','limited','[]',0),
                       ('bad-fallback','bad','fallback','future','[]',0),
                       ('bad-order','bad','fallback','limited','[1]',0);
                """)
            let config = await store.dumpProviderConfig()
            XCTAssertEqual(config.modelGroups.map(\.id), ["g"])
            let group = try XCTUnwrap(config.modelGroups.first)
            XCTAssertEqual(group.memberEntryIds, ["uuid", "p/m", "missing", "uuid"])
            XCTAssertEqual(group.defaultThinkingLevel, ThinkingLevel.decoded("future-level"))
            XCTAssertTrue(group.addedMembers.isEmpty)
            XCTAssertEqual(group.removedMembers, ["old": Date(timeIntervalSince1970: 2.5)])
            XCTAssertEqual(group.contextLimitTokens, Int.max)
            XCTAssertEqual(group.lastContextLimitTokens, Int.min)
            let rows = try await store.testLoadAllGroupRows()
            XCTAssertEqual(rows.count, 4)
        }
    }

    func testDatabaseSortOrderAndLegacyTombstoneRepairRemainSharedWithRawReads() async throws {
        try await withDatabase { store, db in
            var config = self.sample()
            let other = ProviderInstance(id: "a", label: "First", providerType: .anthropic, credentialType: .apiKey)
            config.instances.append(other)
            config.modelEntries.append(ModelEntry(uuid: "other", providerInstanceId: "a", model: config.modelEntries[0].baseModel))
            config.modelGroups.append(ModelGroup(id: "first", name: "First", memberEntryIds: []))
            await store.bulkReplace(from: config)
            try self.sql(db, """
                UPDATE provider_instances SET sort_order=0,created_at=CASE id WHEN 'a' THEN -1000 ELSE 1000 END;
                UPDATE provider_model_groups SET sort_order=CASE id WHEN 'first' THEN -10 ELSE 10 END;
                ALTER TABLE provider_model_groups DROP COLUMN added_members_json;
                """)
            let actual = await store.dumpProviderConfig()
            XCTAssertEqual(actual.instances.map(\.id), ["a", "p"])
            XCTAssertEqual(actual.modelEntries.map(\.uuid), ["other", "uuid"])
            XCTAssertEqual(actual.modelGroups.map(\.id), ["first", "g"])
            XCTAssertTrue(actual.modelGroups.allSatisfy { $0.addedMembers.isEmpty })
            let raw = try await store.testLoadAllGroupRows()
            XCTAssertEqual(raw.count, actual.modelGroups.count)
        }
    }

    func testFailedAgentLoopReadIsObservableAndClearsAfterRepair() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.sample())
            try self.sql(db, "ALTER TABLE provider_agent_loop_ids RENAME TO saved_pins")
            var config = await store.dumpProviderConfig()
            var failed = await store.agentLoopReadFailed
            XCTAssertTrue(failed)
            XCTAssertTrue(config.agentLoopModelEntryIds.isEmpty)
            XCTAssertTrue(config.agentLoopGroupIds.isEmpty)
            XCTAssertEqual(config.voiceInputGroupId, "in")
            try self.sql(db, "ALTER TABLE saved_pins RENAME TO provider_agent_loop_ids")
            config = await store.dumpProviderConfig()
            failed = await store.agentLoopReadFailed
            XCTAssertFalse(failed)
            XCTAssertEqual(config.agentLoopModelEntryIds, ["uuid", "missing"])
        }
    }

    func testCorruptLocalJSONDoesNotHideValidSessionsOrCatalogRows() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.sample())
            try self.sql(db, """
                INSERT INTO provider_session_bindings VALUES ('bad','{}',0);
                INSERT INTO provider_session_inference_configs VALUES ('bad','[]',0);
                UPDATE provider_local_kv SET value='' WHERE key='voiceOutputGroupId';
                """)
            let config = await store.dumpProviderConfig()
            XCTAssertEqual(Set(config.sessionBindings.keys), ["s"])
            XCTAssertEqual(Set(config.sessionInferenceConfigs.keys), ["s"])
            XCTAssertNil(config.voiceOutputGroupId)
            XCTAssertEqual(config.instances.count, 1)
        }
    }
    func testHydrationUsesCoreGroupFallbackWhenSchemaRepairCannotAlterView() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.sample())
            try self.sql(db, """
                ALTER TABLE provider_model_groups RENAME TO group_storage;
                CREATE VIEW provider_model_groups AS SELECT id,name,strategy,fallback_strategy,
                    default_thinking_level,context_limit_tokens,context_limit_remembered,
                    member_entry_ids_json,sort_order,updated_at,extras_json FROM group_storage;
                """)
            let config = await store.dumpProviderConfig()
            XCTAssertEqual(config.modelGroups.count, 1)
            let group = try XCTUnwrap(config.modelGroups.first)
            XCTAssertEqual(group.memberEntryIds, ["uuid", "p/m", "missing", "uuid"])
            XCTAssertTrue(group.addedMembers.isEmpty)
            XCTAssertTrue(group.removedMembers.isEmpty)
            XCTAssertEqual(group.contextLimitTokens, Int.max)
        }
    }

    func testNullableAndNoncanonicalSQLiteValuesKeepExistingConversions() async throws {
        try await withDatabase { store, db in
            await store.bulkReplace(from: self.sample())
            try self.sql(db, """
                ALTER TABLE provider_instances RENAME TO instance_storage;
                CREATE VIEW provider_instances AS SELECT NULL AS id, NULL AS label, NULL AS provider_type,
                    credential_type,custom_base_url,append_v1_suffix,image_endpoint_mode,image_endpoint_resolved,
                    4294967296 AS is_enabled,sort_order,secret_blob,secret_kind,secret_updated_at,
                    NULL AS created_at,updated_at,extras_json,
                    CAST(X'610062' AS TEXT) AS custom_user_agent,azure_mode FROM instance_storage;
                """)
            let config = await store.dumpProviderConfig()
            let instance = try XCTUnwrap(config.instances.first)
            XCTAssertEqual(instance.id, "")
            XCTAssertEqual(instance.label, "")
            XCTAssertEqual(instance.unknownProviderTypeRaw, "")
            XCTAssertEqual(instance.createdAt, Date(timeIntervalSince1970: 0))
            XCTAssertFalse(instance.isEnabled) // Existing 32-bit SQLite boolean conversion.
            XCTAssertEqual(instance.customUserAgent, "a") // Existing C-string decoding.
        }
    }

}
