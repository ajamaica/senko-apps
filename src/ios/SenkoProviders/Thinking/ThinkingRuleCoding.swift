import Foundation

extension ThinkingWireFormat {
    var persistedJSON: [String: Any] {
        switch self {
        case .omitEverything: ["kind": "omitEverything"]
        case .reasoningEffort(let off): ["kind": "reasoningEffort", "offValue": off as Any]
        case .reasoningEffortNested(let off): ["kind": "reasoningEffortNested", "offValue": off as Any]
        case .deepSeekSibling: ["kind": "deepSeekSibling"]
        case .qwenDual: ["kind": "qwenDual"]
        case .qwenRootOnly: ["kind": "qwenRootOnly"]
        case .anthropicThinking(let style): ["kind": "anthropicThinking", "style": style == .adaptive ? "adaptive" : "budgetTokens"]
        case .geminiBudget(let floor, let canDisable): ["kind": "geminiBudget", "floor": floor, "canDisable": canDisable]
        case .geminiThinkingLevel: ["kind": "geminiThinkingLevel"]
        case .booleanToggle(let path): ["kind": "booleanToggle", "path": path]
        case .extraBodyToggle(let path): ["kind": "extraBodyToggle", "path": path]
        case .customPath(let path, let values, let off):
            ["kind": "customPath", "path": path, "values": Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }), "offValue": off as Any]
        }
    }
    static func fromPersistedJSON(_ obj: [String: Any]) -> Self? {
        let off = obj["offValue"] as? String
        switch obj["kind"] as? String {
        case "omitEverything": return .omitEverything
        case "reasoningEffort": return .reasoningEffort(offValue: off)
        case "reasoningEffortNested": return .reasoningEffortNested(offValue: off)
        case "deepSeekSibling": return .deepSeekSibling
        case "qwenDual": return .qwenDual
        case "qwenRootOnly": return .qwenRootOnly
        case "anthropicThinking": return .anthropicThinking(style: obj["style"] as? String == "adaptive" ? .adaptive : .budgetTokens)
        case "geminiBudget": return .geminiBudget(floor: obj["floor"] as? Int ?? 128, canDisable: obj["canDisable"] as? Bool ?? false)
        case "geminiThinkingLevel": return .geminiThinkingLevel
        case "booleanToggle", "extraBodyToggle", "customPath":
            guard let path = obj["path"] as? String else { return nil }
            if obj["kind"] as? String == "booleanToggle" { return .booleanToggle(path: path) }
            if obj["kind"] as? String == "extraBodyToggle" { return .extraBodyToggle(path: path) }
            var levels: [ThinkingLevel: String] = [:]
            for (key, value) in obj["values"] as? [String: String] ?? [:] {
                if let level = ThinkingLevel(rawValue: key) { levels[level] = value }
            }
            return .customPath(path: path, values: levels, offValue: off)
        default: return nil
        }
    }
    var displaySummary: String {
        switch self {
        case .omitEverything: AppLocalized("No thinking parameters")
        case .reasoningEffort: "reasoning_effort"
        case .reasoningEffortNested: "reasoning.effort"
        case .deepSeekSibling: AppLocalized("DeepSeek thinking and effort")
        case .qwenDual: AppLocalized("Qwen thinking with budget")
        case .qwenRootOnly: AppLocalized("Qwen thinking toggle")
        case .anthropicThinking(let style): style == .adaptive ? AppLocalized("Anthropic adaptive thinking") : AppLocalized("Anthropic token budget")
        case .geminiBudget: AppLocalized("Gemini thinking budget")
        case .geminiThinkingLevel: AppLocalized("Gemini thinking level")
        case .booleanToggle(let path), .extraBodyToggle(let path): AppLocalized("Toggle: \(path)")
        case .customPath(let path, _, _): AppLocalized("Custom values: \(path)")
        }
    }
}

extension ThinkingRule.Scope {
    var persistedKind: String { if case .modelPattern = self { "modelPattern" } else { "allModels" } }
    var persistedPattern: String? { if case .modelPattern(let pattern) = self { pattern } else { nil } }
    static func fromPersisted(kind: String, pattern: String?) -> Self {
        guard kind == "modelPattern", let pattern, !pattern.isEmpty else { return .allModels }
        return .modelPattern(pattern)
    }
    var displayText: String {
        switch self { case .allModels: AppLocalized("All models"); case .modelPattern(let pattern): pattern }
    }
}

extension ReasoningEchoPolicy {
    var persistedTiming: String { timing.rawValue }
    static func fromPersisted(field: String?, timing: String?) -> Self? {
        guard let field, !field.isEmpty, let timing else { return nil }
        return Self(fieldName: field, timing: Timing(rawValue: timing) ?? .afterToolUseOnly)
    }
}
