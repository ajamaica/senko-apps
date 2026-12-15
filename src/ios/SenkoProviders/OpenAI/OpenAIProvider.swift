import CoreFoundation
import Foundation
import os

/// Plain completions and the shared wire transport used by the agent adapter.
final class OpenAIProvider: LLMProvider {
    enum AuthMode {
        case apiKey(String)
        case oauth(() async throws -> String)
    }
    static let codexClientVersion = "0.144.1"
    static let fastModeDefaultsKey = "codexFastModeEnabled"
    let authMode: AuthMode
    let model: LLMModel
    var name: String { "OpenAI" }
    var customBaseURL: String?
    var appendV1Suffix = true
    var forceResponsesAPI = false
    var useOpenRouterCompat = false
    var isMistral = false
    var isAzure = false
    var providerInstanceId: String?
    var codexAccountId: String?
    var extraHeaders: [String: String] = [:]
    var chatExtraBody: [String: Any] = [:]
    var imageExtraBody: [String: Any] = [:]
    var imagePathOverride: String?
    var absoluteEndpointOverride: String?
    var managedTokenProvider: (@Sendable () async throws -> String)?
    var managedMaxOutputTokens = 4096

    init(apiKey: String, model: LLMModel = .gpt4oMini, customBaseURL: String? = nil, appendV1Suffix: Bool = true) {
        authMode = .apiKey(apiKey)
        self.model = model
        self.customBaseURL = customBaseURL
        self.appendV1Suffix = appendV1Suffix
    }
    init(oauthTokenProvider: @escaping @Sendable () async throws -> String, model: LLMModel = .codexMini) {
        authMode = .oauth(oauthTokenProvider)
        self.model = model
    }
    var isOAuth: Bool { if case .oauth = authMode { return true }; return false }
    var isOpenRouter: Bool { hostDescription.contains("openrouter.ai") }
    var isXAI: Bool { hostDescription.contains("api.x.ai") || hostDescription.contains("//x.ai") }
    var isDashScope: Bool { hostDescription.contains("dashscope") }
    var usesUnifiedReasoningEffort: Bool {
        isAzure || ["volces", "ark.", "api.venice.ai"].contains(where: hostDescription.contains)
    }
    var needsOpenRouterAnthropicCacheControl: Bool { isOpenRouter && model.id.lowercased().hasPrefix("anthropic/") }
    var usesChatCompletionsAPI: Bool { !forceResponsesAPI && (!isOAuth || customBaseURL != nil) }
    var isCodexBackend: Bool { isOAuth && customBaseURL == nil && !forceResponsesAPI }
    var isManaged: Bool { managedTokenProvider != nil }
    private var hostDescription: String { (customBaseURL ?? "").lowercased() }

    func hostRootURL(_ path: String) -> URL? {
        guard path.hasPrefix("/"),
              let base = URLComponents(string: customBaseURL ?? "https://api.openai.com"),
              let scheme = base.scheme, let host = base.host,
              let override = URLComponents(string: path) else { return nil }
        var destination = URLComponents()
        destination.scheme = scheme; destination.host = host; destination.port = base.port
        destination.percentEncodedPath = override.percentEncodedPath
        destination.percentEncodedQuery = override.percentEncodedQuery
        return destination.url
    }

    func endpoint(_ path: String, azure: Bool = true, override: Bool = false, overrideBeforeAzure: Bool = false) throws -> URL {
        let azureRoute = azure && isAzure && customBaseURL != nil
        if override && (overrideBeforeAzure || !azureRoute), let absoluteEndpointOverride, let url = hostRootURL(absoluteEndpointOverride) { return url }
        var base = customBaseURL ?? "https://api.openai.com"
        let value: String
        if azureRoute {
            let halves = base.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            base = String(halves[0])
            trimSlashes(&base)
            if base.hasSuffix("/v1") { base.removeLast(3) }
            trimSlashes(&base)
            if base.hasSuffix("/openai") { base.removeLast(7) }
            trimSlashes(&base)
            value = URLBuilding.join(base, "openai", "deployments", model.id, path)
                + (halves.count > 1 ? "?" + halves[1] : "")
        } else {
            if appendV1Suffix {
                trimSlashes(&base)
                if base.hasSuffix("/v1") { base.removeLast(3) }
                value = URLBuilding.join(base, "v1", path)
            } else { value = URLBuilding.join(base, path) }
        }
        guard let url = URL(string: value), url.scheme != nil, url.host != nil,
              !value.contains(where: { $0.isWhitespace }) else {
            throw LLMError.providerError(message: AppLocalized("Enter a complete provider URL without spaces."))
        }
        return url
    }
    private func trimSlashes(_ text: inout String) { while text.hasSuffix("/") { text.removeLast() } }

    func credential() async throws -> String {
        if isManaged {
            try await SenkoManaged.prepareBackend()
            guard let trustedBase = SenkoManaged.baseURL?.absoluteString, customBaseURL == trustedBase,
                  absoluteEndpointOverride == nil, imagePathOverride == nil,
                  !isAzure, appendV1Suffix, !forceResponsesAPI, extraHeaders.isEmpty else {
                throw SenkoAccountError.unavailable
            }
            if let managedTokenProvider { return try await managedTokenProvider() }
            throw SenkoAccountError.unavailable
        }
        switch authMode {
        case .apiKey(let key): return key
        case .oauth(let obtain): return try await obtain()
        }
    }

    func request(url: URL, token: String, body: Data?, method: String = "POST",
                 contentType: String = "application/json", codex: Bool = false,
                 cacheKey: String? = nil, timeout: TimeInterval = 600) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method; request.httpBody = body; request.timeoutInterval = timeout
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if !token.isEmpty { request.setValue(isAzure ? token : "Bearer " + token, forHTTPHeaderField: isAzure ? "api-key" : "Authorization") }
        if codex {
            request.setValue(Self.codexClientVersion, forHTTPHeaderField: "Version")
            request.setValue("responses=experimental", forHTTPHeaderField: "Openai-Beta")
            request.setValue("codex_cli_rs/\(Self.codexClientVersion) (iOS; arm64)", forHTTPHeaderField: "User-Agent")
            request.setValue("codex_cli_rs", forHTTPHeaderField: "Originator")
            if let codexAccountId { request.setValue(codexAccountId, forHTTPHeaderField: "Chatgpt-Account-Id") }
            if let cacheKey, !cacheKey.isEmpty {
                request.setValue(cacheKey, forHTTPHeaderField: "Session_id")
                request.setValue(cacheKey, forHTTPHeaderField: "Conversation_id")
            }
        }
        for (name, value) in extraHeaders { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    func plainBody(messages: [LLMMessage], system: String?, maxTokens: Int, stream: Bool) -> [String: Any] {
        var body: [String: Any] = ["model": model.id, "stream": stream]
        if usesChatCompletionsAPI {
            var history = messages.map(Self.openAIMessageDict)
            if let system, !system.isEmpty { history.insert(["role": "system", "content": system], at: 0) }
            body["messages"] = history
            body[useOpenRouterCompat ? "max_tokens" : "max_completion_tokens"] = maxTokens
            if stream && !useOpenRouterCompat { body["stream_options"] = ["include_usage": true] }
            if needsOpenRouterAnthropicCacheControl { body["cache_control"] = ["type": "ephemeral"] }
        } else {
            body["store"] = false; body["parallel_tool_calls"] = true
            body["input"] = messages.map(Self.responsesAPIMessageDict)
            if let system, !system.isEmpty { body["instructions"] = system }
            if isCodexBackend {
                body["reasoning"] = ["effort": "low"]
                body["include"] = ["reasoning.encrypted_content"]
            } else if maxTokens > 0 { body["max_output_tokens"] = maxTokens }
            if UserDefaults.standard.bool(forKey: Self.fastModeDefaultsKey), model.id.lowercased().contains("gpt") {
                body["service_tier"] = "priority"
            }
        }
        if !isCodexBackend { body.merge(chatExtraBody) { _, override in override } }
        body["model"] = model.id
        return managedRequestBody(body)
    }

    func managedRequestBody(_ original: [String: Any]) -> [String: Any] {
        guard isManaged else { return original }
        let allowed: Set<String> = ["model", "messages", "stream", "tools", "tool_choice", "parallel_tool_calls",
                                    "temperature", "top_p", "max_completion_tokens", "stream_options", "stop"]
        var body = original.filter { allowed.contains($0.key) }
        let ceiling = max(1, min(managedMaxOutputTokens, SenkoManaged.outputTokenCeiling))
        let requested = [original["max_tokens"] as? Int, original["max_completion_tokens"] as? Int].compactMap { $0 }.min() ?? ceiling
        body["max_completion_tokens"] = max(1, min(requested, ceiling))
        body["model"] = model.id; body["stream"] = true; body["stream_options"] = ["include_usage": true]
        return body
    }

    static func openAIMessageDict(_ msg: LLMMessage) -> [String: Any] { OpenAIMessageEncoder.encode(msg, format: .chatCompletions) }
    static func responsesAPIMessageDict(_ msg: LLMMessage) -> [String: Any] { OpenAIMessageEncoder.encode(msg, format: .responses) }
    func parseResponsesAPITextDelta(_ event: [String: Any]) -> String? { OpenAIResultDecoder.responseTextDelta(event) }
    func parseResponsesAPIUsage(_ event: [String: Any]) -> LLMUsage? { OpenAIResultDecoder.responseUsage(event) }

    func jsonData(_ object: [String: Any], sorted: Bool = true) throws -> Data {
        let limit = 32 * 1024 * 1024
        func estimate(_ value: Any, depth: Int = 0) -> Int {
            guard depth <= 64 else { return limit }
            if let text = value as? String { return min(limit, text.utf8.count * 5 / 4 + 2) }
            if let dict = value as? [String: Any] {
                var size = 2
                for (key, value) in dict {
                    size += key.utf8.count + 4 + estimate(value, depth: depth + 1)
                    if size >= limit { return limit }
                }
                return size
            }
            if let array = value as? [Any] {
                var size = 2
                for value in array {
                    size += estimate(value, depth: depth + 1) + 1
                    if size >= limit { return limit }
                }
                return size
            }
            if value is NSNull { return 4 }
            if let number = value as? NSNumber { return CFGetTypeID(number) == CFBooleanGetTypeID() ? 5 : 20 }
            if let data = value as? Data { return min(limit, data.count) }
            return 16
        }
        let size = estimate(object)
        guard size < limit else { throw LLMError.providerError(message: AppLocalized("This request exceeds the 32 MB limit. Shorten the conversation or remove attachments.")) }
        let available = os_proc_available_memory()
        if size > 4 * 1024 * 1024, available > 0, UInt64(size) * 3 > available {
            throw LLMError.providerError(message: AppLocalized("There is not enough free memory to send this request. Close other sessions and try again."))
        }
        return try JSONSerialization.data(withJSONObject: object, options: sorted ? [.sortedKeys] : [])
    }
}
