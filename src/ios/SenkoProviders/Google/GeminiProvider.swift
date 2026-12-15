import Foundation

final class GeminiProvider: LLMProvider {
    let name = "Google"
    var model: LLMModel
    var gcpProjectID: String?
    var extraGenerationConfig: [String: Any] = [:]

    private let apiKey: String?
    private let token: (() async throws -> String)?
    private let base: String
    private let sessionID = UUID().uuidString
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 600
        let session = URLSession(configuration: config, delegate: ProviderRedirectPolicy.shared, delegateQueue: nil)
        LLMSessionRegistry.shared.register(session)
        return session
    }()
    private var isCloudCode: Bool { token != nil && gcpProjectID != nil }
    private var profile: GoogleResponseDecoder.Profile { isCloudCode ? .geminiCloudCode : .gemini }

    init(apiKey: String, model: LLMModel = .gemini25Flash, customBasePath: String? = nil) {
        self.apiKey = apiKey; token = nil; self.model = model
        base = customBasePath ?? "https://generativelanguage.googleapis.com/v1beta"
    }
    init(oauthTokenProvider: @escaping () async throws -> String, model: LLMModel = .gemini25Flash,
         customBasePath: String? = nil) {
        apiKey = nil; token = oauthTokenProvider; self.model = model
        base = customBasePath ?? "https://generativelanguage.googleapis.com/v1beta"
    }

    func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                     temperature: Double?) async throws -> LLMResponse {
        let request = try await request(body: plainBody(messages, system: systemPrompt, max: maxTokens,
                                                       temperature: temperature), streaming: false)
        let (data, response) = try await Self.session.data(for: request)
        try validate(response, body: String(decoding: data, as: UTF8.self))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return GoogleResponseDecoder.decode(json, profile: profile).response
    }

    func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                       temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        let request = try await request(body: plainBody(messages, system: systemPrompt, max: maxTokens,
                                                       temperature: temperature), streaming: true)
        let snapshots = try await stream(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var started = false
                    for try await snapshot in snapshots {
                        try Task.checkCancellation()
                        if !started { continuation.yield(.started); started = true }
                        if !snapshot.text.isEmpty { continuation.yield(.text(snapshot.text)) }
                        if let usage = snapshot.usage { continuation.yield(.usage(usage)) }
                    }
                    try Task.checkCancellation()
                    continuation.yield(.finished(stopReason: "end_turn"))
                    continuation.finish()
                } catch {
                    if Task.isCancelled { continuation.finish() }
                    else { continuation.finish(throwing: self.mapError(error)) }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func streamWithTools(contents: [[String: Any]], systemPrompt: String?, maxTokens: Int,
                         tools: [[String: Any]], thinkingLevel: ThinkingLevel) async throws -> AsyncThrowingStream<GeminiStreamEvent, Error> {
        var body: [String: Any] = ["contents": contents, "generationConfig": generation(max: maxTokens, temperature: 0.7, thinking: thinkingLevel)]
        addSystem(systemPrompt, to: &body)
        if !tools.isEmpty {
            body["tools"] = [["functionDeclarations": tools]]
            body["toolConfig"] = ["functionCallingConfig": ["mode": "AUTO"]]
        }
        let request = try await request(body: body, streaming: true)
        let snapshots = try await stream(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await snapshot in snapshots {
                        try Task.checkCancellation()
                        for event in snapshot.toolEvents { continuation.yield(event) }
                    }
                    try Task.checkCancellation()
                    continuation.yield(.done)
                    continuation.finish()
                } catch {
                    if Task.isCancelled { continuation.finish() }
                    else { continuation.finish(throwing: self.mapError(error)) }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func mapError(_ error: Error) -> LLMError {
        if error is CancellationError { return .cancelled }
        if let error = error as? LLMError { return error }
        if let error = error as? URLError {
            return error.code == .cancelled ? .cancelled : .networkError(underlying: error)
        }
        return .providerError(message: error.localizedDescription)
    }

    private func generation(max: Int, temperature: Double?, thinking: ThinkingLevel) -> [String: Any] {
        var result: [String: Any] = ["maxOutputTokens": max]
        if let temperature { result["temperature"] = temperature }
        let config = ThinkingRuleResolver.geminiThinkingConfig(modelId: model.id, level: thinking)
        if !config.isEmpty { result["thinkingConfig"] = config }
        return result
    }

    private func addSystem(_ system: String?, to body: inout [String: Any]) {
        if let system, !system.isEmpty { body["systemInstruction"] = ["parts": [["text": system]]] }
    }

    private func plainBody(_ messages: [LLMMessage], system: String?, max: Int, temperature: Double?) -> [String: Any] {
        let contents: [[String: Any]] = messages.map { message in
            var parts: [[String: Any]] = message.images.map { ["inlineData": ["mimeType": $0.mimeType, "data": $0.data.base64EncodedString()]] }
            if !message.content.isEmpty { parts.append(["text": message.content]) }
            return ["role": message.role == .user ? "user" : "model", "parts": parts]
        }
        var config = generation(max: max, temperature: temperature, thinking: .off)
        if model.capabilities.supportedModalities.contains(.audioOutput) { config["responseModalities"] = ["AUDIO"] }
        else if model.capabilities.supportedModalities.contains(.imageOutput) { config["responseModalities"] = ["TEXT", "IMAGE"] }
        config.merge(extraGenerationConfig) { _, new in new }
        var body: [String: Any] = ["contents": contents, "generationConfig": config]
        if !model.capabilities.supportedModalities.contains(.audioOutput) { addSystem(system, to: &body) }
        return body
    }

    private func request(body: [String: Any], streaming: Bool) async throws -> URLRequest {
        let method = streaming ? "streamGenerateContent?alt=sse" : "generateContent"
        let address = isCloudCode ? "https://cloudcode-pa.googleapis.com/v1internal:\(method)" : URLBuilding.join(base, "models", "\(model.id):\(method)")
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey { request.setValue(apiKey, forHTTPHeaderField: GeminiWireFormat.apiKeyHeader) }
        if let token { request.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization") }
        var payload = body
        if isCloudCode, let project = gcpProjectID {
            request.setValue("GeminiCLI/0.30.0/\(model.id) (darwin; arm64)", forHTTPHeaderField: "User-Agent")
            request.setValue(#"{"ideType":"GEMINI_CLI","platform":"DARWIN_ARM64","pluginType":"GEMINI"}"#, forHTTPHeaderField: "Client-Metadata")
            payload["session_id"] = sessionID
            payload = ["model": model.id, "project": project, "request": payload,
                       "user_prompt_id": String(UInt64.random(in: 0..<0x10000000000000), radix: 16)]
        } else { request.setValue(SenkoUserAgent.default, forHTTPHeaderField: "User-Agent") }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        #if DEBUG
        AppLogger(category: "Gemini").info("POST \(url.host ?? "")\(url.path)")
        let capture = LastAPIRequestBody.shared
        if !capture.isPaused, let data = request.httpBody {
            let limit = LastAPIRequestBody.requestBodyLimit - 64
            var preview = String(decoding: data.prefix(limit), as: UTF8.self)
            if data.count > limit { preview += "\n… [truncated: \(data.count) bytes in total]" }
            capture.set(preview, provider: "Gemini")
        }
        #endif
        return request
    }

    private func validate(_ response: URLResponse, body: String) throws {
        if let refusal = ProviderRedirectPolicy.refusal(response) { throw refusal }
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let status = response.statusCode
        guard !(200..<300).contains(status) else { return }
        let detail = ProviderErrorText.detail(fromBody: body, shape: .google)
        switch status {
        case 401, 403: throw LLMError.invalidAPIKey(detail: "Gemini HTTP \(status)\(detail)")
        case 429: throw LLMError.rateLimited
        case 500, 502, 503, 504, 529: throw LLMError.transientError(message: "Gemini API error \(status)\(detail)")
        default: throw LLMError.providerError(message: "Gemini API error \(status)\(detail)")
        }
    }

    private func stream(_ request: URLRequest) async throws -> AsyncThrowingStream<GoogleResponseDecoder.Snapshot, Error> {
        let profile = self.profile
        // Construction failures must reach the caller's retry/fallback boundary.
        let (bytes, response) = try await Self.session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // The body as it came, line breaks included, up to a byte limit long
            // enough for an error with a long `details` list; the message is
            // taken from the first JSON value in it.
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count >= ProviderErrorText.readLimit { break }
            }
            try validate(response, body: String(decoding: data, as: UTF8.self))
        }
        return AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data: "),
                              let payload = line.dropFirst(6).data(using: .utf8),
                              let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
                        else { continue }
                        continuation.yield(GoogleResponseDecoder.decode(object, profile: profile))
                    }
                    continuation.finish()
                } catch {
                    if Task.isCancelled { continuation.finish() }
                    else { continuation.finish(throwing: self.mapError(error)) }
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }
}
