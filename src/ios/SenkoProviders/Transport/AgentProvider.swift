import Foundation

protocol AgentProvider {
    var name: String { get }
    var model: LLMModel { get }
    var defaultMaxTokens: Int { get }
    var sendsDataToThirdParty: Bool { get }
    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel: ThinkingLevel) async throws -> AsyncThrowingStream<AgentStreamEvent, Error>
    /// Whether the provider's own encoder already folds consecutive user messages into one turn.
    var mergesConsecutiveUserTurns: Bool { get }
}

extension AgentProvider {
    var sendsDataToThirdParty: Bool { true }
    var mergesConsecutiveUserTurns: Bool { false }
    func streamAgentMessage(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                            maxTokens: Int, thinkingLevel: ThinkingLevel) async throws -> AsyncThrowingStream<AgentStreamEvent, Error> {
        if sendsDataToThirdParty { try await AIDataSharingConsent.require() }
        // Stored history may hold user messages back to back (prompts queued together, a Send after a Stop);
        // many chat templates and servers require the roles to alternate, so they are sent as one turn.
        let history = mergesConsecutiveUserTurns ? messages : AgentHistoryTurns.mergingConsecutiveUserTurns(messages)
        return try await streamAgentMessageClamped(messages: history, systemPrompt: systemPrompt, tools: tools,
            maxTokens: maxTokens, thinkingLevel: min(thinkingLevel, model.catalogMaxThinkingLevel))
    }
}


/// The request's view of the history.
enum AgentHistoryTurns {
    /// Adjacent user messages without tool results become one user message: their parts in order, a text that
    /// ends one and a text that starts the next joined with a blank line. Messages that carry tool results, and
    /// every assistant message, are left as they are, so a tool result is never folded into a prompt.
    static func mergingConsecutiveUserTurns(_ messages: [AgentMessage]) -> [AgentMessage] {
        var out: [AgentMessage] = []
        out.reserveCapacity(messages.count)
        for message in messages {
            guard message.role == .user, !carriesToolResult(message),
                  let previous = out.last, previous.role == .user, !carriesToolResult(previous) else {
                out.append(message)
                continue
            }
            var merged = previous
            merged.parts = joined(previous.parts, message.parts)
            out[out.count - 1] = merged
        }
        return out
    }

    private static func carriesToolResult(_ message: AgentMessage) -> Bool {
        message.parts.contains { if case .toolResult = $0 { return true } else { return false } }
    }

    private static func joined(_ first: [AgentContentPart], _ second: [AgentContentPart]) -> [AgentContentPart] {
        guard case .text(let end)? = first.last, case .text(let start)? = second.first else { return first + second }
        return Array(first.dropLast()) + [.text(end + "\n\n" + start)] + Array(second.dropFirst())
    }
}
