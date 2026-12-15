import Foundation

struct ToolCallMetadata: Sendable { let thoughtSignature: String? }
protocol ToolCallMetadataRecording: AnyObject {
    func recordToolCallMetadata(id: String, metadata: ToolCallMetadata?)
}

enum AgentBlockStart: Sendable { case text, toolUse(id: String, name: String) }
enum AgentStopReason: Hashable, Sendable { case endTurn, toolUse, maxTokens, refusal }
enum AgentStreamEvent: @unchecked Sendable {
    case contentBlockStart(AgentBlockStart)
    case textDelta(String)
    /// `id` is the provider's tool-call id, so interleaved parallel calls
    /// keep their partial arguments apart. `nil` means "the call that
    /// started most recently".
    case toolInputDelta(name: String, accumulated: String, id: String? = nil)
    case toolCallComplete(id: String, name: String, args: [String: Any], metadata: ToolCallMetadata?)
    case usage(LLMUsage)
    case thinkingDelta(String)
    case reasoningContent(String)
    case reasoningEcho(ReasoningEcho)
    case done(stopReason: AgentStopReason)
}

