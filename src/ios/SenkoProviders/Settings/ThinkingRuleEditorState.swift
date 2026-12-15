import SwiftUI

private struct ThinkingRuleParameters {
    var path = ""
    var high = ""
    var off: String?

    init(_ format: ThinkingWireFormat?) {
        switch format {
        case .reasoningEffort(let value), .reasoningEffortNested(let value): off = value
        case .booleanToggle(let value), .extraBodyToggle(let value): path = value
        case .customPath(let value, let values, let offValue):
            path = value
            high = values[.high] ?? ""
            off = offValue
        default: break
        }
    }
}

/// A complete opening record plus the user's changes; hidden fields never come from form defaults.
struct ThinkingRuleDraft {
    let opening: ThinkingRule
    let existingID: String?
    private let seed: ThinkingRule
    private var baseFormat: ThinkingWireFormat?
    private(set) var formatReplaced = false
    var label: String
    var allModels: Bool
    var pattern: String
    var path: String
    var highValue: String
    var offValue: String
    var sendOffValue: Bool

    init(existing: ThinkingRule?, createsNew: Bool = false) {
        let original = existing ?? ThinkingRule(kind: .custom, scope: .allModels, wireFormat: .reasoningEffort(offValue: "none"), label: "")
        opening = original
        existingID = createsNew ? nil : existing?.id
        var complete = original
        if createsNew || existing == nil {
            complete.id = UUID().uuidString
            complete.kind = .custom
            if let existing, !existing.isEditable { complete.label = AppLocalized("Copy of \(existing.label)") }
        }
        seed = complete
        baseFormat = complete.wireFormat
        label = complete.label
        if case .modelPattern(let value) = complete.scope { allModels = false; pattern = value }
        else { allModels = true; pattern = "" }
        let parameters = ThinkingRuleParameters(complete.wireFormat)
        path = parameters.path
        highValue = parameters.high
        offValue = parameters.off ?? "none"
        sendOffValue = parameters.off != nil
    }

    var choice: ThinkingFormatChoice? { ThinkingFormatChoice.from(baseFormat) }
    var format: ThinkingWireFormat? { patchedFormat(baseFormat) }
    private var scope: ThinkingRule.Scope { allModels ? .allModels : .modelPattern(pattern) }
    private var pathChanged: Bool { path != ThinkingRuleParameters(baseFormat).path }
    private var highChanged: Bool { highValue != ThinkingRuleParameters(baseFormat).high }
    private var offChanged: Bool {
        let parameters = ThinkingRuleParameters(baseFormat)
        return sendOffValue != (parameters.off != nil) || offValue != (parameters.off ?? "none")
    }

    mutating func replaceFormat(_ choice: ThinkingFormatChoice) {
        baseFormat = choice.initialFormat
        formatReplaced = true
        let parameters = ThinkingRuleParameters(baseFormat)
        path = parameters.path
        highValue = parameters.high
        offValue = parameters.off ?? "none"
        sendOffValue = parameters.off != nil
    }

    private func patchedFormat(_ latest: ThinkingWireFormat?) -> ThinkingWireFormat? {
        let off = sendOffValue ? offValue : nil
        switch latest {
        case .reasoningEffort(let value): return .reasoningEffort(offValue: offChanged ? off : value)
        case .reasoningEffortNested(let value): return .reasoningEffortNested(offValue: offChanged ? off : value)
        case .booleanToggle(let value): return .booleanToggle(path: pathChanged ? path : value)
        case .extraBodyToggle(let value): return .extraBodyToggle(path: pathChanged ? path : value)
        case .customPath(let value, var values, let offValue):
            if highChanged { values[.high] = highValue }
            return .customPath(path: pathChanged ? path : value, values: values, offValue: offChanged ? off : offValue)
        default: return latest
        }
    }

    var saveValue: ThinkingRule {
        var result = seed
        result.label = label
        result.scope = scope
        result.wireFormat = format
        return result
    }

    var isValid: Bool { Self.isValid(saveValue) }
    static func isValid(_ rule: ThinkingRule) -> Bool {
        func nonblank(_ value: String) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard nonblank(rule.label) else { return false }
        if case .modelPattern(let pattern) = rule.scope, !nonblank(pattern) { return false }
        if case .customPath(let path, _, _) = rule.wireFormat, !nonblank(path) { return false }
        return true
    }

    func patching(_ latest: ThinkingRule) -> ThinkingRule? {
        guard latest.id == existingID, latest.isEditable else { return nil }
        var result = latest
        if label != opening.label { result.label = label }
        if scope != opening.scope { result.scope = scope }
        if formatReplaced { result.wireFormat = format }
        else if pathChanged || offChanged || highChanged {
            guard ThinkingFormatChoice.from(latest.wireFormat) == ThinkingFormatChoice.from(opening.wireFormat) else { return nil }
            result.wireFormat = patchedFormat(latest.wireFormat)
        }
        return result
    }
}

@MainActor
func commitThinkingRule(_ draft: ThinkingRuleDraft, read: () async -> [ThinkingRule],
                        write: (ThinkingRule, Int) async -> Bool) async -> Bool {
    guard draft.isValid else { return false }
    let rules = await read()
    let value: ThinkingRule
    let position: Int
    if let id = draft.existingID {
        guard let index = rules.firstIndex(where: { $0.id == id }), let merged = draft.patching(rules[index]) else { return false }
        value = merged
        position = index
    } else {
        value = draft.saveValue
        position = rules.count
    }
    guard ThinkingRuleDraft.isValid(value) else { return false }
    return await write(value, position)
}

/// One owner for the editor's pending and error state. The host test uses the installed Save action.
@MainActor
final class ThinkingRuleEditorSubmission: ObservableObject {
    enum Phase { case ready, saving, failed, closed }
    @Published var phase = Phase.ready
    var isSaving: Bool { phase == .saving }
    var canDismiss: Bool { phase != .saving && phase != .closed }
    var showError: Bool {
        get { phase == .failed }
        set { if newValue { phase = .failed } else if phase == .failed { phase = .ready } }
    }
    var saveAction: (() -> Void)?
}
