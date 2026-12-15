import XCTest
@testable import Senko

final class ProviderCatalogRefreshTests: XCTestCase {
    private func model(_ id: String, name: String? = nil, modality: ModelModality? = nil) -> LLMModel {
        LLMModel(id: id, displayName: name ?? id, provider: "test", modalityOverride: modality)
    }
    private func entry(_ id: String, uuid: String? = nil, custom: Bool = false, provider: String = "p") -> ModelEntry {
        ModelEntry(uuid: uuid ?? id, providerInstanceId: provider, model: model(id),
            overrides: ModelOverrides(displayName: "edit-" + (uuid ?? id), maxOutputTokens: 99, supportsReasoning: false),
            isCustom: custom, isHidden: true, userModifiedAt: Date(timeIntervalSince1970: 123))
    }
    private func config(_ entries: [ModelEntry]) -> ProviderConfig {
        var value = ProviderConfig.empty
        value.modelEntries = entries
        value.defaultPrimaryGroupId = "g"; value.defaultSubGroupId = "sub"
        value.voiceInputGroupId = "in"; value.voiceOutputGroupId = "out"; value.visionGroupId = "vision"
        value.agentLoopGroupIds = ["g", "g"]
        value.deletedModelEntries = [ProviderConfigTombstone(id: "gone", deletedAt: Date(timeIntervalSince1970: 1))]
        return value
    }
    private func refreshed(_ input: ProviderConfig, _ models: [LLMModel], templates: [LLMModel] = []) -> ProviderConfig {
        ProviderCatalogRefresh.reconcile(input, instanceId: "p", models: models, templateModels: templates,
            infer: { $0 }, makeUUID: { "new" }).config
    }

    func testIncomingFirstOccurrenceAndLastNonCustomExistingOverlayWin() {
        let last = entry("m", uuid: "z-last")
        let original = config([entry("m", uuid: "custom-first", custom: true), entry("m", uuid: "a-first"),
            last, entry("m", uuid: "custom-last", custom: true)])
        let result = refreshed(original, [model("m", name: "first API"), model("m", name: "duplicate API")])
        XCTAssertEqual(result.modelEntries.count, 1)
        let survivor = result.modelEntries[0]
        XCTAssertEqual(survivor.uuid, last.uuid)
        XCTAssertEqual(survivor.baseModel.displayName, "first API")
        XCTAssertEqual(survivor.overrides, last.overrides)
        XCTAssertEqual(survivor.userModifiedAt, last.userModifiedAt)
        XCTAssertTrue(survivor.isHidden)
        XCTAssertFalse(survivor.isCustom)
    }

    func testCustomConversionKeepsIdentityAndOnlyNewModelsAllocateUUIDs() {
        let original = config([entry("custom", uuid: "first", custom: true), entry("custom", uuid: "last", custom: true)])
        var allocations = 0
        let result = ProviderCatalogRefresh.reconcile(original, instanceId: "p",
            models: [model("custom"), model("fresh"), model("fresh")], templateModels: [], infer: { $0 },
            makeUUID: { allocations += 1; return "allocated-\(allocations)" }).config
        XCTAssertEqual(allocations, 1)
        XCTAssertEqual(result.modelEntries.map(\.uuid), ["last", "allocated-1"])
        XCTAssertEqual(result.modelEntries.map(\.isCustom), [false, false])
        XCTAssertEqual(result.modelEntries[0].overrides, original.modelEntries[1].overrides)
        XCTAssertEqual(result.modelEntries[1].overrides, ModelOverrides())
        XCTAssertFalse(result.modelEntries[1].isHidden)
        XCTAssertNil(result.modelEntries[1].userModifiedAt)
    }

    func testRefreshInfersIncomingThenMissingCustomButNeverUntouchedVoiceSeeds() {
        let original = config([entry("custom", custom: true), entry("voice"), entry("api"), entry("custom", uuid: "duplicate", custom: true)])
        var inferred: [String] = []
        let result = ProviderCatalogRefresh.reconcile(original, instanceId: "p", models: [model("api"), model("api")],
            templateModels: [model("voice", modality: .audioOutput)], infer: { model in
                inferred.append(model.id)
                var copy = model; copy.contextWindow = 12345; return copy
            }).config
        XCTAssertEqual(inferred, ["api", "custom", "custom"])
        XCTAssertEqual(result.modelEntries.map(\.baseModel.id), ["api", "custom", "custom", "voice"])
        XCTAssertEqual(result.modelEntries.prefix(3).map(\.baseModel.contextWindow), [12345, 12345, 12345])
        XCTAssertEqual(result.modelEntries.last, original.modelEntries[1])
    }

    func testVoiceTemplateOverridesOnlyAudioEntriesAndPreservesFullInferredMetadata() {
        var rich = model("voice", modality: .vision)
        rich.reasoningEffortValues = ["high"]
        rich.declaresNoEffortTiers = false
        rich.effortDeclarationIsAuthoritative = true
        rich.interleavedReasoningField = "reasoning"
        let result = ProviderCatalogRefresh.reconcile(config([]), instanceId: "p",
            models: [rich, model("text")], templateModels: [model("voice", modality: .audioInput),
                model("voice", modality: .audioOutput), model("voice", modality: .textOnly), model("text", modality: .textOnly)],
            infer: { $0 }, makeUUID: { "new" }).config
        var expected = rich; expected.modalityOverride = .audioOutput
        XCTAssertEqual(result.modelEntries[0].baseModel, expected)
        XCTAssertNil(result.modelEntries[1].baseModel.modalityOverride)
    }

    func testMissingVoiceSeedSurvivesEvenIfItsCurrentModalityWasCorrupted() {
        let original = config([entry("voice"), entry("text-template"), entry("stray-audio")])
        let result = refreshed(original, [], templates: [model("voice", modality: .audioOutput), model("text-template", modality: .textOnly)])
        XCTAssertEqual(result.modelEntries, [original.modelEntries[0]])
    }

    func testSuspiciousShrinkUsesUniqueIncomingCountAndExistingRowCountAtBoundary() {
        for oldCount in 0...6 {
            for fetchedCount in 0...6 {
                var input = config((0..<oldCount).map { entry("m\($0)") })
                let refs = input.modelEntries.map(\.id)
                input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: refs)]
                input.agentLoopModelEntryIds = refs
                let fetched = (0..<fetchedCount).map { model("m\($0)") }
                let result = refreshed(input, fetched + fetched)
                let expected = oldCount >= 4 && fetchedCount * 2 < oldCount
                    ? refs : refs.filter { Int($0.dropFirst(3))! < fetchedCount }
                XCTAssertEqual(result.modelGroups[0].memberEntryIds, expected, "old=\(oldCount) fetched=\(fetchedCount)")
                XCTAssertEqual(result.agentLoopModelEntryIds, expected)
            }
        }
    }

    func testHealthyPruneRemovesOnlyLostCompositeReferencesAndKeepsMetadata() {
        var input = config([entry("gone", uuid: "legacy"), entry("stay")])
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["p/gone", "legacy", "p/stay", "unknown", "p/gone"],
            addedMembers: ["p/gone": Date(timeIntervalSince1970: 1)], removedMembers: ["p/gone": Date(timeIntervalSince1970: 2)])]
        input.agentLoopModelEntryIds = input.modelGroups[0].memberEntryIds
        input.sessionBindings["s"] = SessionModelBinding(sessionId: "s", primarySource: .directEntry(modelEntryId: "p/gone"), subModelSource: nil)
        let result = refreshed(input, [model("stay")])
        var expected = input
        expected.modelEntries = result.modelEntries
        expected.modelGroups[0].memberEntryIds = ["legacy", "p/stay", "unknown"]
        expected.agentLoopModelEntryIds = expected.modelGroups[0].memberEntryIds
        XCTAssertEqual(result, expected)
    }

    func testUnrelatedProvidersKeepOrderAndTargetEntriesAppendInPolicyOrder() {
        let input = config([entry("first", provider: "other"), entry("voice"), entry("custom", custom: true),
            entry("second", provider: "other"), entry("api")])
        let result = refreshed(input, [model("api")], templates: [model("voice", modality: .audioOutput)])
        XCTAssertEqual(result.modelEntries.map(\.baseModel.id), ["first", "second", "api", "custom", "voice"])
        XCTAssertEqual(Array(result.modelEntries.prefix(2)), [input.modelEntries[0], input.modelEntries[3]])
    }

    func testCompositeCollisionWithAnotherProviderPreventsPruningAsBefore() {
        var input = config([entry("path/model"), entry("model", provider: "p/path")])
        input.modelGroups = [ModelGroup(id: "g", name: "g", memberEntryIds: ["p/path/model"])]
        input.agentLoopModelEntryIds = ["p/path/model"]
        let result = refreshed(input, [])
        XCTAssertEqual(result.modelEntries, [input.modelEntries[1]])
        XCTAssertEqual(result.modelGroups, input.modelGroups)
        XCTAssertEqual(result.agentLoopModelEntryIds, input.agentLoopModelEntryIds)
    }
}
