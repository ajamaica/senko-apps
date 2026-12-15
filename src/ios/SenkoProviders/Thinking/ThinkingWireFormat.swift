import Foundation

enum AnthropicThinkingStyle: Equatable, Sendable { case adaptive, budgetTokens }

enum ThinkingWireFormat: Equatable, Sendable {
    case omitEverything
    case reasoningEffort(offValue: String?)
    case reasoningEffortNested(offValue: String?)
    case deepSeekSibling
    case qwenDual
    case qwenRootOnly
    case anthropicThinking(style: AnthropicThinkingStyle)
    case geminiBudget(floor: Int, canDisable: Bool)
    case geminiThinkingLevel
    case booleanToggle(path: String)
    case extraBodyToggle(path: String)
    case customPath(path: String, values: [ThinkingLevel: String], offValue: String?)
}

struct ReasoningEchoPolicy: Equatable, Sendable {
    enum Timing: String, Sendable { case everyTurn, afterToolUseOnly, never }
    var fieldName: String
    var timing: Timing
}
