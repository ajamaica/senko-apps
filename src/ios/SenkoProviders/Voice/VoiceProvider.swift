import Foundation

/// Shared speech request orchestration. Subclasses retain the extension points
/// used by the managed provider and native speech provider.
class VoiceProvider: VoiceProviderCapable {
    let providerId: String
    let baseURL: String
    let apiKey: String?
    let transport: VoiceRequestTransport

    init(providerId: String, baseURL: String, apiKey: String? = nil) {
        self.providerId = providerId
        self.baseURL = baseURL
        self.apiKey = apiKey
        transport = .live
    }

    init(providerId: String, baseURL: String, apiKey: String? = nil, transport: VoiceRequestTransport) {
        self.providerId = providerId
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.transport = transport
    }

    var supportsVoiceInput: Bool { true }
    var supportsVoiceOutput: Bool { true }
    func defaultVoiceInputModel() -> String { "whisper-1" }
    func defaultVoiceOutputModel() -> String { "tts-1" }
    func defaultVoiceOutputVoice() -> String { "alloy" }
    func voiceInputEndpointPath() -> String { "/v1/audio/transcriptions" }
    func voiceOutputEndpointPath() -> String { "/v1/audio/speech" }
    func effectiveBaseURL() -> String { baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL }

    func composedURLString(path: String) -> String {
        let base = effectiveBaseURL()
        for version in ["/v1", "/v2", "/v3"] where base.hasSuffix(version) && path.hasPrefix(version + "/") {
            return base + path.dropFirst(version.count)
        }
        return base + path
    }

    func applyVoiceAuth(_ request: inout URLRequest) {
        if let apiKey, !apiKey.isEmpty { request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization") }
    }

    func makeJSONRequest(path: String, body: [String: Any]) throws -> URLRequest {
        var request = try SpeechHTTP.request(composedURLString(path: path), contentType: "application/json")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        applyVoiceAuth(&request)
        return request
    }

    func executeRequest(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await transport.data(request)
        try VoiceRequestTransport.validate(response, body: data)
        return data
    }

    func transcribe(_ request: VoiceInputRequest) async throws -> VoiceInputResponse {
        if let model = request.resolvedModel, usesChatBasedASR(model: model) { return try await transcribeChatBased(request) }
        guard supportsVoiceInput else { throw VoiceProviderError.unsupported("This speech provider does not support transcription.") }
        return try parseVoiceInputResponse(await executeRequest(buildVoiceInputRequest(request)), request: request)
    }

    func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        guard supportsVoiceOutput else { throw VoiceProviderError.unsupported("This speech provider does not support speech output.") }
        return try await executeRequest(buildVoiceOutputRequest(request))
    }

    func buildVoiceInputRequest(_ request: VoiceInputRequest) throws -> URLRequest {
        let boundary = "VoiceBoundary-" + UUID().uuidString
        var result = try SpeechHTTP.request(composedURLString(path: voiceInputEndpointPath()), contentType: "multipart/form-data; boundary=" + boundary)
        result.httpBody = buildMultipartBody(request, boundary: boundary)
        applyVoiceAuth(&result)
        return result
    }

    func buildMultipartBody(_ request: VoiceInputRequest, boundary: String) -> Data {
        VoiceMultipart.encode(request, model: request.model ?? defaultVoiceInputModel(),
                              language: request.language.flatMap(Self.iso639_1), boundary: boundary)
    }

    func parseVoiceInputResponse(_ data: Data, request: VoiceInputRequest) throws -> VoiceInputResponse {
        try CloudVoiceCodec.openAITranscript(data)
    }

    func buildVoiceOutputRequest(_ request: VoiceOutputRequest) throws -> URLRequest {
        var body: [String: Any] = ["model": request.model ?? defaultVoiceOutputModel(),
                                   "voice": request.voice ?? defaultVoiceOutputVoice(),
                                   "input": request.input, "response_format": request.responseFormat.rawValue]
        if let speed = request.speed { body["speed"] = speed }
        return try makeJSONRequest(path: voiceOutputEndpointPath(), body: body)
    }

    func usesChatBasedASR(model: LLMModel) -> Bool {
        let id = model.id.lowercased()
        return id.contains("omni") || (id.contains("audio") && (id.contains("gpt") || id.contains("qwen")))
    }

    func transcribeChatBased(_ request: VoiceInputRequest) async throws -> VoiceInputResponse {
        let language = request.language.flatMap(Self.iso639_1) ?? "auto"
        let instruction = "Write down only the words spoken in this recording. Preserve the spoken language and wording. Do not add explanations, translate, or format the result as Markdown. Return an empty string when speech cannot be understood. Language hint: \(language)."
        let body: [String: Any] = ["model": request.model ?? "gpt-4o-mini-audio-preview",
            "messages": [["role": "system", "content": instruction],
                         ["role": "user", "content": [["type": "input_audio", "input_audio": ["data": request.audioData.base64EncodedString(), "format": "wav"]]]]],
            "max_tokens": 4096, "temperature": 0]
        return try CloudVoiceCodec.chatTranscript(await executeRequest(makeJSONRequest(path: "/v1/chat/completions", body: body)))
    }

    static func iso639_1(from tag: String) -> String? {
        let value = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        return (Locale(identifier: value).language.languageCode?.identifier ?? String(value.split(separator: "-").first ?? "")).lowercased()
    }
}

enum SpeechHTTP {
    static func nonempty(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }
    static func request(_ address: String, contentType: String) throws -> URLRequest {
        guard let url = URL(string: address) else { throw VoiceProviderError.parseError("Invalid speech endpoint URL") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        return request
    }
    static func versioned(_ base: String, version: String) -> String {
        let trimmed = base.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.contains(version) ? trimmed : trimmed + version
    }
}
