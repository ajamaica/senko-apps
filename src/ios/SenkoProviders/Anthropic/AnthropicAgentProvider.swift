import Foundation
import SwiftAnthropic

final class AnthropicAgentProvider: AgentProvider {
    let provider: AnthropicProvider
    var name: String { provider.name }
    var model: LLMModel { provider.model }
    var defaultMaxTokens: Int { 64000 }
    /// `AnthropicHistory` folds a run of same-role messages into one turn itself.
    var mergesConsecutiveUserTurns: Bool { true }
    var extendedCacheTTL = false
    private let logger = AppLogger(category: "AnthropicAgent")
    init(provider: AnthropicProvider) { self.provider = provider }

    static func thinkingBudget(for model: LLMModel, maxTokens: Int, level: ThinkingLevel = .medium) -> Int {
        guard model.supportsReasoning == true else { return 0 }
        let requested: Int
        switch level {
        case .off: return 0
        case .low: requested = 8192
        case .medium: requested = 32768
        case .high: requested = min(maxTokens, 65536)
        case .xhigh, .max, .ultra: requested = maxTokens
        }
        let budget = min(requested, maxTokens)
        return budget >= maxTokens && maxTokens > 1 ? maxTokens - 1 : budget
    }
    static func thinkingEffort(for level: ThinkingLevel) -> String {
        switch level {
        case .off, .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .xhigh, .max, .ultra: return "max"
        }
    }

    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel: ThinkingLevel) async throws -> AsyncThrowingStream<AgentStreamEvent, Error> {
        let history = AnthropicHistory.encode(messages)
        let shape = ThinkingRuleResolver.anthropicThinkingShape(modelId: model.id, supportsReasoning: model.supportsReasoning,
            level: thinkingLevel, maxTokens: maxTokens)
        let echo = (model.supportsReasoning ?? true) && model.interleavedReasoningField != nil
            && !provider.isOfficialAnthropicEndpoint && messages.contains { $0.role == .assistant }
        let options = RequestBodyPatcher.Options(toolResultImages: history.images, extendedCacheTTL: extendedCacheTTL,
            thinkingBudget: shape["budget_tokens"] as? Int ?? 0, thinkingEffort: shape["effort"] as? String,
            thinkingDisabled: shape["disabled"] as? Bool ?? false,
            reasoningHistory: echo ? AnthropicHistory.reasoning(messages) : nil, injectReasoningPlaceholder: echo)
        let parameter = MessageParameter(model: .other(model.id), messages: history.messages, maxTokens: maxTokens,
            system: provider.resolveSystemPrompt(systemPrompt), stream: true, temperature: provider.effectiveTemperature(0.7),
            tools: AnthropicHistory.tools(tools), toolChoice: .init(type: .auto))
        provider.logRequestParameter(parameter)
        logger.info("Thinking model=\(model.id) level=\(thinkingLevel.rawValue)")
        do {
            let source = try await RequestBodyPatcher.$currentOptions.withValue(options) {
                var attempt = 0
                while true {
                    try Task.checkCancellation()
                    do { return try await provider.service.streamMessage(parameter) }
                    catch {
                        let ns = error as NSError
                        guard attempt < 2, ns.domain == NSURLErrorDomain,
                              [NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet].contains(ns.code) else { throw error }
                        attempt += 1
                        logger.info("Retrying stream establishment attempt=\(attempt + 1)")
                        try Task.checkCancellation()
                        try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
                    }
                }
            }
            return AnthropicAgentStream.events(source, thinking: thinkingLevel.isEnabled, provider: provider)
        } catch { throw provider.mapError(error) }
    }

    func sendWarmupRequest(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition]) async throws -> LLMUsage {
        var history = AnthropicHistory.encode(messages)
        history.messages.append(.init(role: .user, content: .list([.text("keepalive")])))
        let options = RequestBodyPatcher.Options(toolResultImages: history.images, extendedCacheTTL: extendedCacheTTL)
        let parameter = MessageParameter(model: .other(model.id), messages: history.messages, maxTokens: 1,
            system: provider.resolveSystemPrompt(systemPrompt), temperature: provider.effectiveTemperature(0), tools: AnthropicHistory.tools(tools))
        provider.logRequestParameter(parameter)
        do {
            let response = try await RequestBodyPatcher.$currentOptions.withValue(options) { try await provider.service.createMessage(parameter) }
            provider.logResponse(response)
            return AnthropicProvider.usage(response.usage)
        } catch { throw provider.mapError(error) }
    }
}
