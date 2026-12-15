import Foundation
import Security
import XCTest
@testable import Senko

/// Pins the provider configuration JSON mirror (`provider-config.json`, also
/// the sync V2 and backup payload), its legacy decode rules, the reboot guard,
/// Keychain side effects of removing an instance, the V2 secrets export, and
/// the V1 legacy migration (providers spec §2.5, §2.10, §2.11, test gaps
/// §2.17 1, 2, 5, 7, 14, 15).
///
/// Everything runs against a store built on a temporary file, so the app's
/// own configuration is never touched.
@MainActor
final class ProviderConfigStoreCharacterizationTests: XCTestCase {

    private var dir: URL!
    private var file: URL { dir.appendingPathComponent("provider-config.json") }
    private var keychainIDs: [String] = []
    private var savedDefaults: [String: Any] = [:]

    private static let migrationFlags = [
        "com.usesenko.app.provider-migration-v1-done",
        "com.usesenko.app.provider-migration-oauth-v2-done",
        "com.usesenko.app.agent-model-settings",
    ]

    override func setUp() async throws {
        dir = CharTemp.directory("provider-config")
        for key in Self.migrationFlags {
            if let v = UserDefaults.standard.object(forKey: key) { savedDefaults[key] = v }
        }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        for id in keychainIDs {
            for account in ["api-key", "oauth-token", "oauth-email", "oauth-gcp-project", "manual-oauth-token", "oauth-base-url"] {
                CharKeychain.delete(service: "com.usesenko.app.provider.\(id)", account: account)
            }
            UserDefaults.standard.removeObject(forKey: "providerKey.savedAt.\(id)")
        }
        for key in Self.migrationFlags {
            if let v = savedDefaults[key] { UserDefaults.standard.set(v, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        CharKeychain.delete(service: "com.usesenko.app.anthropic-api-key", account: "api-key")
        CharKeychain.delete(service: "com.usesenko.app.active-provider", account: "auth-mode")
    }

    private func d(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

    private func writeFile(_ json: String) throws {
        try Data(json.utf8).write(to: file)
    }

    private func canonicalFile() -> String {
        CharWire.canonical(data: (try? Data(contentsOf: file)) ?? Data())
    }

    // MARK: Gap 1 — JSON mirror golden

    private var populated: ProviderConfig {
        let full = ProviderInstance(id: "inst-full", label: "Relay", providerType: .openAI, credentialType: .apiKey,
                                    isEnabled: false, createdAt: d(1000), customBaseURL: "https://relay.example/v1",
                                    appendV1Suffix: false, imageEndpointMode: .imagesGenerations,
                                    imageEndpointResolved: .chatCompletions, customUserAgent: "UA/1", azureMode: true)
        let bare = ProviderInstance(id: "inst-bare", label: "Claude", providerType: .anthropic, credentialType: .oauth,
                                    createdAt: d(2000))
        let future = ProviderInstance(id: "inst-future", label: "Future", providerType: .unsupported,
                                      credentialType: .apiKey, createdAt: d(3000), unknownProviderTypeRaw: "quantumAI")
        let plain = ModelEntry(uuid: "uuid-plain", providerInstanceId: "inst-full",
                               model: LLMModel(id: "gpt-4.1", displayName: "GPT-4.1", provider: "OpenAI"))
        let edited = ModelEntry(uuid: "uuid-edited", providerInstanceId: "inst-bare",
                                model: LLMModel(id: "claude-opus-4-7", displayName: "Opus", provider: "Anthropic",
                                                modalityOverride: [.textInput, .textOutput, .imageInput], contextWindow: 1_000_000,
                                                maxOutputTokens: 128_000, supportsReasoning: true,
                                                interleavedReasoningField: "reasoning_content",
                                                reasoningEffortValues: ["low", "high"], declaresNoEffortTiers: false),
                                overrides: ModelOverrides(displayName: "My Opus", maxOutputTokens: 1000,
                                                          modalityOverride: [.textInput, .textOutput], contextWindow: 2000,
                                                          supportsReasoning: false, maxThinkingLevel: .high),
                                isCustom: true, isHidden: true, userModifiedAt: d(4000))
        let group = ModelGroup(id: "g1", name: "Main", memberEntryIds: ["inst-full/gpt-4.1", "inst-bare/claude-opus-4-7"],
                               strategy: .loadBalance, fallbackStrategy: .always, defaultThinkingLevel: .xhigh,
                               contextLimitTokens: 128_000, lastContextLimitTokens: 64_000,
                               addedMembers: ["inst-full/gpt-4.1": d(5000)], removedMembers: ["gone": d(6000)])
        var inference = SessionInferenceConfig()
        inference.thinkingLevel = .high
        return ProviderConfig(
            instances: [full, bare, future], modelEntries: [plain, edited], modelGroups: [group],
            defaultPrimaryGroupId: "g1", defaultSubGroupId: nil,
            sessionBindings: [
                "s1": SessionModelBinding(sessionId: "s1",
                                          primarySource: .directEntry(modelEntryId: "uuid-plain", compositeKey: "inst-full/gpt-4.1"),
                                          subModelSource: .group(groupId: "g1", resolvedEntryId: "inst-bare/claude-opus-4-7")),
                "s2": SessionModelBinding(sessionId: "s2", primarySource: .directEntry(modelEntryId: "legacy-uuid")),
            ],
            agentLoopModelEntryIds: ["inst-full/gpt-4.1"], agentLoopGroupIds: ["g1"],
            voiceInputGroupId: "vin", voiceOutputGroupId: nil, visionGroupId: "vis",
            sessionInferenceConfigs: ["s1": inference],
            deletedInstances: [ProviderConfigTombstone(id: "old-inst", deletedAt: d(7000))],
            deletedModelEntries: [ProviderConfigTombstone(id: "old-entry", deletedAt: d(8000))],
            deletedModelGroups: [ProviderConfigTombstone(id: "old-group", deletedAt: d(9000))])
    }

    func testJSONMirrorGoldenAndRoundTrip() throws {
        let store = ProviderConfigStore(fileURL: file)
        store.applyConfig(populated)
        CharGolden.assertEqual(canonicalFile(), #"""
            {"agentLoopGroupIds":["g1"],"agentLoopModelEntryIds":["inst-full/gpt-4.1"],"defaultPrimaryGroupId":"g1","deletedInstances":[{"deletedAt":7000,"id":"old-inst"}],"deletedModelEntries":[{"deletedAt":8000,"id":"old-entry"}],"deletedModelGroups":[{"deletedAt":9000,"id":"old-group"}],"instances":[{"appendV1Suffix":false,"azureMode":true,"createdAt":1000,"credentialType":"apiKey","customBaseURL":"https://relay.example/v1","customUserAgent":"UA/1","id":"inst-full","imageEndpointMode":"images_generations","imageEndpointResolved":"chat_completions","isEnabled":false,"label":"Relay","providerType":"openAI"},{"appendV1Suffix":true,"createdAt":2000,"credentialType":"oauth","id":"inst-bare","imageEndpointMode":"auto","isEnabled":true,"label":"Claude","providerType":"anthropic"},{"appendV1Suffix":true,"createdAt":3000,"credentialType":"apiKey","id":"inst-future","imageEndpointMode":"auto","isEnabled":true,"label":"Future","providerType":"quantumAI"}],"modelEntries":[{"isCustom":false,"isHidden":false,"model":{"displayName":"GPT-4.1","id":"gpt-4.1","provider":"OpenAI"},"providerInstanceId":"inst-full","uuid":"uuid-plain"},{"isCustom":true,"isHidden":true,"model":{"contextWindow":1000000,"declaresNoEffortTiers":false,"displayName":"Opus","id":"claude-opus-4-7","interleavedReasoningField":"reasoning_content","maxOutputTokens":128000,"modalityOverride":7,"provider":"Anthropic","reasoningEffortValues":["low","high"],"supportsReasoning":true},"overrides":{"contextWindow":2000,"displayName":"My Opus","maxOutputTokens":1000,"maxThinkingLevel":"high","modalityOverride":3,"supportsReasoning":false},"providerInstanceId":"inst-bare","userModifiedAt":4000,"uuid":"uuid-edited"}],"modelGroups":[{"addedMembers":{"inst-full/gpt-4.1":5000},"contextLimitTokens":128000,"defaultThinkingLevel":"xhigh","fallbackStrategy":"always","id":"g1","lastContextLimitTokens":64000,"memberEntryIds":["inst-full/gpt-4.1","inst-bare/claude-opus-4-7"],"name":"Main","removedMembers":{"gone":6000},"strategy":"loadBalance"}],"sessionBindings":{"s1":{"primarySource":{"directEntry":{"compositeKey":"inst-full/gpt-4.1","modelEntryId":"uuid-plain"}},"sessionId":"s1","subModelSource":{"group":{"groupId":"g1","resolvedEntryId":"inst-bare/claude-opus-4-7"}}},"s2":{"primarySource":{"directEntry":{"modelEntryId":"legacy-uuid"}},"sessionId":"s2"}},"sessionInferenceConfigs":{"s1":{"thinkingLevel":"high"}},"visionGroupId":"vis","voiceInputGroupId":"vin"}
            """#, "provider-config-mirror")

        // Loading fills catalog metadata into the base model of known ids, so
        // compare the entries field by field and everything else exactly.
        let reloaded = ProviderConfigStore(fileURL: file).config
        var expected = populated
        expected.modelEntries = reloaded.modelEntries
        XCTAssertEqual(reloaded, expected)
        XCTAssertEqual(reloaded.modelEntries.map(\.uuid), populated.modelEntries.map(\.uuid))
        XCTAssertEqual(reloaded.modelEntries.map(\.overrides), populated.modelEntries.map(\.overrides))
        XCTAssertEqual(reloaded.modelEntries.map(\.userModifiedAt), populated.modelEntries.map(\.userModifiedAt))
        XCTAssertEqual(reloaded.modelEntries[1].baseModel, populated.modelEntries[1].baseModel)
        XCTAssertNotNil(reloaded.modelEntries[0].baseModel.contextWindow, "catalog enrichment on load")
    }

    // MARK: Gap 2 — legacy decode rules

    func testLegacyJSONDecodeDefaults() throws {
        try writeFile("""
            {"instances":[{"id":"i1","label":"Old","providerType":"openAI","credentialType":"apiKey","isEnabled":true,
                           "createdAt":10,"imageEndpointMode":"bogus"}],
             "modelEntries":[{"providerInstanceId":"i1","model":{"id":"m","displayName":"M","provider":"OpenAI"},
                              "isCustom":false,"isHidden":false}],
             "modelGroups":[{"id":"g-ok","name":"Ok","memberEntryIds":["i1/m"],"strategy":"fallback","defaultThinkingLevel":"turbo"},
                            {"id":"g-bad","name":5,"memberEntryIds":[],"strategy":"fallback"}],
             "sessionBindings":{},
             "sessionInferenceConfigs":{"s":{"thinkingEnabled":true}}}
            """)
        let store = ProviderConfigStore(fileURL: file)
        let c = store.config
        XCTAssertEqual(c.instances.first?.appendV1Suffix, true)
        XCTAssertEqual(c.instances.first?.imageEndpointMode, .auto)
        XCTAssertEqual(c.instances.first?.azureMode, false)
        XCTAssertEqual(c.modelEntries.first?.uuid.isEmpty, false)
        XCTAssertNotEqual(c.modelEntries.first?.uuid, "i1/m")
        XCTAssertEqual(c.sessionInferenceConfigs["s"]?.thinkingLevel, .medium)
        XCTAssertEqual(c.modelGroups.map(\.id), ["g-ok"], "only the malformed group is dropped")
        XCTAssertEqual(c.modelGroups.first?.fallbackStrategy, .limited)
        XCTAssertEqual(c.modelGroups.first?.defaultThinkingLevel, .xhigh)
        XCTAssertEqual(c.agentLoopModelEntryIds, [])
        XCTAssertEqual(c.deletedInstances, [])
    }

    // MARK: Gap 5 — reboot guard on an undecodable mirror

    func testUnknownCredentialTypeIsUndecodableAndSaveIsSuppressed() throws {
        let original = """
            {"instances":[{"id":"i1","label":"X","providerType":"openAI","credentialType":"passkey","isEnabled":true,"createdAt":0}],
             "modelEntries":[],"modelGroups":[],"sessionBindings":{}}
            """
        try writeFile(original)
        let store = ProviderConfigStore(fileURL: file)
        XCTAssertEqual(store.config, .empty, "degraded: nothing loaded")
        let revision = store.configRevision
        store.addInstance(ProviderInstance(id: "new", label: "New", providerType: .openAI, credentialType: .apiKey))
        XCTAssertEqual(String(decoding: try Data(contentsOf: file), as: UTF8.self), original, "file untouched")
        XCTAssertEqual(store.configRevision, revision, "save suppressed")
    }

    // MARK: Gap 7 — removeInstance Keychain cleanup

    func testRemoveInstanceDeletesCredentialAccountsButLeavesBaseURL() throws {
        let id = "char-remove-\(UUID().uuidString.prefix(8))"
        keychainIDs.append(id)
        let store = ProviderConfigStore(fileURL: file)
        store.addInstance(ProviderInstance(id: id, label: "Gone", providerType: .antigravity, credentialType: .oauth))
        ProviderKeychainHelper.saveAPIKey("k", instanceId: id)
        ProviderKeychainHelper.saveRawOAuthToken(Data("{}".utf8), instanceId: id)
        for account in ["oauth-email", "oauth-gcp-project", "manual-oauth-token", "oauth-base-url"] {
            ProviderKeychainHelper.saveOAuthString("v-\(account)", instanceId: id, account: account)
        }
        store.removeInstance(id)
        let service = "com.usesenko.app.provider.\(id)"
        var left: [String] = []
        for account in ["api-key", "oauth-token", "oauth-email", "oauth-gcp-project", "manual-oauth-token", "oauth-base-url"]
            where CharKeychain.data(service: service, account: account) != nil {
            left.append(account)
        }
        XCTAssertEqual(left, ["oauth-base-url"], "the Antigravity base URL item survives removal (spec R11)")
        XCTAssertNil(UserDefaults.standard.object(forKey: "providerKey.savedAt.\(id)"))
        XCTAssertFalse(store.config.instances.contains { $0.id == id })
    }

    func testKeychainItemShape() throws {
        let id = "char-shape-\(UUID().uuidString.prefix(8))"
        keychainIDs.append(id)
        ProviderKeychainHelper.saveAPIKey("sk-shape", instanceId: id)
        let attrs = CharKeychain.attributes(service: "com.usesenko.app.provider.\(id)", account: "api-key") ?? [:]
        XCTAssertEqual(attrs[kSecAttrSynchronizable as String] as? Bool, true, "API keys sync through iCloud Keychain")
        XCTAssertEqual(attrs[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlock as String)
        XCTAssertEqual(CharKeychain.data(service: "com.usesenko.app.provider.\(id)", account: "api-key"), Data("sk-shape".utf8))
        XCTAssertNotNil(UserDefaults.standard.object(forKey: "providerKey.savedAt.\(id)"))
    }

    // MARK: Gap 14 — V2 secrets export

    func testExportProviderSecrets() throws {
        let a = "char-sec-a-\(UUID().uuidString.prefix(6))", b = "char-sec-b-\(UUID().uuidString.prefix(6))"
        keychainIDs += [a, b]
        ProviderKeychainHelper.saveAPIKey("key-a", instanceId: a)
        ProviderKeychainHelper.saveAPIKey("key-b", instanceId: b)
        ProviderKeychainHelper.stampAPIKeySavedAt(Date(timeIntervalSince1970: 1_700_000_000), instanceId: a)
        ProviderKeychainHelper.stampAPIKeySavedAt(Date(timeIntervalSince1970: 1_700_000_500), instanceId: b)
        let config = ProviderConfig(instances: [
            ProviderInstance(id: a, label: "A", providerType: .openAI, credentialType: .apiKey, createdAt: d(0)),
            ProviderInstance(id: b, label: "B", providerType: .anthropic, credentialType: .apiKey, createdAt: d(0)),
            ProviderInstance(id: "char-sec-none", label: "C", providerType: .gemini, credentialType: .apiKey, createdAt: d(0)),
        ], modelEntries: [], modelGroups: [], defaultPrimaryGroupId: nil, defaultSubGroupId: nil, sessionBindings: [:])
        let json = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        let exported = ProviderConfigSyncMerge.exportProviderSecrets(configJson: json)
        let rows = (CharJSON.any(exported) as? [[String: Any]]) ?? []
        XCTAssertEqual(CharWire.canonical(rows), CharWire.canonical([
            ["instanceId": a, "apiKey": Data("key-a".utf8).base64EncodedString(), "updatedAt": 1_700_000_000.0],
            ["instanceId": b, "apiKey": Data("key-b".utf8).base64EncodedString(), "updatedAt": 1_700_000_500.0],
        ]))
    }

    // MARK: Gap 15 — ProviderMigration V1

    private func setLegacy(service: String, account: String, value: String) {
        CharKeychain.delete(service: service, account: account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8)]
        XCTAssertEqual(SecItemAdd(q as CFDictionary, nil), errSecSuccess)
    }

    func testV1MigrationFromLegacyAnthropicKey() throws {
        setLegacy(service: "com.usesenko.app.anthropic-api-key", account: "api-key", value: "sk-legacy")
        setLegacy(service: "com.usesenko.app.active-provider", account: "auth-mode", value: "API Key")
        UserDefaults.standard.removeObject(forKey: "com.usesenko.app.agent-model-settings")
        UserDefaults.standard.removeObject(forKey: "com.usesenko.app.provider-migration-v1-done")
        UserDefaults.standard.set(true, forKey: "com.usesenko.app.provider-migration-oauth-v2-done")
        let store = ProviderConfigStore(fileURL: file)
        ProviderMigration.migrateIfNeeded(store: store)
        let c = store.config
        let anthropic = c.instances.filter { $0.providerType == .anthropic && $0.credentialType == .apiKey }
        XCTAssertEqual(anthropic.count, 1)
        guard let inst = anthropic.first else { return }
        keychainIDs.append(inst.id)
        XCTAssertEqual(inst.label, "Anthropic API Key")
        XCTAssertEqual(Set(c.modelEntries.filter { $0.providerInstanceId == inst.id }.map(\.model.id)),
                       Set(LLMModel.allAnthropic.map(\.id)))
        XCTAssertEqual(CharKeychain.data(service: "com.usesenko.app.provider.\(inst.id)", account: "api-key"),
                       Data("sk-legacy".utf8))
        // The narrowing to the legacy primary model matches on ":<id>" while
        // entry ids use "/", so the default group always holds every entry.
        let group = c.modelGroups.first { $0.id == c.defaultPrimaryGroupId }
        XCTAssertEqual(group?.name, "Default")
        XCTAssertEqual(group?.memberEntryIds.count, LLMModel.allAnthropic.count)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "com.usesenko.app.provider-migration-v1-done"))
    }

    /// Spec R14 / decision D1: a device with only modern settings must keep
    /// its configuration when no legacy credentials can be imported.
    func testV1MigrationWithNothingFoundKeepsExistingConfig() throws {
        CharKeychain.delete(service: "com.usesenko.app.anthropic-api-key", account: "api-key")
        UserDefaults.standard.removeObject(forKey: "com.usesenko.app.provider-migration-v1-done")
        UserDefaults.standard.set(true, forKey: "com.usesenko.app.provider-migration-oauth-v2-done")
        let store = ProviderConfigStore(fileURL: file)
        store.addInstance(ProviderInstance(id: "kept", label: "Kept", providerType: .openAI, credentialType: .apiKey))
        ProviderMigration.migrateIfNeeded(store: store)
        XCTAssertEqual(store.config.instances.map(\.id), ["kept"])
    }
}
