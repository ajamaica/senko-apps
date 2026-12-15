import XCTest
@testable import Senko

final class ProviderConfigReferenceTransformTests: XCTestCase {
    private func entry(_ uuid: String, model: String = "model", custom: Bool = false,
                       edited: Double? = nil, hidden: Bool = false, name: String? = nil) -> ModelEntry {
        ModelEntry(uuid: uuid, providerInstanceId: "p", model: LLMModel(id: model, displayName: uuid, provider: "test"),
            overrides: ModelOverrides(displayName: name), isCustom: custom, isHidden: hidden,
            userModifiedAt: edited.map { Date(timeIntervalSince1970: $0) })
    }

    private func config(_ entries: [ModelEntry] = []) -> ProviderConfig {
        ProviderConfig(instances: [], modelEntries: entries, modelGroups: [], defaultPrimaryGroupId: nil,
                       defaultSubGroupId: nil, sessionBindings: [:])
    }

    func testDuplicateCollapseRetainsFirstSeenCatalogGroupOrder() {
        var observed = Set<String>()
        for _ in 0..<40 {
            let models = ["z", "b", "x", "a", "q", "d", "h", "f"]
            let input = config(models.map { entry("first-"+$0, model: $0) } + [entry("duplicate-z", model: "z")])
            let result = ProviderConfigReferenceTransforms.deduplicate(input)
            observed.insert(result.config.modelEntries.map { $0.baseModel.id }.joined(separator: ","))
        }
        XCTAssertEqual(observed, ["z,b,x,a,q,d,h,f"])
    }

    func testRepresentativeAndNewestOverlayAreSelectedIndependently() {
        let input = config([entry("z", edited: 2), entry("custom", custom: true, edited: 20, hidden: true, name: "Edited"), entry("a", edited: 1)])
        let result = ProviderConfigReferenceTransforms.deduplicate(input)
        let survivor = result.config.modelEntries.first
        XCTAssertEqual(survivor?.uuid, "a")
        XCTAssertEqual(survivor?.baseModel.displayName, "a")
        XCTAssertEqual(survivor?.isCustom, false)
        XCTAssertEqual(survivor?.isHidden, true)
        XCTAssertEqual(survivor?.overrides.displayName, "Edited")
        XCTAssertEqual(survivor?.userModifiedAt, Date(timeIntervalSince1970: 20))
        XCTAssertEqual(result.prunedEntryIds, ["z", "custom"])
    }

    func testOverlayTimestampTiesKeepFirstEditedCandidateAndSameUUIDKeepsStableRepresentative() {
        let result = ProviderConfigReferenceTransforms.deduplicate(config([
            entry("a", edited: 1), entry("z", edited: 20, hidden: true, name: "first"),
            entry("y", edited: 20, name: "second")]))
        XCTAssertEqual(result.config.modelEntries.first?.overrides.displayName, "first")
        var same = config([entry("a", name: "first"), entry("a", name: "second")])
        same.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["a", "a"])]
        let collapsed = ProviderConfigReferenceTransforms.deduplicate(same)
        XCTAssertEqual(collapsed.config.modelEntries.first?.overrides.displayName, "first")
        XCTAssertEqual(collapsed.prunedEntryIds, [])
        XCTAssertEqual(collapsed.config.modelGroups[0].memberEntryIds, ["a", "a"])
    }

    func testNoDuplicateAndEmptyAliasFastPathsLeaveReferencesUntouched() {
        var input = config([entry("a"), entry("b", model: "other")])
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["a", "a", "unknown"])]
        input.agentLoopModelEntryIds = ["a", "a"]
        let result = ProviderConfigReferenceTransforms.deduplicate(input)
        XCTAssertEqual(result.config, input)
        XCTAssertTrue(result.prunedEntryIds.isEmpty)
        var normalized = input
        XCTAssertFalse(ProviderConfigReferenceTransforms.normalize(&normalized, aliases: [:]))
        XCTAssertEqual(normalized, input)
    }

    func testDeduplicationRewritesGroupAndAgentReferencesButKeepsExistingBindingPolicy() {
        var input = config([entry("z"), entry("a")])
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["z", "missing", "a", "p/model", "missing"],
            addedMembers: ["z": Date(timeIntervalSince1970: 10), "a": Date(timeIntervalSince1970: 2)],
            removedMembers: ["z": Date(timeIntervalSince1970: 3), "a": Date(timeIntervalSince1970: 4)])]
        input.agentLoopModelEntryIds = ["z", "a", "unknown"]
        input.sessionBindings["s"] = SessionModelBinding(sessionId: "s", primarySource: .directEntry(modelEntryId: "z"), subModelSource: nil)
        let result = ProviderConfigReferenceTransforms.deduplicate(input).config
        XCTAssertEqual(result.modelGroups[0].memberEntryIds, ["a", "missing", "p/model"])
        XCTAssertEqual(result.modelGroups[0].addedMembers, ["a": Date(timeIntervalSince1970: 10)])
        XCTAssertEqual(result.modelGroups[0].removedMembers, ["a": Date(timeIntervalSince1970: 4)])
        XCTAssertEqual(result.agentLoopModelEntryIds, ["a", "unknown"])
        XCTAssertEqual(result.sessionBindings, input.sessionBindings)
    }

    func testNormalizationPreservesDowngradeUUIDAndExplicitCompositeKey() {
        var input = config()
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["legacy", "unknown", "p/model"],
            addedMembers: ["legacy": Date(timeIntervalSince1970: 1)])]
        input.agentLoopModelEntryIds = ["legacy", "unknown"]
        input.sessionBindings = [
            "fill": SessionModelBinding(sessionId: "fill", primarySource: .directEntry(modelEntryId: "legacy"),
                subModelSource: .group(groupId: "g", resolvedEntryId: "legacy")),
            "keep": SessionModelBinding(sessionId: "keep", primarySource: .directEntry(modelEntryId: "legacy", compositeKey: ""),
                subModelSource: .directEntry(modelEntryId: "unknown")),
        ]
        XCTAssertTrue(ProviderConfigReferenceTransforms.normalize(&input, aliases: ["legacy": "p/model"]))
        XCTAssertEqual(input.modelGroups[0].memberEntryIds, ["p/model", "unknown"])
        XCTAssertEqual(input.agentLoopModelEntryIds, ["p/model", "unknown"])
        XCTAssertEqual(input.sessionBindings["fill"]?.primarySource, .directEntry(modelEntryId: "legacy", compositeKey: "p/model"))
        XCTAssertEqual(input.sessionBindings["fill"]?.subModelSource, .group(groupId: "g", resolvedEntryId: "p/model"))
        XCTAssertEqual(input.sessionBindings["keep"]?.primarySource, .directEntry(modelEntryId: "legacy", compositeKey: ""))
        XCTAssertEqual(input.sessionBindings["keep"]?.subModelSource, .directEntry(modelEntryId: "unknown"))
        XCTAssertFalse(ProviderConfigReferenceTransforms.normalize(&input, aliases: ["legacy": "p/model"]))
    }

    func testIdentityTimestampMappingDoesNotReportAChangeForever() {
        var input = config()
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["same"],
            addedMembers: ["same": Date(timeIntervalSince1970: 1)], removedMembers: ["same": Date(timeIntervalSince1970: 2)])]
        let original = input
        XCTAssertFalse(ProviderConfigReferenceTransforms.normalize(&input, aliases: ["same": "same"]))
        XCTAssertFalse(ProviderConfigReferenceTransforms.normalize(&input, aliases: ["same": "same"]))
        XCTAssertEqual(input, original)
    }

    func testTimestampChainsApplyOneStepWithoutLosingSourceValues() {
        var observed = Set<String>()
        for _ in 0..<40 {
            var input = config()
            input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["a", "b"],
                addedMembers: ["a": Date(timeIntervalSince1970: 100), "b": Date(timeIntervalSince1970: 1)])]
            XCTAssertTrue(ProviderConfigReferenceTransforms.normalize(&input, aliases: ["a": "b", "b": "c"]))
            XCTAssertEqual(input.modelGroups[0].memberEntryIds, ["b", "c"])
            let dates = input.modelGroups[0].addedMembers
            observed.insert(dates.keys.sorted().map { "\($0)=\(dates[$0]!.timeIntervalSince1970)" }.joined(separator: ","))
        }
        XCTAssertEqual(observed, ["b=100.0,c=1.0"])
    }

    func testTimestampMergeKeepsMaximaLegacyFloorAndUnknownReferences() {
        var input = config()
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["u", "v", "unknown", "unknown"],
            addedMembers: ["u": Date(timeIntervalSince1970: 1), "v": Date(timeIntervalSince1970: 9), "target": Date(timeIntervalSince1970: 5)],
            removedMembers: ["u": Date(timeIntervalSince1970: -1e12)])]
        XCTAssertTrue(ProviderConfigReferenceTransforms.normalize(&input, aliases: ["u": "target", "v": "target"]))
        XCTAssertEqual(input.modelGroups[0].memberEntryIds, ["target", "unknown"])
        XCTAssertEqual(input.modelGroups[0].addedMembers, ["target": Date(timeIntervalSince1970: 9)])
        XCTAssertEqual(input.modelGroups[0].removedMembers, ["target": .distantPast])
    }

    func testUnrelatedAliasesDoNotMakeUnchangedNonfiniteTimestampsDirty() {
        var input = config()
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["unknown"],
            addedMembers: ["unknown": Date(timeIntervalSince1970: .nan)], removedMembers: ["unknown": Date(timeIntervalSince1970: .infinity)])]
        let before = input.modelGroups[0].addedMembers["unknown"]!.timeIntervalSinceReferenceDate.bitPattern
        XCTAssertFalse(ProviderConfigReferenceTransforms.normalize(&input, aliases: ["other": "target"]))
        XCTAssertEqual(input.modelGroups[0].addedMembers["unknown"]!.timeIntervalSinceReferenceDate.bitPattern, before)
    }
}
