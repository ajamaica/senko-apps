import XCTest
@testable import Senko

@MainActor
final class ModelGroupSettingsTests: XCTestCase {
    func testEditsReadCurrentGroupAndPreserveConcurrentFields() {
        var current: ModelGroup? = ModelGroup(id: "group", name: "remote", memberEntryIds: ["a", "b", "new"], strategy: .loadBalance)
        var writes = 0
        XCTAssertTrue(editModelGroup(id: "group", edit: .order(["b", "gone", "b", "a"]), read: { current }, write: { current = $0; writes += 1 }))
        XCTAssertEqual(current?.memberEntryIds, ["b", "a", "new"])
        XCTAssertEqual(current?.name, "remote")
        XCTAssertEqual(current?.strategy, .loadBalance)
        XCTAssertEqual(writes, 1)
        XCTAssertTrue(editModelGroup(id: "group", edit: .remove(["a"]), read: { current }, write: { current = $0 }))
        XCTAssertEqual(current?.memberEntryIds, ["b", "new"])
    }

    func testDisplayedMoveSurvivesConcurrentRemovalAndRetainsNewMembers() throws {
        let displayed = ["a", "b", "c"]
        let move = try XCTUnwrap(ModelGroupEdit.reordering(displayedIDs: displayed, from: IndexSet(integer: 2), to: 0))
        for latestMembers in [["b", "c"], ["b", "c", "new"]] {
            var current: ModelGroup? = ModelGroup(id: "group", name: "Remote name", memberEntryIds: latestMembers,
                                                 defaultThinkingLevel: .ultra)
            var writes = 0
            XCTAssertTrue(editModelGroup(id: "group", edit: move, read: { current }, write: { current = $0; writes += 1 }))
            XCTAssertEqual(current?.memberEntryIds, latestMembers.count == 2 ? ["c", "b"] : ["c", "b", "new"])
            XCTAssertEqual(current?.name, "Remote name")
            XCTAssertEqual(current?.defaultThinkingLevel, .ultra)
            XCTAssertEqual(writes, 1)
        }
    }

    func testDisplayedMoveRejectsInvalidOffsets() {
        let displayed = ["a", "b", "c"]
        XCTAssertNil(ModelGroupEdit.reordering(displayedIDs: displayed, from: IndexSet(integer: 3), to: 0))
        XCTAssertNil(ModelGroupEdit.reordering(displayedIDs: displayed, from: IndexSet(integer: 0), to: 4))
        XCTAssertNil(ModelGroupEdit.reordering(displayedIDs: displayed, from: IndexSet(integer: 0), to: -1))
        XCTAssertNil(ModelGroupEdit.reordering(displayedIDs: displayed, from: IndexSet(), to: 0))
    }

    func testMissingAndManagedGroupsNeverWrite() {
        for group in [nil, ModelGroup(id: "senko-managed-test", name: "Managed", memberEntryIds: [])] {
            XCTAssertFalse(editModelGroup(id: group?.id ?? "missing", edit: .name("changed"), read: { group }, write: { _ in XCTFail("guard must reject") }))
        }
    }

    func testContextLegacyAndUnlimitedRoundTrip() {
        XCTAssertEqual(GroupContext.index(350_000), 3)
        XCTAssertEqual(GroupContext.label(350_000), "350K")
        XCTAssertEqual(GroupContext.index(nil), 6)
        XCTAssertEqual(GroupContext.value(5.6), Int.max)
        XCTAssertEqual(GroupContext.value(-5), 32_000)
        XCTAssertEqual(GroupContext.value(99), Int.max)
        XCTAssertEqual(GroupContext.label(1_000_000), "1M")
        XCTAssertEqual(GroupContext.label(1_500_000), "1500K")
        var current: ModelGroup? = ModelGroup(id: "g", name: "g", memberEntryIds: [], contextLimitTokens: 350_000)
        func edit(_ event: ModelGroupEdit) { _ = editModelGroup(id: "g", edit: event, read: { current }, write: { current = $0 }) }
        edit(.contextEnabled(false))
        XCTAssertNil(current?.contextLimitTokens)
        XCTAssertEqual(current?.lastContextLimitTokens, 350_000)
        edit(.contextEnabled(true))
        XCTAssertEqual(current?.contextLimitTokens, 350_000)
        edit(.contextValue(Int.max))
        edit(.contextEnabled(false))
        edit(.contextEnabled(true))
        XCTAssertEqual(current?.contextLimitTokens, Int.max)
    }

    func testThinkingClampOnlySelectionAndRemovalAndSortedAdd() {
        var current: ModelGroup? = ModelGroup(id: "g", name: "g", memberEntryIds: ["b"], defaultThinkingLevel: .ultra)
        func edit(_ event: ModelGroupEdit) { _ = editModelGroup(id: "g", edit: event, read: { current }, write: { current = $0 }, ceiling: { _ in .low }) }
        edit(.order(["b"]))
        XCTAssertEqual(current?.defaultThinkingLevel, .ultra)
        edit(.thinking(.high))
        XCTAssertEqual(current?.defaultThinkingLevel, .low)
        edit(.thinkingEnabled(true))
        XCTAssertEqual(current?.defaultThinkingLevel, .medium)
        edit(.add(["z", "a", "b"]))
        XCTAssertEqual(current?.memberEntryIds, ["b", "a", "z"])
        edit(.remove(["z"]))
        XCTAssertEqual(current?.defaultThinkingLevel, .low)
    }
    func testThinkingPresentationResolvesMembersOnceAndKeepsSparseAndFallbackChoices() {
        let sparse = ModelEntry(providerInstanceId: "fixture", model: LLMModel(id: "sparse", displayName: "Sparse", provider: "fixture",
            supportsReasoning: true, reasoningEffortValues: ["high", "max"]))
        let off = ModelEntry(providerInstanceId: "fixture", model: LLMModel(id: "off", displayName: "Off", provider: "fixture"),
            overrides: ModelOverrides(maxThinkingLevel: .off))
        let group = ModelGroup(name: "Sparse", memberEntryIds: [sparse.id, off.id, "missing"])
        var reads: [String] = []
        let view = GroupThinkingPresentation(group: group, entry: { id in
            reads.append(id)
            return [sparse, off].first { $0.id == id }
        })
        XCTAssertEqual(reads, group.memberEntryIds)
        XCTAssertEqual(view.levels, [.high, .max])
        XCTAssertEqual(view.selection(.medium), .high)
        XCTAssertEqual(view.selection(.ultra), .max)
        let clipped = ModelEntry(providerInstanceId: "fixture", model: sparse.baseModel, overrides: ModelOverrides(maxThinkingLevel: .low))
        let clippedView = GroupThinkingPresentation(group: ModelGroup(name: "Clipped", memberEntryIds: [clipped.id]), entry: { _ in clipped })
        XCTAssertEqual(clippedView.levels, [.low])
        let empty = GroupThinkingPresentation(group: ModelGroup(name: "Empty", memberEntryIds: []), entry: { _ in nil })
        XCTAssertEqual(empty.ceiling, .xhigh)
        XCTAssertEqual(empty.levels, [.low, .medium, .high, .xhigh])
    }

    func testFirstContextEnableRetainsNativeLastValuePolicy() {
        var group: ModelGroup? = ModelGroup(id: "g", name: "g", memberEntryIds: [])
        XCTAssertTrue(editModelGroup(id: "g", edit: .contextEnabled(true), read: { group }, write: { group = $0 }))
        XCTAssertEqual(group?.contextLimitTokens, 128_000)
        XCTAssertNil(group?.lastContextLimitTokens, "Swift remembers only explicit values or a disabled current value")
    }

}
