import Foundation

enum ThinkingFormatChoice: String, CaseIterable, Identifiable {
    case omitEverything, reasoningEffort, reasoningEffortNested, booleanToggle, extraBodyToggle
    case deepSeekSibling, qwenDual, qwenRootOnly, customPath
    var id: String { rawValue }
    var title: String {
        switch self {
        case .omitEverything: AppLocalized("Omit thinking fields")
        case .reasoningEffort: "reasoning_effort"
        case .reasoningEffortNested: "reasoning.effort"
        case .booleanToggle: AppLocalized("Boolean field")
        case .extraBodyToggle: AppLocalized("Extra-body field")
        case .deepSeekSibling: "DeepSeek"
        case .qwenDual: "Qwen · DashScope"
        case .qwenRootOnly: "Qwen"
        case .customPath: AppLocalized("Custom field")
        }
    }
    var explanation: String {
        switch self {
        case .omitEverything: AppLocalized("Leave thinking parameters out of the request.")
        case .reasoningEffort: AppLocalized("Send the selected effort in reasoning_effort.")
        case .reasoningEffortNested: AppLocalized("Send the selected effort inside the reasoning object.")
        case .booleanToggle: AppLocalized("Set a field to true or false for thinking on or off.")
        case .extraBodyToggle: AppLocalized("Set a boolean field inside extra_body.")
        case .deepSeekSibling: AppLocalized("Send DeepSeek's thinking object and effort fields.")
        case .qwenDual: AppLocalized("Send Qwen thinking controls at the root and inside extra_body.")
        case .qwenRootOnly: AppLocalized("Send Qwen thinking controls at the root.")
        case .customPath: AppLocalized("Send your own field and value for the high thinking level.")
        }
    }
    static func from(_ format: ThinkingWireFormat?) -> Self? {
        switch format {
        case .none, .anthropicThinking, .geminiBudget, .geminiThinkingLevel: nil
        case .omitEverything: .omitEverything
        case .reasoningEffort: .reasoningEffort
        case .reasoningEffortNested: .reasoningEffortNested
        case .booleanToggle: .booleanToggle
        case .extraBodyToggle: .extraBodyToggle
        case .deepSeekSibling: .deepSeekSibling
        case .qwenDual: .qwenDual
        case .qwenRootOnly: .qwenRootOnly
        case .customPath: .customPath
        }
    }
    var initialFormat: ThinkingWireFormat {
        switch self {
        case .omitEverything: .omitEverything
        case .reasoningEffort: .reasoningEffort(offValue: "none")
        case .reasoningEffortNested: .reasoningEffortNested(offValue: "none")
        case .booleanToggle: .booleanToggle(path: "thinking")
        case .extraBodyToggle: .extraBodyToggle(path: "extra_body.thinking.enabled")
        case .deepSeekSibling: .deepSeekSibling
        case .qwenDual: .qwenDual
        case .qwenRootOnly: .qwenRootOnly
        case .customPath: .customPath(path: "", values: [:], offValue: "none")
        }
    }
}
