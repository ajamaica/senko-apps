import Foundation

/// Whether the thinking toggle is offered for a model.
enum ReasoningRule {
    /// Unless the model is marked as not reasoning (unknown counts as
    /// reasoning). That mark is overruled for OpenAI-compatible backends,
    /// which accept thinking parameters whatever the catalog says: OpenAI
    /// and Responses instances pointed at a custom base URL (local and
    /// self-hosted servers, never official OpenAI), and OpenRouter, xAI and
    /// Kimi Code always.
    static func allows(_ entry: ModelEntry, instance: ProviderInstance?) -> Bool {
        guard entry.model.supportsReasoning == false else { return true }
        guard let instance else { return false }
        switch instance.providerType {
        case .openAI, .openAIResponses: return instance.customBaseURL?.isEmpty == false
        case .openRouter, .xAI, .kimiCode: return true
        case .apple, .anthropic, .gemini, .antigravity, .unsupported: return false
        }
    }
}

/// How the session sheet states the thinking setting: an Anthropic token
/// budget, a Gemini level name, or the OpenAI-style effort sent.
enum ThinkingLabel {
    static func text(for model: LLMModel, provider: ProviderType, level: ThinkingLevel) -> String {
        let budget = { "budget: \(AnthropicAgentProvider.thinkingBudget(for: model, maxTokens: 64000, level: level))" }
        switch provider {
        case .anthropic: return budget()
        case .gemini: return level.displayName
        case .openAI, .openAIResponses, .openRouter, .xAI, .kimiCode:
            return OpenAIAgentProvider.reasoningEffort(for: model, level: level) ?? "—"
        case .antigravity: return model.id.lowercased().contains("claude") ? budget() : level.displayName
        case .apple, .unsupported: return "—"
        }
    }
}

/// Figures for the session sheet that come from the messages on screen.
enum TranscriptTally {
    /// The context size of the latest reply that reported one.
    static func context(_ messages: [ChatMessage]) -> Int {
        for message in messages.reversed() where message.role == .assistant {
            if let tokens = message.usage?.latestContextTokens, tokens > 0 { return tokens }
        }
        return 0
    }

    /// Tool calls (blocks that are neither text nor notes), or the number of
    /// replies when that is larger.
    static func loops(_ messages: [ChatMessage]) -> Int {
        let replies = messages.filter { $0.role == .assistant }
        let calls = replies.reduce(0) { count, reply in
            count + reply.blocks.filter { block in
                switch block.kind {
                case .text, .info: return false
                default: return true
                }
            }.count
        }
        return max(calls, replies.count)
    }
}
