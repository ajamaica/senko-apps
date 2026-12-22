import Foundation
import XCTest
@testable import Senko

@MainActor
final class ProviderStoreOrchestrationTests: XCTestCase {
    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("providers.json") }
    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }
    private func sample() -> ProviderConfig {
        var config = ProviderConfig.empty
        config.instances = [.init(id: "p", label: "Relay", providerType: .openAI, credentialType: .apiKey, createdAt: Date(timeIntervalSince1970: 1000), customBaseURL: "https://relay.example")]
        config.modelEntries = [.init(uuid: "uuid", providerInstanceId: "p", model: .init(id: "m", displayName: "M", provider: "OpenAI", modalityOverride: .textOnly))]
        config.modelGroups = [.init(id: "g", name: "G", memberEntryIds: ["p/m"])]
        config.defaultPrimaryGroupId = "g"
        return config
    }
    func testSelectorsAndBindingsPersistAndAdvanceRevision() throws {
        let store = ProviderConfigStore(fileURL: file)
        store.applyConfig(sample())
        let revision = store.configRevision
        store.voiceOutputGroupId = "g"
        store.setBinding(.init(sessionId: "s", primarySource: .directEntry(modelEntryId: "p/m")), for: "s")
        var inference = SessionInferenceConfig(); inference.thinkingLevel = .high
        store.setInferenceConfig(inference, for: "s")
        XCTAssertEqual(store.configRevision, revision + 3)
        let saved = try JSONDecoder().decode(ProviderConfig.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved, store.config)
        XCTAssertEqual(store.binding(for: "s")?.primarySource.preferredReference, "p/m")
        XCTAssertEqual(store.inferenceConfig(for: "s")?.thinkingLevel, .high)
        store.removeBinding(for: "s"); store.removeInferenceConfig(for: "s")
        XCTAssertNil(store.binding(for: "s")); XCTAssertNil(store.inferenceConfig(for: "s"))
    }
    func testRejectedEditsDoNotSaveOrAdvanceRevision() {
        let store = ProviderConfigStore(fileURL: file); store.applyConfig(sample())
        let revision = store.configRevision
        XCTAssertFalse(store.addEntry(sample().modelEntries[0]))
        store.updateInstance(.init(id: "absent", label: "Missing", providerType: .openAI, credentialType: .apiKey))
        store.updateGroup(.init(id: "absent", name: "Missing", memberEntryIds: []))
        store.setImageEndpointResolved(instanceId: "absent", endpoint: .auto)
        XCTAssertEqual(store.configRevision, revision)
    }
    func testEntryRemovalClearsReferencesAndStampsTombstones() {
        let store = ProviderConfigStore(fileURL: file)
        var config = sample(); config.agentLoopModelEntryIds = ["uuid", "p/m", "p:m", "alias"]
        config.modelGroups[0].memberEntryIds = config.agentLoopModelEntryIds
        store.applyConfig(config); store.learnLegacyUuids(["alias": "p/m"])
        store.removeEntry("alias")
        XCTAssertTrue(store.modelEntries.isEmpty)
        XCTAssertTrue(store.group(for: "g")!.memberEntryIds.isEmpty)
        XCTAssertTrue(store.agentLoopModelEntryIds.isEmpty)
        XCTAssertTrue(store.config.deletedModelEntries.contains { $0.id == "uuid" })
    }
    func testJSONReloadRepairsReferencesWithoutSaving() async throws {
        let store = ProviderConfigStore(fileURL: file); store.applyConfig(sample())
        var next = sample(); next.defaultPrimaryGroupId = nil
        next.modelGroups[0].memberEntryIds += ["broken", "remote/missing"]
        try JSONEncoder().encode(next).write(to: file)
        let bytes = try Data(contentsOf: file), revision = store.configRevision
        await store.reloadFromDisk()
        XCTAssertEqual(store.group(for: "g")?.memberEntryIds, ["p/m", "remote/missing"])
        XCTAssertEqual(store.defaultPrimaryGroupId, "g")
        XCTAssertEqual(store.configRevision, revision)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try Data("invalid".utf8).write(to: file)
        let retained = store.config
        await store.reloadFromDisk()
        XCTAssertEqual(store.config, retained)
    }
    func testInboundSyncPublishesWithoutLocalSaveRevision() async throws {
        let store = ProviderConfigStore(fileURL: file)
        store.applyConfig(sample())
        var inbound = sample(); inbound.instances[0].label = "Remote"
        let revision = store.configRevision
        store.applyMergedConfigFromSync(inbound)
        XCTAssertEqual(store.config, inbound)
        XCTAssertEqual(store.configRevision, revision)
        for _ in 0..<100 {
            if let data = try? Data(contentsOf: file), let read = try? JSONDecoder().decode(ProviderConfig.self, from: data), read == inbound { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Inbound JSON write did not settle")
    }
    func testManagedInstallPreservesSelectionsAndRemovesRetiredMedia() throws {
        let store = ProviderConfigStore(fileURL: file); store.applyConfig(sample())
        let json = #"{"schema_version":1,"config_version":"2","default_model":"senko-default","models":[{"id":"senko-default","name":"Senko","context_window":32768,"max_output_tokens":4096}],"media":{"image":{"id":"senko-image","name":"Senko Images"},"voice":{"id":"senko-voice","name":"Senko Voice"}},"capabilities":{"web_search":false,"web_read":false},"limits":{"daily_tokens":100000,"max_output_tokens":4096}}"#
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let limitKey = "senko.managedOutputTokenLimit", prior = UserDefaults.standard.object(forKey: limitKey)
        defer { if let prior { UserDefaults.standard.set(prior, forKey: limitKey) } else { UserDefaults.standard.removeObject(forKey: limitKey) } }
        let bootstrap = try decoder.decode(SenkoBootstrap.self, from: Data(json.utf8))
        store.installManagedConfiguration(bootstrap); store.installManagedConfiguration(bootstrap)
        XCTAssertEqual(store.defaultPrimaryGroupId, "g")
        XCTAssertEqual(store.instances.filter { $0.id == "senko-managed" }.count, 1)
        XCTAssertEqual(store.group(for: "senko-managed-images")?.memberEntryIds, ["senko-managed/senko-image"])
        XCTAssertTrue(store.entry(for: "senko-managed/senko-image")!.model.capabilities.supportedModalities.contains(.imageOutput))
        store.voiceOutputGroupId = "senko-managed-voice"
        store.agentLoopGroupIds = ["g", "senko-managed-voice", "senko-managed-images"]
        store.setBinding(.init(sessionId: "s", primarySource: .directEntry(modelEntryId: "senko-managed/senko-default")), for: "s")
        XCTAssertTrue(store.usesSenko(sessionId: "s"))
        XCTAssertFalse(store.usesSenko(sessionId: "unbound"))
        XCTAssertTrue(store.agentLoopEntries(sessionId: "s").contains { $0.baseModel.id == "senko-image" })
        XCTAssertFalse(store.agentLoopEntries(sessionId: "s").contains { $0.baseModel.id == "senko-voice" })
        // Without the capability (an older server) Senko's model stays text only; with it, pictures go to it.
        XCTAssertFalse(store.entry(for: "senko-managed/senko-default")!.model.capabilities.supportedModalities.contains(.imageInput))
        let seeing = json.replacingOccurrences(of: #""web_read":false"#, with: #""web_read":false,"vision":true"#)
        store.installManagedConfiguration(try decoder.decode(SenkoBootstrap.self, from: Data(seeing.utf8)))
        XCTAssertEqual(store.entry(for: "senko-managed/senko-default")!.model.capabilities.supportedModalities, [.textInput, .imageInput, .textOutput])
        let reduced = json.replacingOccurrences(of: #""media":{"image":{"id":"senko-image","name":"Senko Images"},"voice":{"id":"senko-voice","name":"Senko Voice"}}"#, with: #""media":{}"#)
        store.installManagedConfiguration(try decoder.decode(SenkoBootstrap.self, from: Data(reduced.utf8)))
        XCTAssertNil(store.group(for: "senko-managed-images")); XCTAssertNil(store.voiceOutputGroupId)
        XCTAssertEqual(store.agentLoopGroupIds, ["g"])
    }
    func testManagedReactivationPreservesPrimaryGroupSettingsAndPersistsNewMember() throws {
        let store = ProviderConfigStore(fileURL: file)
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let payload = #"{"schema_version":1,"config_version":"2","default_model":"old","models":[{"id":"old","name":"Senko","context_window":32768,"max_output_tokens":4096}],"capabilities":{"web_search":false,"web_read":false},"limits":{"daily_tokens":100000,"max_output_tokens":4096}}"#
        let key = "senko.managedOutputTokenLimit", prior = UserDefaults.standard.object(forKey: key)
        defer { if let prior { UserDefaults.standard.set(prior, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        store.installManagedConfiguration(try decoder.decode(SenkoBootstrap.self, from: Data(payload.utf8)))
        var expected = try XCTUnwrap(store.group(for: "senko-managed-default"))
        expected.name = "My Senko"
        expected.strategy = .loadBalance
        expected.fallbackStrategy = .always
        expected.defaultThinkingLevel = .high
        expected.contextLimitTokens = 8000
        expected.lastContextLimitTokens = 4000
        expected.addedMembers = ["senko-managed/old": Date(timeIntervalSince1970: 100)]
        expected.removedMembers = ["senko-managed/retired": Date(timeIntervalSince1970: 50)]
        store.updateGroup(expected)
        let refreshed = payload.replacingOccurrences(of: #""old""#, with: #""new""#)
        let bootstrap = try decoder.decode(SenkoBootstrap.self, from: Data(refreshed.utf8))
        expected.memberEntryIds = ["senko-managed/new"]
        for _ in 0..<2 {
            store.installManagedConfiguration(bootstrap)
            XCTAssertEqual(store.group(for: expected.id), expected)
            let saved = try JSONDecoder().decode(ProviderConfig.self, from: Data(contentsOf: file))
            XCTAssertEqual(saved.modelGroups.first { $0.id == expected.id }, expected)
        }
    }

    func testStoreDatabaseWritesSettleBeforeAuthoritativeReload() async throws {
        let keys = ["cloudSync.providerV3.enabled", "cloudSync.providerV3.migrationCompleted"]
        let prior = keys.map { UserDefaults.standard.object(forKey: $0) }
        UserDefaults.standard.set(true, forKey: keys[0])
        defer { for (key, value) in zip(keys, prior) {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        } }
        let database = try ProviderConfigDB(url: directory.appendingPathComponent("providers.sqlite"))
        let store = ProviderConfigStore(fileURL: file, database: database)
        store.applyConfig(sample())
        store.voiceOutputGroupId = "g"
        store.agentLoopModelEntryIds = ["p/m"]
        let expected = store.config, revision = store.configRevision
        await store.reloadFromDisk()
        XCTAssertEqual(store.config, expected)
        XCTAssertEqual(store.configRevision, revision)
        let dump = await store.db?.dumpProviderConfig()
        XCTAssertEqual(dump, expected)
        let rule = ThinkingRule(kind: .custom, scope: .allModels, wireFormat: nil, label: "Rule", id: "rule")
        let saved = await store.saveThinkingRule(rule, instanceId: "p", sortOrder: 0)
        XCTAssertTrue(saved)
        let rules = await store.thinkingRules(for: "p")
        XCTAssertEqual(rules.map(\.id), ["rule"])
        let deleted = await store.deleteThinkingRule(id: "rule", instanceId: "p")
        XCTAssertTrue(deleted)
        let empty = await store.thinkingRules(for: "p")
        XCTAssertTrue(empty.isEmpty)
    }

}
