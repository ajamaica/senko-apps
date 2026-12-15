import Foundation

@main struct AdapterChecks {
    static func main() throws {
        var model = LLMModel(id: "sample", displayName: "Catalog", provider: "Sample",
                             modalityOverride: [.textInput, .textOutput, .imageInput], contextWindow: 8192,
                             maxOutputTokens: 1024, supportsReasoning: true, interleavedReasoningField: "reasoning_content",
                             reasoningEffortValues: ["low", "high"], declaresNoEffortTiers: false)
        model.effortDeclarationIsAuthoritative = true
        let entry = ModelEntry(uuid: "stable", providerInstanceId: "instance", model: model,
                               overrides: ModelOverrides(maxThinkingLevel: .high), isCustom: true)
        let snapshot = ModelEditorAdapter.snapshot(entry)
        var draft = try ModelEditorPolicy.evaluate(.seed, entry: snapshot).draft
        draft.modelId = "  renamed  "
        draft.displayName = "  User name  "
        draft.contextWindowText = "20000"
        draft.thinking = false
        draft.hidden = true
        let patch = try ModelEditorPolicy.evaluate(.save, entry: snapshot, draft: draft).patch!
        let saved = try ModelEditorAdapter.apply(patch, to: entry, now: Date(timeIntervalSince1970: 123))
        precondition(saved.uuid == entry.uuid && saved.providerInstanceId == entry.providerInstanceId)
        precondition(saved.baseModel.id == "renamed" && saved.model.displayName == "  User name  ")
        precondition(saved.baseModel.reasoningEffortValues == ["low", "high"])
        precondition(saved.baseModel.declaresNoEffortTiers == false && saved.baseModel.effortDeclarationIsAuthoritative == true)
        precondition(saved.baseModel.interleavedReasoningField == "reasoning_content")
        precondition(saved.baseModel.contextWindow == 8192 && saved.model.contextWindow == 20000)
        precondition(saved.overrides.maxThinkingLevel == .high && saved.model.supportsReasoning == false)
        precondition(saved.userModifiedAt == Date(timeIntervalSince1970: 123))
        let reset = try ModelEditorPolicy.evaluate(.reset, entry: ModelEditorAdapter.snapshot(saved), draft: draft)
        let restored = try ModelEditorAdapter.apply(reset.patch!, to: saved)
        precondition(restored.overrides.isEmpty && restored.isHidden)
        precondition(restored.baseModel == saved.baseModel && restored.userModifiedAt == saved.userModifiedAt)
        let resave = try ModelEditorPolicy.evaluate(.save, entry: ModelEditorAdapter.snapshot(restored), draft: reset.draft)
        let resaved = try ModelEditorAdapter.apply(resave.patch!, to: restored)
        precondition(resaved.overrides.maxThinkingLevel == nil, "Save after Reset must not resurrect the ceiling")
        for bit in [ModelModality.videoOutput, ModelModality(rawValue: 1 << 20)] {
            var base = model; base.modalityOverride = [.textInput, .textOutput, bit]
            let source = ModelEntry(providerInstanceId: "x", model: base)
            let packet = ModelEditorAdapter.snapshot(source)
            let initial = try ModelEditorPolicy.evaluate(.seed, entry: packet).draft
            let result = try ModelEditorPolicy.evaluate(.save, entry: packet, draft: initial)
            let updated = try ModelEditorAdapter.apply(result.patch!, to: source)
            precondition(updated.overrides.modalityOverride == .textOnly)
        }
        print("iOS model adapter: identity, metadata, ceiling, timestamps, reset/resave and modality projection passed")
    }
}
