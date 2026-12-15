import Foundation

/// Converts storage types to the editor's narrow contract and applies its patch.
enum ModelEditorAdapter {
    private static let inputFlags: [(String, ModelModality)] = [
        ("text", .textInput), ("image", .imageInput), ("pdf", .pdfInput), ("audio", .audioInput), ("video", .videoInput)
    ]
    private static let outputFlags: [(String, ModelModality)] = [
        ("text", .textOutput), ("image", .imageOutput), ("audio", .audioOutput), ("video", .videoOutput)
    ]
    private static func names(_ flags: ModelModality, output: Bool) -> [String] {
        var names = (output ? outputFlags : inputFlags).filter { flags.contains($0.1) }.map(\.0)
        // Preserve inequality with any future/unknown bits when comparing a
        // freshly edited modality set to the catalog's original bit mask.
        let known = (inputFlags + outputFlags).reduce(ModelModality()) { $0.union($1.1) }
        let unknown = flags.subtracting(known).rawValue
        if !output && unknown != 0 { names.append("unknown:\(unknown)") }
        return names
    }

    static func snapshot(_ entry: ModelEntry) -> ModelEditorPolicy.Entry {
        let base = entry.baseModel
        let modality = base.modalityOverride ?? base.capabilities.supportedModalities
        let edited = entry.overrides
        return .init(base: .init(id: base.id, displayName: base.displayName,
                               contextWindow: base.contextWindow, maxOutputTokens: base.maxOutputTokens,
                               supportsReasoning: base.supportsReasoning, inputs: names(modality, output: false), outputs: names(modality, output: true)),
                     overrides: .init(displayName: edited.displayName, contextWindow: edited.contextWindow,
                                      maxOutputTokens: edited.maxOutputTokens, supportsReasoning: edited.supportsReasoning,
                                      inputs: edited.modalityOverride.map { names($0, output: false) },
                                      outputs: edited.modalityOverride.map { names($0, output: true) }),
                     custom: entry.isCustom, hidden: entry.isHidden)
    }

    static func apply(_ patch: ModelEditorPolicy.Patch, to entry: ModelEntry, now: Date = Date()) throws -> ModelEntry {
        var overrides = entry.overrides
        if patch.reset {
            overrides = ModelOverrides()
        } else {
            let edit = patch.overrides
            overrides.displayName = edit.displayName
            overrides.contextWindow = edit.contextWindow
            overrides.maxOutputTokens = edit.maxOutputTokens
            overrides.supportsReasoning = edit.supportsReasoning
            if edit.inputs != nil || edit.outputs != nil {
                let inputs = Set(edit.inputs ?? [])
                let outputs = Set(edit.outputs ?? [])
                overrides.modalityOverride = inputFlags.filter { inputs.contains($0.0) }
                    .map(\.1).reduce(ModelModality()) { $0.union($1) }
                    .union(outputFlags.filter { outputs.contains($0.0) }.map(\.1).reduce(ModelModality()) { $0.union($1) })
            } else { overrides.modalityOverride = nil }
        }
        // Codable preserves every catalog field, including reasoning metadata
        // the editor doesn't own. Only a custom model's ID can change.
        var base = entry.baseModel
        if patch.modelId != base.id {
            guard var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any]
            else { throw ModelEditorPolicy.Failure.policy }
            object["id"] = patch.modelId
            base = try JSONDecoder().decode(LLMModel.self, from: JSONSerialization.data(withJSONObject: object))
        }
        return ModelEntry(uuid: entry.uuid, providerInstanceId: entry.providerInstanceId, model: base,
                          overrides: overrides, isCustom: entry.isCustom, isHidden: patch.hidden,
                          userModifiedAt: patch.reset ? entry.userModifiedAt : (overrides.isEmpty && !patch.hidden ? nil : now))
    }
}
