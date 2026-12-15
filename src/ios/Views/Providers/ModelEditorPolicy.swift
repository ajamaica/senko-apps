import Foundation

/// Value-based editing rules for the SwiftUI form, independent of persistence.
enum ModelEditorPolicy {
    struct Model: Codable {
        var id: String
        var displayName: String
        var contextWindow: Int?
        var maxOutputTokens: Int?
        var supportsReasoning: Bool?
        var inputs: [String]
        var outputs: [String]
    }
    struct Overrides: Codable {
        var displayName: String?
        var contextWindow: Int?
        var maxOutputTokens: Int?
        var supportsReasoning: Bool?
        var inputs: [String]?
        var outputs: [String]?
    }
    struct Entry: Codable {
        var base: Model
        var overrides: Overrides
        var custom: Bool
        var hidden: Bool
    }
    struct Draft: Codable, Equatable {
        var modelId = ""
        var displayName = ""
        var contextWindowText = ""
        var maxTokensText = ""
        var thinking = false
        var hidden = false
        var modalities = [Bool](repeating: false, count: 6)
    }
    struct Patch: Codable {
        var modelId: String
        var hidden: Bool
        var reset: Bool
        var overrides: Overrides
    }
    struct Reply: Codable {
        var draft: Draft
        var exceedsLimit: Bool
        var patch: Patch?
    }
    enum Operation: String, Encodable { case seed, review, save, reset }
    enum Failure: Error { case policy }

    static func evaluate(_ operation: Operation, entry: Entry, draft: Draft? = nil) throws -> Reply {
        if operation == .seed {
            let state = initial(entry)
            return Reply(draft: state, exceedsLimit: exceedsLimit(state, entry: entry), patch: nil)
        }
        guard let draft, draft.modalities.count == 6 else { throw Failure.policy }
        if operation == .reset {
            var cleared = entry
            cleared.overrides = Overrides()
            var state = initial(cleared)
            state.modelId = draft.modelId
            state.hidden = draft.hidden
            return Reply(draft: state, exceedsLimit: false,
                         patch: Patch(modelId: entry.base.id, hidden: entry.hidden, reset: true, overrides: Overrides()))
        }
        return Reply(draft: draft, exceedsLimit: exceedsLimit(draft, entry: entry),
                     patch: operation == .save ? changes(draft, entry: entry) : nil)
    }

    private static let inputNames = ["image", "pdf", "audio", "video"]
    private static let outputNames = ["image", "audio"]

    private static func initial(_ entry: Entry) -> Draft {
        let base = entry.base
        let edits = entry.overrides
        func enabled(_ names: [String], in values: [String]) -> [Bool] {
            let values = Set(values.map { $0.lowercased().replacingOccurrences(of: "_input", with: "").replacingOccurrences(of: "_output", with: "") })
            return names.map { values.contains($0) }
        }
        return Draft(modelId: base.id, displayName: edits.displayName ?? base.displayName,
                     contextWindowText: (edits.contextWindow ?? base.contextWindow).map(String.init) ?? "",
                     maxTokensText: edits.maxOutputTokens.map(String.init) ?? "",
                     thinking: edits.supportsReasoning ?? base.supportsReasoning ?? false, hidden: entry.hidden,
                     modalities: enabled(inputNames, in: edits.inputs ?? base.inputs) + enabled(outputNames, in: edits.outputs ?? base.outputs))
    }

    private static func number(_ text: String) -> Int? { Int(text.trimmingCharacters(in: .whitespaces)) }

    private static func exceedsLimit(_ draft: Draft, entry: Entry) -> Bool {
        guard !entry.custom, let limit = entry.base.maxOutputTokens, let typed = number(draft.maxTokensText) else { return false }
        return typed > limit
    }

    private static func changes(_ draft: Draft, entry: Entry) -> Patch {
        let inputs = ["text"] + zip(inputNames, draft.modalities.prefix(4)).compactMap { $0.1 ? $0.0 : nil }
        let outputs = ["text"] + zip(outputNames, draft.modalities.suffix(2)).compactMap { $0.1 ? $0.0 : nil }
        let changedModality = Set(inputs) != Set(entry.base.inputs) || Set(outputs) != Set(entry.base.outputs)
        let name = draft.displayName.trimmingCharacters(in: .whitespaces).isEmpty ? entry.base.displayName : draft.displayName
        let id = draft.modelId.trimmingCharacters(in: .whitespaces)
        let context = number(draft.contextWindowText)
        let edits = Overrides(displayName: name == entry.base.displayName ? nil : name,
                              contextWindow: context == entry.base.contextWindow ? nil : context,
                              maxOutputTokens: number(draft.maxTokensText),
                              supportsReasoning: draft.thinking == (entry.base.supportsReasoning ?? false) ? nil : draft.thinking,
                              inputs: changedModality ? inputs : nil, outputs: changedModality ? outputs : nil)
        return Patch(modelId: entry.custom && !id.isEmpty ? id : entry.base.id, hidden: draft.hidden, reset: false, overrides: edits)
    }
}
