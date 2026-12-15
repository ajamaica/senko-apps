import XCTest
@testable import Senko

final class ProviderCatalogIndexTests: XCTestCase {
    private func entry(_ uuid: String, _ provider: String = "p", _ model: String = "m", hidden: Bool = false) -> ModelEntry {
        ModelEntry(uuid: uuid, providerInstanceId: provider,
            model: LLMModel(id: model, displayName: model, provider: "test"), isHidden: hidden)
    }

    func testCompositeThenUUIDThenAliasThenColonWithFirstDuplicateWins() {
        let entries = [entry("p/m", "q", "n"), entry("first"), entry("last"), entry("first", "r", "o")]
        let index = ProviderCatalogIndex.References(entries)
        let aliases = ["first": "q/n", "alias": "p/m", "p:m": "q/n"]
        XCTAssertEqual(index.resolve("p/m", aliases: aliases), entries[1])
        XCTAssertEqual(index.resolve("first", aliases: aliases), entries[1])
        XCTAssertEqual(index.resolve("alias", aliases: aliases), entries[1])
        XCTAssertEqual(index.resolve("p:m", aliases: aliases), entries[0])
        XCTAssertEqual(index.resolve("p:m", aliases: [:]), entries[1])
        XCTAssertNil(index.resolve("missing", aliases: aliases))
    }

    func testDanglingAliasFallsBackToColonWithoutFollowingAliasChains() {
        let entries = [entry("u")], index = ProviderCatalogIndex.References(entries)
        XCTAssertEqual(index.resolve("p:m", aliases: ["p:m": "missing"]), entries[0])
        XCTAssertNil(index.resolve("a", aliases: ["a": "b", "b": "p/m"]))
        XCTAssertNil(index.resolve("a", aliases: ["a": "u"]))
    }

    func testAliasChangesApplyToExistingSnapshot() {
        let entries = [entry("u"), entry("v", "q", "n")], index = ProviderCatalogIndex.References(entries)
        XCTAssertEqual(index.resolve("a", aliases: ["a": "p/m"]), entries[0])
        XCTAssertEqual(index.resolve("a", aliases: ["a": "q/n"]), entries[1])
        XCTAssertNil(index.resolve("a", aliases: [:]))
    }

    func testColonCollisionsRetainStorageOrder() {
        let entries = [entry("u", "a:b", "c"), entry("v", "a", "b:c")]
        XCTAssertEqual(ProviderCatalogIndex.References(entries).resolve("a:b:c", aliases: [:]), entries[0])
        XCTAssertEqual(ProviderCatalogIndex.References(entries.reversed()).resolve("a:b:c", aliases: [:]), entries[1])
    }

    func testBucketsRetainHiddenEntriesDuplicatesAndStorageOrder() {
        var config = ProviderConfig.empty
        config.modelEntries = [entry("u", hidden: true), entry("v", "q"), entry("w"), entry("u")]
        let index = ProviderCatalogIndex(config)
        XCTAssertEqual(index.entriesByProvider["p"], [config.modelEntries[0], config.modelEntries[2], config.modelEntries[3]])
        XCTAssertEqual(index.entriesByProvider["q"], [config.modelEntries[1]])
        XCTAssertNil(index.entriesByProvider["missing"])
    }

    func testFlatOrderUsesCreationRankThenModelWithStableOrphanTail() {
        var config = ProviderConfig.empty
        config.instances = [provider("q", 20), provider("p", 10)]
        config.modelEntries = [entry("o1", "orphan", "a"), entry("q", "q", "a"), entry("p2", "p", "z"),
                               entry("p1", "p", "a"), entry("o2", "other", "a")]
        let index = ProviderCatalogIndex(config)
        XCTAssertEqual(index.modelEntries.map(\.uuid), ["p1", "p2", "q", "o1", "o2"])
        XCTAssertEqual(index.modelEntries.map(\.uuid), ["p1", "p2", "q", "o1", "o2"])
    }

    func testDuplicateProvidersUseFirstForLookupAndLastCreationRankForFlatOrder() {
        var config = ProviderConfig.empty
        config.instances = [provider("p", 0), provider("q", 1), provider("p", 2)]
        config.modelEntries = [entry("p"), entry("q", "q")]
        config.modelGroups = [ModelGroup(id: "g", name: "First", memberEntryIds: []), ModelGroup(id: "g", name: "Last", memberEntryIds: [])]
        let index = ProviderCatalogIndex(config)
        XCTAssertEqual(index.instances["p"], config.instances[0])
        XCTAssertEqual(index.groups["g"], config.modelGroups[0])
        XCTAssertEqual(index.modelEntries.map(\.uuid), ["q", "p"])
    }

    func testIndexRetainsSnapshotAfterSourceValueMutation() {
        var config = ProviderConfig.empty
        config.modelEntries = [entry("u")]
        let index = ProviderCatalogIndex(config)
        config.modelEntries.removeAll()
        XCTAssertEqual(index.modelEntries.map(\.uuid), ["u"])
        XCTAssertEqual(index.references.resolve("p/m", aliases: [:])?.uuid, "u")
        XCTAssertTrue(ProviderCatalogIndex(config).modelEntries.isEmpty)
    }

    @MainActor
    func testStoreReloadReplacesWarmEntryProviderAndGroupLookups() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("providers.json")
        var config = ProviderConfig.empty
        config.instances = [provider("p", 1)]
        config.modelEntries = [entry("u")]
        config.modelGroups = [ModelGroup(id: "g", name: "Old", memberEntryIds: ["p/m"])]
        try JSONEncoder().encode(config).write(to: url)
        let store = ProviderConfigStore(fileURL: url)
        XCTAssertEqual(store.entry(for: "u")?.uuid, "u")
        XCTAssertEqual(store.instance(for: "p")?.id, "p")
        XCTAssertEqual(store.group(for: "g")?.name, "Old")
        XCTAssertEqual(store.modelEntries.map(\.uuid), ["u"])
        config.instances = [provider("q", 2)]
        config.modelEntries = [entry("v", "q", "n", hidden: true)]
        config.modelGroups = [ModelGroup(id: "h", name: "New", memberEntryIds: ["q/n"])]
        try JSONEncoder().encode(config).write(to: url)
        await store.reloadFromDisk()
        XCTAssertNil(store.entry(for: "u"))
        XCTAssertNil(store.instance(for: "p"))
        XCTAssertNil(store.group(for: "g"))
        XCTAssertEqual(store.entry(for: "v")?.uuid, "v")
        XCTAssertEqual(store.group(for: "h")?.name, "New")
        XCTAssertEqual(store.modelEntries.map(\.uuid), ["v"])
        XCTAssertTrue(store.visibleEntries(for: "q").isEmpty)
    }

    @MainActor
    func testStoreLearningNewAliasUpdatesWarmLookup() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("providers.json")
        var config = ProviderConfig.empty
        config.instances = [provider("p", 1)]
        config.modelEntries = [entry("u"), entry("v", "p", "n")]
        try JSONEncoder().encode(config).write(to: url)
        let store = ProviderConfigStore(fileURL: url)
        XCTAssertNil(store.entry(for: "alias"))
        store.learnLegacyUuids(["alias": "p/m"])
        XCTAssertEqual(store.entry(for: "alias")?.uuid, "u")
        store.learnLegacyUuids(["alias": "p/n"])
        XCTAssertEqual(store.entry(for: "alias")?.uuid, "v")
    }

    private func provider(_ id: String, _ time: TimeInterval) -> ProviderInstance {
        ProviderInstance(id: id, label: id, providerType: .openAI, credentialType: .apiKey, createdAt: Date(timeIntervalSince1970: time))
    }
}
