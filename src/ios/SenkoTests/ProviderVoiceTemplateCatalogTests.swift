import XCTest
@testable import Senko

final class ProviderVoiceTemplateCatalogTests: XCTestCase {
    private func model(_ id: String, _ modality: ModelModality? = nil, name: String = "model") -> LLMModel {
        LLMModel(id: id, displayName: name, provider: "test", modalityOverride: modality, contextWindow: 2048)
    }
    private func entry(_ id: String, _ modality: ModelModality?, uuid: String = "old", provider: String = "p", custom: Bool = false) -> ModelEntry {
        ModelEntry(uuid: uuid, providerInstanceId: provider, model: model(id, modality),
            overrides: ModelOverrides(displayName: "User", maxOutputTokens: 55, modalityOverride: .vision, supportsReasoning: false),
            isCustom: custom, isHidden: true, userModifiedAt: Date(timeIntervalSince1970: 123))
    }
    private func config(_ entries: [ModelEntry]) -> ProviderConfig {
        var config = ProviderConfig.empty; config.modelEntries = entries
        config.modelGroups = [ModelGroup(id: "g", name: "Group", memberEntryIds: ["p/retired", "old"],
            addedMembers: ["p/retired": Date(timeIntervalSince1970: 10)])]
        config.agentLoopModelEntryIds = ["p/retired"]; config.agentLoopGroupIds = ["g"]
        config.defaultPrimaryGroupId = "g"; config.voiceOutputGroupId = "g"
        config.sessionBindings["s"] = SessionModelBinding(sessionId: "s", primarySource: .directEntry(modelEntryId: "old"), subModelSource: nil)
        config.deletedModelEntries = [ProviderConfigTombstone(id: "deleted", deletedAt: Date(timeIntervalSince1970: 12))]
        return config
    }
    private func template(_ models: [LLMModel], id: String = "p") -> ProviderVoiceTemplateCatalog.Template {
        .init(id: id, label: id, mockModels: models)
    }

    func testRetiredSeedDoesNotDeleteAPIModelSharingItsID() {
        for apiModality: ModelModality? in [nil, .textOnly, [.audioInput, .textOutput], [.textInput, .audioOutput], .vision] {
            let seed = entry("retired", .audioOutput, uuid: "seed")
            let api = entry("retired", apiModality, uuid: "api")
            let input = config([seed, api])
            let result = ProviderVoiceTemplateCatalog.reconcile(input, templates: [template([])])
            var expected = input; expected.modelEntries = [api]
            XCTAssertTrue(result.changed)
            XCTAssertEqual(result.config, expected)
        }
    }

    func testOnlyExactSingleAudioSeedShapesAreRetired() {
        let shapes: [ModelModality?] = [nil, [], .textOnly, .audioInput, .audioOutput,
            [.audioInput, .textOutput], [.textInput, .audioOutput], [.audioInput, .audioOutput], .fullMultimodal]
        let entries = shapes.enumerated().map { entry("m\($0.offset)", $0.element, uuid: "u\($0.offset)", custom: $0.offset % 2 == 0) }
        let input = config(entries)
        let result = ProviderVoiceTemplateCatalog.reconcile(input, templates: [template([])])
        XCTAssertEqual(result.config.modelEntries, entries.enumerated().filter { $0.offset != 3 && $0.offset != 4 }.map(\.element))
        XCTAssertEqual(result.config.modelGroups, input.modelGroups)
        XCTAssertEqual(result.config.agentLoopModelEntryIds, input.agentLoopModelEntryIds)
        XCTAssertEqual(result.config.deletedModelEntries, input.deletedModelEntries)
    }

    func testHealingReplacesWholeBaseModelButPreservesUserStateAndIdentity() {
        let input = config([entry("voice", .textOnly, custom: true)])
        var authoritative = model("voice", .audioOutput, name: "Template")
        authoritative.contextWindow = 999
        authoritative.reasoningEffortValues = ["high"]
        authoritative.effortDeclarationIsAuthoritative = true
        let result = ProviderVoiceTemplateCatalog.reconcile(input, templates: [template([authoritative])])
        let healed = result.config.modelEntries[0], old = input.modelEntries[0]
        XCTAssertTrue(result.changed)
        XCTAssertEqual(healed.baseModel, authoritative)
        XCTAssertEqual(healed.uuid, old.uuid)
        XCTAssertEqual(healed.overrides, old.overrides)
        XCTAssertEqual(healed.isCustom, old.isCustom)
        XCTAssertEqual(healed.isHidden, old.isHidden)
        XCTAssertEqual(healed.userModifiedAt, old.userModifiedAt)
    }

    func testEqualModalityDoesNotReplaceOtherBaseMetadataOrReportChange() {
        let input = config([entry("voice", .audioInput)])
        let result = ProviderVoiceTemplateCatalog.reconcile(input, templates: [template([model("voice", .audioInput, name: "Different")])])
        XCTAssertFalse(result.changed)
        XCTAssertEqual(result.config, input)
        XCTAssertFalse(ProviderVoiceTemplateCatalog.reconcile(input, templates: []).changed)
    }

    func testMissingModelsAppendInTemplateOrderIncludingDuplicateRows() {
        let input = config([entry("other", .textOnly, provider: "other")])
        var sequence = 0
        let models = [model("b", .audioOutput, name: "first"), model("a", .audioInput),
            model("b", .audioInput, name: "healed to first"), model("b", .audioOutput, name: "same modality kept")]
        let result = ProviderVoiceTemplateCatalog.reconcile(input, templates: [template(models)],
            makeUUID: { sequence += 1; return "new-\(sequence)" })
        XCTAssertEqual(sequence, 4)
        XCTAssertEqual(result.config.modelEntries.map(\.uuid), ["old", "new-1", "new-2", "new-3", "new-4"])
        XCTAssertEqual(result.config.modelEntries.map(\.baseModel.id), ["other", "b", "a", "b", "b"])
        XCTAssertEqual(result.config.modelEntries[3].baseModel, models[0])
        XCTAssertEqual(result.config.modelEntries[4].baseModel, models[3])
        for added in result.config.modelEntries.dropFirst() {
            XCTAssertEqual(added.overrides, ModelOverrides())
            XCTAssertFalse(added.isCustom); XCTAssertFalse(added.isHidden); XCTAssertNil(added.userModifiedAt)
        }
    }

    func testMissingSeedIsNotAddedWhenAnyEntryAlreadyHasItsID() {
        let input = config([entry("voice", .textOnly, custom: true), entry("voice", .audioOutput, uuid: "duplicate")])
        var allocations = 0
        let result = ProviderVoiceTemplateCatalog.reconcile(input, templates: [template([model("voice", .audioOutput)])],
            makeUUID: { allocations += 1; return "unexpected" })
        XCTAssertEqual(allocations, 0)
        XCTAssertEqual(result.config.modelEntries.map(\.uuid), ["old", "duplicate"])
        XCTAssertEqual(result.config.modelEntries.map(\.baseModel.modalityOverride), [.audioOutput, .audioOutput])
    }

    func testDuplicateInstancePlansApplyInOrderAndLeaveOtherProvidersInterleaved() {
        let input = config([entry("retired", .audioInput), entry("other", .textOnly, provider: "other"), entry("keep", .textOnly)])
        var sequence = 0
        let templates = [template([model("one", .audioOutput)]), template([model("two", .audioInput)])]
        let result = ProviderVoiceTemplateCatalog.reconcile(input, templates: templates,
            makeUUID: { sequence += 1; return "new-\(sequence)" })
        XCTAssertEqual(sequence, 2)
        XCTAssertEqual(result.config.modelEntries.map(\.baseModel.id), ["other", "keep", "two"])
        XCTAssertEqual(result.config.modelEntries.last?.uuid, "new-2")
        XCTAssertEqual(Array(result.config.modelEntries.prefix(2)), [input.modelEntries[1], input.modelEntries[2]])
    }

    func testSecondPassDoesNotAllocateOrChangeCompletedCatalog() {
        let input = config([entry("retired", .audioOutput), entry("voice", .textOnly)])
        let templates = [template([model("voice", .audioInput), model("new", .audioOutput)])]
        let first = ProviderVoiceTemplateCatalog.reconcile(input, templates: templates, makeUUID: { "allocated" })
        XCTAssertTrue(first.changed)
        let second = ProviderVoiceTemplateCatalog.reconcile(first.config, templates: templates, makeUUID: { XCTFail("Unexpected allocation"); return "bad" })
        XCTAssertFalse(second.changed)
        XCTAssertEqual(second.config, first.config)
    }
}
