import Foundation
import SwiftAnthropic

/// The plain Messages API adapter. HTTP authentication and post-encoding patches
/// are owned by the SDK client; this layer owns Senko's message/event contract.
final class AnthropicProvider: LLMProvider {
    let model: LLMModel
    var name: String { "Anthropic" }
    let service: any AnthropicService
    let isClaudeCode: Bool
    let betaHeaders: [String]?
    let isOfficialAnthropicEndpoint: Bool
    private let logger = AppLogger(category: "Anthropic")
    static let claudeCodeSystemPrompt: String = {
        let identity = ProviderCustomizationGenerated.anthropicOAuthIdentifierPrompt
        guard !identity.isEmpty else { fatalError("Set ANTHROPIC_OAUTH_IDENTIFIER_PROMPT before using Claude subscription authentication.") }
        return identity
    }()

    convenience init(apiKey: String, model: LLMModel = .claudeHaiku45, basePath: String? = nil,
                     appendV1Suffix: Bool = true, customUserAgent: String? = nil) {
        self.init(key: apiKey, model: model, base: basePath, appendV1: appendV1Suffix,
                  oauth: false, client: EagerStreamingHTTPClient(customUserAgent: customUserAgent))
    }
    convenience init(manualToken: String, model: LLMModel = .claudeHaiku45, basePath: String? = nil,
                     appendV1Suffix: Bool = true, customUserAgent: String? = nil) {
        self.init(key: manualToken, model: model, base: basePath, appendV1: appendV1Suffix,
                  oauth: false, client: DualAuthHTTPClient(customUserAgent: customUserAgent))
    }
    convenience init(oauthTokenProvider: @escaping @Sendable () async throws -> String,
                     model: LLMModel = .claudeHaiku45, basePath: String? = nil, appendV1Suffix: Bool = true) {
        self.init(key: "", model: model, base: basePath, appendV1: appendV1Suffix,
                  oauth: true, client: OAuthHTTPClient(tokenProvider: oauthTokenProvider))
    }
    private init(key: String, model: LLMModel, base: String?, appendV1: Bool, oauth: Bool, client: any HTTPClient) {
        self.model = model
        isClaudeCode = oauth
        betaHeaders = oauth ? ["oauth-2025-04-20"] : nil
        var base = base ?? "https://api.anthropic.com"
        if appendV1 {
            while base.hasSuffix("/") { base.removeLast() }
            if base.hasSuffix("/v1") { base.removeLast(3) }
            while base.hasSuffix("/") { base.removeLast() }
        }
        isOfficialAnthropicEndpoint = Self.isOfficialEndpoint(base)
        service = AnthropicServiceFactory.service(apiKey: key, basePath: base,
            betaHeaders: betaHeaders, httpClient: client)
    }

    static func parseClaudeVersion(_ modelId: String) -> (major: Int, minor: Int)? {
        let text = modelId.lowercased()
        guard text.contains("claude"),
              let range = text.range(of: #"[0-9]+(?:[-.][0-9]+)?"#, options: .regularExpression) else { return nil }
        let numbers = text[range].split(whereSeparator: { $0 == "-" || $0 == "." })
        guard let major = Int(numbers[0]) else { return nil }
        return (major, numbers.count > 1 ? Int(numbers[1]) ?? 0 : 0)
    }
    static func modelRejectsTemperature(_ modelId: String) -> Bool {
        modelUsesAdaptiveThinking(modelId)
    }
    static func modelUsesAdaptiveThinking(_ modelId: String) -> Bool {
        guard let version = parseClaudeVersion(modelId) else { return false }
        return version.major > 4 || (version.major == 4 && version.minor >= 6)
    }
    static func modelAcceptsExplicitThinkingDisabled(_ modelId: String) -> Bool {
        guard let version = parseClaudeVersion(modelId) else { return false }
        return version.major == 4 && version.minor >= 6
    }
    func effectiveTemperature(_ temperature: Double?) -> Double? {
        Self.modelRejectsTemperature(model.id) ? nil : temperature
    }
    static func isOfficialEndpoint(_ base: String) -> Bool {
        guard let host = URL(string: base)?.host?.lowercased() else { return false }
        return host == "api.anthropic.com" || host.hasSuffix(".anthropic.com")
    }
    func resolveSystemPrompt(_ userPrompt: String?) -> MessageParameter.System? {
        var blocks: [MessageParameter.Cache] = []
        if isClaudeCode { blocks.append(.init(text: Self.claudeCodeSystemPrompt, cacheControl: nil)) }
        if let userPrompt, !userPrompt.isEmpty {
            blocks.append(.init(text: userPrompt, cacheControl: .init(type: .ephemeral)))
        }
        return blocks.isEmpty ? nil : .list(blocks)
    }

    private func parameters(_ messages: [LLMMessage], system: String?, maxTokens: Int,
                            temperature: Double?, stream: Bool) -> MessageParameter {
        let history: [MessageParameter.Message] = messages.map { message in
            let content: MessageParameter.Message.Content
            if message.images.isEmpty { content = .text(message.content) } else {
                var blocks: [MessageParameter.Message.Content.ContentObject] = message.images.map { image in
                    let mime: MessageParameter.Message.Content.ImageSource.MediaType
                    switch image.mimeType {
                    case "image/jpeg", "image/jpg": mime = .jpeg
                    case "image/gif": mime = .gif
                    case "image/webp": mime = .webp
                    default: mime = .png
                    }
                    return .image(.init(type: .base64, mediaType: mime, data: image.data.base64EncodedString()))
                }
                if !message.content.isEmpty { blocks.append(.text(message.content)) }
                content = .list(blocks)
            }
            return .init(role: message.role == .user ? .user : .assistant, content: content)
        }
        return MessageParameter(model: .other(model.id), messages: history, maxTokens: maxTokens,
            system: resolveSystemPrompt(system), stream: stream, temperature: effectiveTemperature(temperature))
    }
    func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int, temperature: Double?) async throws -> LLMResponse {
        let parameter = parameters(messages, system: systemPrompt, maxTokens: maxTokens, temperature: temperature, stream: false)
        logRequestParameter(parameter)
        do {
            let response = try await service.createMessage(parameter)
            logResponse(response)
            let text = response.content.compactMap { block -> String? in
                if case .text(let text, _) = block { return text }; return nil
            }.joined()
            return LLMResponse(text: text, stopReason: response.stopReason, usage: Self.usage(response.usage))
        } catch { throw mapError(error) }
    }
    func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int, temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        let parameter = parameters(messages, system: systemPrompt, maxTokens: maxTokens, temperature: temperature, stream: true)
        logRequestParameter(parameter)
        do {
            let source = try await service.streamMessage(parameter)
            return AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await event in source {
                            try Task.checkCancellation()
                            self.logStreamEvent(event)
                            switch event.type {
                            case "message_start":
                                continuation.yield(.started)
                                if let usage = event.message?.usage { continuation.yield(.usage(Self.usage(usage))) }
                            case "content_block_delta":
                                if let text = event.delta?.text { continuation.yield(.text(text)) }
                            case "message_delta":
                                if let usage = event.usage { continuation.yield(.usage(Self.usage(usage))) }
                                continuation.yield(.finished(stopReason: event.delta?.stopReason))
                            default: break
                            }
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: self.mapError(error)) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        } catch { throw mapError(error) }
    }
    static func usage(_ usage: MessageResponse.Usage) -> LLMUsage {
        LLMUsage(inputTokens: usage.inputTokens ?? 0, outputTokens: usage.outputTokens,
                 cacheCreationInputTokens: usage.cacheCreationInputTokens, cacheReadInputTokens: usage.cacheReadInputTokens)
    }
    func logRequestParameter(_ parameter: MessageParameter) {
        logger.info("Request model=\(model.id) messages=\(parameter.messages.count) maxTokens=\(parameter.maxTokens)")
    }
    func logResponse(_ response: MessageResponse) {
        logger.info("Response stop=\(response.stopReason ?? "none") input=\(response.usage.inputTokens ?? 0) output=\(response.usage.outputTokens)")
    }
    func logStreamEvent(_ response: MessageStreamResponse) {
        if response.type == "message_delta" {
            logger.info("Stream stop=\(response.delta?.stopReason ?? "none") output=\(response.usage?.outputTokens ?? 0)")
        }
    }
    /// The body comes from the failed response itself, never from a slot
    /// another request could have written.
    func mapError(_ error: Error) -> LLMError {
        AnthropicErrorPolicy.map(error, takeBody: { (error as? AnthropicHTTPFailure)?.body })
    }
    static func extractMessageFromBody(_ body: String?) -> String? { AnthropicErrorPolicy.message(fromBody: body) }
    static func extractAPIErrorMessage(from description: String) -> String { AnthropicErrorPolicy.message(fromSDKDescription: description) }
}
