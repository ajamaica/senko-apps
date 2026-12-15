import XCTest
@testable import Senko

final class ProviderAliasLearningTests: XCTestCase {
    func testEmptyAndEqualBatchesDoNotNormalizeOrProduceWrites() {
        var config = ProviderConfig.empty
        config.agentLoopModelEntryIds = ["old"]
        XCTAssertNil(ProviderAliasLearning(pairs: [:], aliases: ["old": "p/m"], config: config))
        XCTAssertNil(ProviderAliasLearning(pairs: ["old": "p/m"], aliases: ["old": "p/m"], config: config))
    }

    func testIncomingValuesReplaceConflictsAndPreserveOtherAliases() throws {
        let plan = try XCTUnwrap(ProviderAliasLearning(pairs: ["a": "p/new", "b": "p/b"],
            aliases: ["a": "p/old", "keep": "q/m"], config: .empty))
        XCTAssertEqual(plan.aliases, ["a": "p/new", "b": "p/b", "keep": "q/m"])
        XCTAssertEqual(plan.changes, ["a→p/new", "b→p/b"])
        XCTAssertNil(plan.normalizedConfig)
    }

    func testUnchangedPairsDoNotInflateDiagnostics() throws {
        let plan = try XCTUnwrap(ProviderAliasLearning(pairs: ["a": "p/a", "b": "p/b"], aliases: ["a": "p/a"], config: .empty))
        XCTAssertEqual(plan.changes, ["b→p/b"])
        XCTAssertEqual(plan.aliases, ["a": "p/a", "b": "p/b"])
    }

    func testNormalizationUsesCompleteMergedMapAndKeepsUnknownReferences() throws {
        var config = ProviderConfig.empty
        config.modelGroups = [ModelGroup(id: "g", name: "G", memberEntryIds: ["old", "new", "unknown", "old"])]
        config.agentLoopModelEntryIds = ["old", "new", "unknown"]
        let plan = try XCTUnwrap(ProviderAliasLearning(pairs: ["new": "p/m"], aliases: ["old": "p/m"], config: config))
        let normalized = try XCTUnwrap(plan.normalizedConfig)
        XCTAssertEqual(normalized.modelGroups[0].memberEntryIds, ["p/m", "unknown"])
        XCTAssertEqual(normalized.agentLoopModelEntryIds, ["p/m", "unknown"])
        XCTAssertEqual(config.modelGroups[0].memberEntryIds, ["old", "new", "unknown", "old"])
    }

    func testMembershipHistoryMergesLatestTimestamps() throws {
        let old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2)
        var config = ProviderConfig.empty
        config.modelGroups = [ModelGroup(id: "g", name: "G", memberEntryIds: ["old"],
            addedMembers: ["old": new, "p/m": old], removedMembers: ["old": old, "p/m": new])]
        let plan = try XCTUnwrap(ProviderAliasLearning(pairs: ["old": "p/m"], aliases: [:], config: config))
        XCTAssertEqual(plan.normalizedConfig?.modelGroups[0].addedMembers, ["p/m": new])
        XCTAssertEqual(plan.normalizedConfig?.modelGroups[0].removedMembers, ["p/m": new])
    }

    func testBindingsKeepOriginalUUIDAndExistingExplicitComposite() throws {
        var config = ProviderConfig.empty
        config.sessionBindings = ["a": .init(sessionId: "a", primarySource: .directEntry(modelEntryId: "old")),
            "b": .init(sessionId: "b", primarySource: .directEntry(modelEntryId: "old", compositeKey: "keep/m")),
            "c": .init(sessionId: "c", primarySource: .group(groupId: "g", resolvedEntryId: "old"))]
        let plan = try XCTUnwrap(ProviderAliasLearning(pairs: ["old": "p/m"], aliases: [:], config: config))
        XCTAssertEqual(plan.normalizedConfig?.sessionBindings["a"]?.primarySource, .directEntry(modelEntryId: "old", compositeKey: "p/m"))
        XCTAssertEqual(plan.normalizedConfig?.sessionBindings["b"], config.sessionBindings["b"])
        XCTAssertEqual(plan.normalizedConfig?.sessionBindings["c"]?.primarySource, .group(groupId: "g", resolvedEntryId: "p/m"))
    }

    func testIdentityAliasCanBeLearnedWithoutSavingUnchangedConfig() throws {
        var config = ProviderConfig.empty; config.agentLoopModelEntryIds = ["same"]
        let plan = try XCTUnwrap(ProviderAliasLearning(pairs: ["same": "same"], aliases: [:], config: config))
        XCTAssertEqual(plan.aliases, ["same": "same"]); XCTAssertNil(plan.normalizedConfig)
    }

    func testAliasSerializationRoundTripsUnusualKeysAndValues() throws {
        let aliases = ["": "", "slash/key": "p/model", "\"quoted\"": "line\nbreak", "日本語": "p/音声"]
        let plan = try XCTUnwrap(ProviderAliasLearning(pairs: aliases, aliases: [:], config: .empty))
        let decoded = try JSONDecoder().decode([String: String].self, from: Data(plan.persistedJSON.utf8))
        XCTAssertEqual(decoded, aliases)
    }
}
