import XCTest
@testable import Senko

final class ProviderCascadeDeletionTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 100)
    private func entry(_ uuid: String, provider: String = "p", model: String = "m") -> ModelEntry {
        ModelEntry(uuid: uuid, providerInstanceId: provider,
                   model: LLMModel(id: model, displayName: model, provider: "test"))
    }
    private func config(_ entries: [ModelEntry], members: [String]) -> ProviderConfig {
        var c = ProviderConfig.empty
        c.modelEntries = entries
        c.modelGroups = [ModelGroup(id: "g", name: "Group", memberEntryIds: members),
                         ModelGroup(id: "empty", name: "Empty", memberEntryIds: [])]
        c.agentLoopModelEntryIds = members
        c.defaultPrimaryGroupId = "g"; c.voiceInputGroupId = "g"
        c.sessionBindings["old"] = .init(sessionId: "old", primarySource: .directEntry(modelEntryId: "u"))
        return c
    }

    func testCascadeRemovesAllModelReferencesButOnlyDeletesActualOrCompositeRecords() {
        let input = config([entry("u"), entry("v"), entry("n", model: "n")],
                           members: ["p/m", "u", "v", "p:m", "alias", "n", "p:n", "p/n"])
        let result = ProviderInstanceEdits.removing("p", from: input, aliases: ["alias": "p/m"], now: { self.date })
        XCTAssertEqual(result.entryIDs, ["u", "v", "n", "p/m", "p/n"])
        XCTAssertEqual(result.groupIDs, ["g"])
        XCTAssertEqual(result.config.modelGroups.map(\.id), ["empty"])
        XCTAssertTrue(result.config.agentLoopModelEntryIds.isEmpty)
        XCTAssertNil(result.config.defaultPrimaryGroupId); XCTAssertNil(result.config.voiceInputGroupId)
        XCTAssertEqual(Set(result.config.deletedModelEntries.map(\.id)), Set(input.agentLoopModelEntryIds))
        XCTAssertEqual(result.config.sessionBindings, input.sessionBindings)
    }

    func testMixedGroupStampsEveryPresentAliasAndPreservesOtherHistory() {
        var input = config([entry("u"), entry("keep", provider: "q")], members: ["u", "alias", "q/m"])
        input.modelGroups[0].addedMembers = ["u": .distantPast, "alias": .distantPast, "q/m": .distantPast]
        input.modelGroups[0].removedMembers = ["historic": .distantPast]
        let result = ProviderInstanceEdits.removing("p", from: input, aliases: ["alias": "p/m"], now: { self.date })
        XCTAssertEqual(result.config.modelGroups[0].memberEntryIds, ["q/m"])
        XCTAssertEqual(result.config.modelGroups[0].addedMembers, ["q/m": .distantPast])
        XCTAssertEqual(result.config.modelGroups[0].removedMembers, ["historic": .distantPast, "u": date, "alias": date])
        XCTAssertEqual(result.config.defaultPrimaryGroupId, "g")
    }

    func testStaleAliasCannotDeleteSurvivingDirectReferenceOrCloudRow() {
        let input = config([entry("u"), entry("keep", provider: "q")], members: ["u", "keep"])
        let result = ProviderInstanceEdits.removing("p", from: input, aliases: ["keep": "p/m"], now: { self.date })
        XCTAssertEqual(result.config.modelGroups[0].memberEntryIds, ["keep"])
        XCTAssertFalse(result.entryIDs.contains("keep"))
        XCTAssertFalse(result.config.deletedModelEntries.contains { $0.id == "keep" })
    }

    func testLegacyCompositeDeleteCannotDeleteSurvivingUUIDRow() {
        let input = config([entry("u"), entry("p/m", provider: "q")], members: ["q/m"])
        let cascade = ProviderInstanceEdits.removing("p", from: input, now: { self.date })
        let single = ProviderEntryEdits.removing("p/m", from: input, aliases: [:], now: { self.date })
        XCTAssertEqual(cascade.entryIDs, ["u"])
        XCTAssertEqual(single.recordIDs, ["u"])
        XCTAssertEqual(cascade.config.modelEntries, [input.modelEntries[1]])
        XCTAssertEqual(single.config.modelEntries, [input.modelEntries[1]])
    }

    func testMalformedSharedUUIDStillRetainsOtherProvidersRow() {
        let input = config([entry("same"), entry("same", provider: "q")], members: ["q/m"])
        let result = ProviderInstanceEdits.removing("p", from: input, now: { self.date })
        XCTAssertEqual(result.config.modelEntries, [input.modelEntries[1]])
        XCTAssertEqual(result.entryIDs, ["p/m"])
        XCTAssertEqual(result.config.modelGroups, input.modelGroups)
    }

    func testMissingProviderDoesNotGuessOwnershipOfUnresolvedAliases() {
        let input = config([], members: ["old", "p/m"])
        let result = ProviderInstanceEdits.removing("p", from: input, aliases: ["old": "p/m"], now: { self.date })
        XCTAssertEqual(result.config.modelGroups, input.modelGroups)
        XCTAssertEqual(result.config.agentLoopModelEntryIds, input.agentLoopModelEntryIds)
        XCTAssertTrue(result.entryIDs.isEmpty); XCTAssertTrue(result.config.deletedModelEntries.isEmpty)
        XCTAssertEqual(result.config.deletedInstances, [.init(id: "p", deletedAt: date)])
    }

    func testRepeatedDeletionRetainsExplicitParentIntentAndDoesNotInventEntryDeletes() {
        let first = ProviderInstanceEdits.removing("p", from: config([entry("u")], members: ["u"]), now: { self.date })
        let second = ProviderInstanceEdits.removing("p", from: first.config, now: { self.date.addingTimeInterval(1) })
        XCTAssertTrue(second.entryIDs.isEmpty); XCTAssertTrue(second.groupIDs.isEmpty)
        XCTAssertEqual(second.config.deletedModelEntries, first.config.deletedModelEntries)
        XCTAssertEqual(second.config.deletedModelGroups, first.config.deletedModelGroups)
        XCTAssertEqual(second.config.deletedInstances, [.init(id: "p", deletedAt: date.addingTimeInterval(1))])
    }
}
