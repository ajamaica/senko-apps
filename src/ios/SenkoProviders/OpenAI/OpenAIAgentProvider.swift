import CryptoKit
import Foundation

/// Builds agent requests from the persisted conversation contract. Wire history,
/// SSE decoding and HTTP ownership remain with their dedicated collaborators.
final class OpenAIAgentProvider: AgentProvider {
    static let encryptedReasoningMarker = "\u{FEFF}"
    static let responsesAPIProviderKind = "openai-responses"
    let provider: OpenAIProvider
    var name: String { provider.name }
    var model: LLMModel { provider.model }
    var defaultMaxTokens: Int { provider.usesChatCompletionsAPI ? 16_384 : 32_768 }
    private let logger = AppLogger(category: "OpenAIAgent")

    init(provider: OpenAIProvider) { self.provider = provider }

    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel: ThinkingLevel) async throws -> AsyncThrowingStream<AgentStreamEvent, Error> {
        let chat = provider.usesChatCompletionsAPI
        let body = chat
            ? chatRequest(messages: messages, systemPrompt: systemPrompt, tools: tools, maxTokens: maxTokens, level: thinkingLevel)
            : responsesRequest(messages: messages, systemPrompt: systemPrompt, tools: tools, maxTokens: maxTokens, level: thinkingLevel)
        let (lines, _) = try await provider.streamRaw(body: body, isResponsesAPI: !chat)
        if chat {
            return OpenAIChatStream.events(from: lines, thinkingEnabled: thinkingLevel.isEnabled,
                interleavedField: model.interleavedReasoningField,
                report: { [self] in reportChat($0) }, mapError: { [provider] in provider.mapError($0) })
        }
        return OpenAIResponsesStream.events(from: lines, thinkingEnabled: thinkingLevel.isEnabled,
            modelID: model.id, providerKind: Self.responsesAPIProviderKind,
            report: { [self] in reportResponses($0) }, mapError: { [provider] in provider.mapError($0) })
    }

    private func chatRequest(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                             maxTokens: Int, level: ThinkingLevel) -> [String: Any] {
        var history = flattenChatCompletionsMessages(messages, thinkingLevel: level)
        var definitions = AgentToolJSONEncoder.encode(tools, format: .chatCompletions)
        let cacheBreakpoints = provider.isDashScope && model.id.lowercased().contains("qwen")
        if cacheBreakpoints { Self.injectDashScopeCacheControl(messages: &history, tools: &definitions) }
        if let systemPrompt, !systemPrompt.isEmpty {
            let content: Any = cacheBreakpoints
                ? [["type": "text", "text": systemPrompt, "cache_control": ["type": "ephemeral"]]] as [[String: Any]]
                : systemPrompt
            history.insert(["role": "system", "content": content], at: 0)
        }
        var body: [String: Any] = ["model": model.id, "messages": history, "stream": true]
        if provider.useOpenRouterCompat {
            body["max_tokens"] = maxTokens
        } else {
            body["max_completion_tokens"] = maxTokens
            body["stream_options"] = ["include_usage": true]
        }
        if Self.shouldSendPromptCacheKey(for: provider) { body["prompt_cache_key"] = cacheKey(messages) }
        if provider.needsOpenRouterAnthropicCacheControl { body["cache_control"] = ["type": "ephemeral"] }
        if !definitions.isEmpty { body["tools"] = definitions }
        if model.supportsReasoning ?? true {
            Self.injectThinkingParams(into: &body, model: model, level: level,
                isOpenRouter: provider.useOpenRouterCompat, maxTokens: maxTokens,
                offEffort: Self.explicitOffEffort(for: provider, model: model, level: level),
                unifiedReasoningEffort: provider.usesUnifiedReasoningEffort, isMistral: provider.isMistral,
                isXAI: provider.isXAI, isDashScope: provider.isDashScope, providerInstanceId: provider.providerInstanceId)
        }
        return body
    }

    private func responsesRequest(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                  maxTokens: Int, level: ThinkingLevel) -> [String: Any] {
        let codex = provider.isOAuth && provider.customBaseURL == nil && !provider.forceResponsesAPI
        let history = OpenAIResponsesHistoryEncoder(modelID: model.id, providerKind: Self.responsesAPIProviderKind,
            supportsImages: model.capabilities.supportedModalities.contains(.imageInput))
            .encode(messages, reportInvalidItemID: { [logger] _ in logger.warning("Replacing an invalid Responses item id") })
        var body: [String: Any] = ["model": model.id, "stream": true, "store": false,
                                  "parallel_tool_calls": true, "input": history]
        if Self.shouldSendPromptCacheKey(for: provider) { body["prompt_cache_key"] = cacheKey(messages) }
        if !provider.isMistral {
            if let effort = Self.reasoningEffort(for: model, level: level) {
                body["reasoning"] = ["effort": effort, "summary": "auto"]
                body["include"] = ["reasoning.encrypted_content"]
            } else if codex {
                body["reasoning"] = ["effort": "low", "summary": "auto"]
                body["include"] = ["reasoning.encrypted_content"]
            } else if model.supportsReasoning == true,
                      let effort = Self.explicitOffEffort(for: provider, model: model, level: level) {
                body["reasoning"] = ["effort": effort]
            }
        }
        if maxTokens > 0 && !codex { body["max_output_tokens"] = maxTokens }
        if let systemPrompt, !systemPrompt.isEmpty { body["instructions"] = systemPrompt }
        if !tools.isEmpty {
            body["tools"] = AgentToolJSONEncoder.encode(tools, format: .responses)
            body["tool_choice"] = "auto"
        }
        if UserDefaults.standard.bool(forKey: OpenAIProvider.fastModeDefaultsKey), model.id.lowercased().contains("gpt") {
            body["service_tier"] = "priority"
        }
        return body
    }

    func flattenChatCompletionsMessages(_ messages: [AgentMessage], thinkingLevel: ThinkingLevel = .off) -> [[String: Any]] {
        let echo = (thinkingLevel.isEnabled || model.supportsReasoning == true) && (model.supportsReasoning ?? true)
        let encoder = OpenAIChatHistoryEncoder(
            supportsImages: model.capabilities.supportedModalities.contains(.imageInput),
            includeReasoning: echo,
            injectReasoningPlaceholder: echo && (model.supportsReasoning == true || model.interleavedReasoningField != nil),
            forbidReasoningField: provider.isMistral, encryptedReasoningMarker: Self.encryptedReasoningMarker,
            maximumIDLength: OpenAIToolHistory.maximumIDLength)
        let history = encoder.encode(messages, imagePlaceholder: { VisionGroupResolver.attachmentPlaceholder(linuxPath: $0) })
        return OpenAIToolHistory.repair(history) { [logger] diagnostic in
            switch diagnostic {
            case .renamed(let count): logger.warning("Renamed \(count) duplicate tool call ids")
            case .duplicateReply: logger.warning("Dropped a duplicate tool reply")
            case .missingReply: logger.warning("Inserted a missing tool reply")
            case .orphanReplies(let ids): logger.warning("Dropped \(ids.count) orphan tool replies")
            }
        }
    }

    static func shouldSendPromptCacheKey(for provider: OpenAIProvider) -> Bool {
        provider.forceResponsesAPI || (provider.customBaseURL == nil && !provider.isAzure)
    }

    private func cacheKey(_ messages: [AgentMessage]) -> String {
        var seed: String?
        for message in messages where message.role == .user {
            for part in message.parts {
                if case .text(let text) = part, !text.isEmpty { seed = text; break }
            }
            if seed != nil { break }
        }
        if seed == nil, let first = messages.first {
            // Only the shape of the first message: never its text, tool input or output, or image bytes.
            // Lengths are UTF-8 byte counts: grapheme counts can differ between OS versions.
            func field(_ value: String) -> String { "\(value.utf8.count):\(value)" }
            var shape = ["shape-v2", first.role.rawValue]
            for part in first.parts {
                switch part {
                case .text(let text): shape.append("t\(text.utf8.count)")
                case .toolUse(let id, let name, _): shape.append("u" + field(name) + field(id))
                case .toolResult(let id, let name, _, _, _, _, _, _): shape.append("r" + field(name) + field(id))
                case .imageData(_, let mimeType, _): shape.append("i" + field(mimeType))
                }
            }
            seed = shape.joined(separator: "|")
        }
        let digest = SHA256.hash(data: Data((seed ?? "senko-empty-conversation").utf8))
        return "senko-" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func explicitOffEffort(for provider: OpenAIProvider, model: LLMModel, level: ThinkingLevel) -> String? {
        guard !level.isEnabled else { return nil }
        if provider.customBaseURL == nil && !provider.isAzure { return "none" }
        let base = (provider.customBaseURL ?? "").lowercased()
        let id = model.id.lowercased()
        return base.contains("volces") || base.contains("ark.") || id.contains("seed-") || id.contains("doubao") ? "minimal" : nil
    }

    static func reasoningEffort(for model: LLMModel, level: ThinkingLevel = .medium) -> String? {
        model.supportsReasoning == true && level.isEnabled ? wireEffort(for: level) : nil
    }

    static func wireEffort(for level: ThinkingLevel) -> String {
        switch level {
        case .off, .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .xhigh: return "xhigh"
        case .max, .ultra: return "max"
        }
    }

    static func clampEffort(_ effort: String, to values: [String]?) -> String {
        guard let values, !values.isEmpty, !values.contains(effort) else { return effort }
        let ladder = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
        guard let requested = ladder.firstIndex(of: effort) else { return effort }
        let tiers = values.compactMap { ladder.firstIndex(of: $0) }.sorted()
        guard let index = tiers.last(where: { $0 <= requested }) ?? tiers.first else { return effort }
        return ladder[index]
    }

    static func injectThinkingParams(into body: inout [String: Any], model: LLMModel, level: ThinkingLevel,
                                     isOpenRouter: Bool = false, maxTokens: Int = 0, offEffort: String? = nil,
                                     unifiedReasoningEffort: Bool = false, isMistral: Bool = false,
                                     isXAI: Bool = false, isDashScope: Bool = false, providerInstanceId: String? = nil) {
        let context = ThinkingResolveContext(modelId: model.id, supportsReasoning: model.supportsReasoning,
            declaredEffortValues: model.reasoningEffortValues, declaresNoEffortTiers: model.declaresNoEffortTiers ?? false,
            effortDeclarationIsAuthoritative: model.effortDeclarationIsAuthoritative ?? false, isXAI: isXAI,
            level: level, maxTokens: maxTokens, isOpenRouter: isOpenRouter, usesUnifiedReasoningEffort: unifiedReasoningEffort,
            isMistral: isMistral, isDashScope: isDashScope, offEffort: offEffort,
            userRules: providerInstanceId.map { ThinkingRuleCache.shared.rules(for: $0) } ?? [])
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: context)
        AppLogger(category: "Thinking").info("model=\(model.id) level=\(level.rawValue) \(trace.logLine)")
    }

    static func injectDashScopeCacheControl(messages: inout [[String: Any]], tools: inout [[String: Any]]) {
        if let last = tools.indices.last, var function = tools[last]["function"] as? [String: Any] {
            function["cache_control"] = ["type": "ephemeral"]
            tools[last]["function"] = function
        }
        var remaining = 2
        for index in messages.indices.reversed() where messages[index]["role"] as? String == "user" {
            guard remaining > 0 else { break }
            remaining -= 1
            if let text = messages[index]["content"] as? String {
                messages[index]["content"] = [["type": "text", "text": text, "cache_control": ["type": "ephemeral"]]]
            } else if var parts = messages[index]["content"] as? [[String: Any]], let last = parts.indices.last {
                parts[last]["cache_control"] = ["type": "ephemeral"]
                messages[index]["content"] = parts
            }
        }
    }

    private func reportChat(_ diagnostic: OpenAIChatStreamDecoder.Diagnostic) {
        switch diagnostic {
        case .providerError: logger.warning("Chat stream returned a provider error")
        case .finish(let reason, let hasTools, let textStarted, let reasoningCount):
            logger.info("Chat finish=\(reason) tools=\(hasTools) text=\(textStarted) reasoning=\(reasoningCount)")
        case .emptyArguments: logger.warning("Chat tool call has empty arguments")
        case .refusal: logger.warning("Chat stream returned a refusal")
        case .emptyStream(let lines, let dataLines, _): logger.warning("Empty Chat stream: lines=\(lines) data=\(dataLines)")
        }
    }

    private func reportResponses(_ diagnostic: OpenAIResponsesStreamDecoder.Diagnostic) {
        switch diagnostic {
        case .reasoningItem: logger.debug("Responses reasoning item received")
        case .emptyArguments: logger.warning("Responses tool call has empty arguments")
        case .failed(let code, _): logger.warning("Responses failed: \(code)")
        case .incomplete(let reason): logger.warning("Responses incomplete: \(reason)")
        case .completed(let status, let stop, let tier, let tools, let items, let tokens):
            logger.info("Responses status=\(status ?? "nil") stop=\(stop ?? "nil") tier=\(tier ?? "nil") tools=\(tools) reasoningItems=\(items) reasoningTokens=\(tokens)")
        case .refusal: logger.warning("Responses stream returned a refusal")
        }
    }
}
