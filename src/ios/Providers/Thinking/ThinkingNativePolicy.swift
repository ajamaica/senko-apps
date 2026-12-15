import Foundation

/// Native-provider payloads are separate from OpenAI-compatible request writes.
enum ThinkingNativePolicy {
    static func gemini(modelId: String, level: ThinkingLevel) -> [String: Any] {
        let id = modelId.lowercased()
        if ["-tts", "-image", "-embedding", "-vision"].contains(where: {
            id.hasSuffix($0) || id.contains($0 + "-")
        }) { return [:] }

        if id.contains("gemini-3") {
            let value: String
            if level.isEnabled {
                value = level == .low ? "low" : level == .medium ? "medium" : "high"
            } else {
                let minor = id.range(of: #"gemini-\d+\.\d+"#, options: .regularExpression)
                    .flatMap { id[$0].split(separator: ".").last }.flatMap { Int($0) }
                value = id.contains("flash") && (minor.map { $0 < 7 } ?? true) ? "minimal" : "low"
            }
            return payload("thinkingLevel", value, enabled: level.isEnabled)
        }

        let pro = id.contains("2.5-pro")
        if !level.isEnabled {
            if pro { return ["thinkingBudget": 128] }
            return id.contains("2.5-flash-lite") ? [:] : ["thinkingBudget": 0]
        }
        // Lite and unknown IDs intentionally share the enabled fallback. Only the
        // specialized modalities above reject thinking parameters altogether.
        let budget: Int
        switch level {
        case .off: budget = pro ? 128 : 0 // handled above
        case .low: budget = pro ? 2048 : 1024
        case .medium: budget = pro ? 8192 : 4096
        case .high: budget = pro ? 16384 : 8192
        case .xhigh, .max, .ultra: budget = pro ? 32768 : 16384
        }
        return payload("thinkingBudget", budget, enabled: true)
    }

    static func anthropic(modelId: String, supportsReasoning: Bool?, level: ThinkingLevel,
                          maxTokens: Int) -> [String: Any] {
        guard level.isEnabled, supportsReasoning == true else {
            return AnthropicProvider.modelAcceptsExplicitThinkingDisabled(modelId) ? ["disabled": true] : [:]
        }
        if AnthropicProvider.modelUsesAdaptiveThinking(modelId) {
            return ["effort": AnthropicAgentProvider.thinkingEffort(for: level)]
        }
        let model = LLMModel(id: modelId, displayName: modelId, provider: "resolver",
                             supportsReasoning: supportsReasoning)
        let budget = AnthropicAgentProvider.thinkingBudget(for: model, maxTokens: maxTokens, level: level)
        return budget > 0 ? ["budget_tokens": budget] : [:]
    }

    private static func payload(_ key: String, _ value: Any, enabled: Bool) -> [String: Any] {
        var fields = [key: value]
        if enabled { fields["includeThoughts"] = true }
        return fields
    }
}
