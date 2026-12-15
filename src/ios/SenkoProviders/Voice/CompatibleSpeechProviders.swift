import Foundation

final class GroqVoiceProvider: VoiceProvider {
    override var supportsVoiceOutput: Bool { false }

    override func defaultVoiceInputModel() -> String {
        "whisper-large-v3-turbo"
    }

    override func buildVoiceOutputRequest(_ request: VoiceOutputRequest) throws -> URLRequest {
        throw VoiceProviderError.unsupported("Groq speech output is unavailable.")
    }
}

final class AlibabaVoiceProvider: VoiceProvider {
    override func defaultVoiceInputModel() -> String { "paraformer-realtime-v2" }
    override func defaultVoiceOutputModel() -> String { "cosyvoice-v2" }
    override func defaultVoiceOutputVoice() -> String { "longxiaochun" }
}

final class XAIVoiceProvider: VoiceProvider {
    override func voiceInputEndpointPath() -> String { "/v1/stt" }
    override func defaultVoiceInputModel() -> String { "grok-stt" }
    override func defaultVoiceOutputModel() -> String { "grok-tts-1" }
    override func defaultVoiceOutputVoice() -> String { "eve" }
}

final class MiniMaxVoiceProvider: VoiceProvider {
    override var supportsVoiceInput: Bool { false }
    override func defaultVoiceOutputModel() -> String { "speech-2.8-hd" }
    override func defaultVoiceOutputVoice() -> String { "female-shaonv" }
    override func voiceOutputEndpointPath() -> String { "/v1/t2a_v2" }

    override func effectiveBaseURL() -> String {
        var address = super.effectiveBaseURL()
        while address.last == "/" { address.removeLast() }
        let removable = ["/anthropic/v1", "/anthropic", "/v1"]
        if let ending = removable.first(where: { address.hasSuffix($0) }) {
            address.removeLast(ending.count)
        }
        while address.last == "/" { address.removeLast() }
        return address
    }

    override func buildVoiceInputRequest(_ request: VoiceInputRequest) throws -> URLRequest {
        throw VoiceProviderError.unsupported("MiniMax transcription is unavailable.")
    }

    override func buildVoiceOutputRequest(_ request: VoiceOutputRequest) throws -> URLRequest {
        // A model-valued voice is a picker placeholder, not a selected speaker.
        let speaker = request.voice.flatMap { $0 == request.model ? nil : $0 }
            ?? defaultVoiceOutputVoice()
        let voice: [String: Any] = [
            "voice_id": speaker,
            "speed": Int((request.speed ?? 1) * 100),
            "vol": 100,
            "pitch": 0
        ]
        let audio: [String: Any] = [
            "format": request.responseFormat.rawValue,
            "sample_rate": 32_000,
            "bitrate": 128_000
        ]
        let payload: [String: Any] = [
            "text": request.input,
            "model": request.model ?? defaultVoiceOutputModel(),
            "voice_setting": voice,
            "audio_setting": audio,
            "stream": false
        ]
        return try makeJSONRequest(path: voiceOutputEndpointPath(), body: payload)
    }

    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        let outgoing = try buildVoiceOutputRequest(request)
        let response = try await executeRequest(outgoing)
        return try CloudVoiceCodec.miniMaxSpeech(response)
    }
}

final class DoubaoVoiceProvider: VoiceProvider {
    init(providerId: String, apiKey: String?) {
        super.init(providerId: providerId, baseURL: "https://openspeech.bytedance.com", apiKey: apiKey)
    }

    init(providerId: String, apiKey: String?, transport: VoiceRequestTransport) {
        super.init(providerId: providerId, baseURL: "https://openspeech.bytedance.com",
                   apiKey: apiKey, transport: transport)
    }

    override func defaultVoiceInputModel() -> String { "bigmodel" }
    override func defaultVoiceOutputModel() -> String { "zh_female_cancan_uranus_bigtts" }
    override func defaultVoiceOutputVoice() -> String { "zh_female_cancan_uranus_bigtts" }
    override func voiceInputEndpointPath() -> String { "/api/v3/auc/bigmodel/recognize/flash" }
    override func voiceOutputEndpointPath() -> String { "/api/v3/tts/unidirectional" }

    override func applyVoiceAuth(_ request: inout URLRequest) {
        if let apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        }
    }

    override func buildVoiceInputRequest(_ request: VoiceInputRequest) throws -> URLRequest {
        let payload: [String: Any] = [
            "audio": ["data": request.audioData.base64EncodedString()],
            "request": ["model_name": "bigmodel"],
            "user": ["uid": "senko_user"]
        ]
        var outgoing = try makeJSONRequest(path: voiceInputEndpointPath(), body: payload)
        outgoing.setValue("volc.bigasr.auc_turbo", forHTTPHeaderField: "X-Api-Resource-Id")
        outgoing.setValue("-1", forHTTPHeaderField: "X-Api-Sequence")
        outgoing.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Request-Id")
        return outgoing
    }

    override func parseVoiceInputResponse(_ data: Data, request: VoiceInputRequest) throws -> VoiceInputResponse {
        try CloudVoiceCodec.doubaoTranscript(data, language: request.language)
    }

    override func buildVoiceOutputRequest(_ request: VoiceOutputRequest) throws -> URLRequest {
        let selected = request.model ?? request.voice ?? defaultVoiceOutputVoice()
        let speaker = selected.hasPrefix("seed-tts-") ? defaultVoiceOutputVoice() : selected
        let format = request.responseFormat == .wav ? "wav" : "mp3"
        let audio: [String: Any] = ["sample_rate": 24_000, "format": format]
        let parameters: [String: Any] = ["text": request.input, "speaker": speaker, "audio_params": audio]
        var outgoing = try makeJSONRequest(path: voiceOutputEndpointPath(), body: ["req_params": parameters])
        let resource = speaker.hasPrefix("saturn_") || speaker.contains("_uranus_")
            ? "seed-tts-2.0" : "seed-tts-1.0"
        outgoing.setValue(resource, forHTTPHeaderField: "X-Api-Resource-Id")
        outgoing.setValue("keep-alive", forHTTPHeaderField: "Connection")
        return outgoing
    }

    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        let outgoing = try buildVoiceOutputRequest(request)
        let response = try await executeRequest(outgoing)
        return try CloudVoiceCodec.doubaoSpeech(response)
    }
}
