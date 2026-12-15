import Foundation

final class GeminiVoiceProvider: VoiceProvider {
    override var supportsVoiceInput: Bool { false }
    override var supportsVoiceOutput: Bool { true }
    override func defaultVoiceOutputModel() -> String { "gemini-2.5-flash-preview-tts" }
    override func buildVoiceOutputRequest(_ request: VoiceOutputRequest) throws -> URLRequest {
        let model = request.model ?? defaultVoiceOutputModel()
        let address = SpeechHTTP.versioned(baseURL, version: "/v1beta") + "/models/\(model):generateContent"
        let voices = ["Kore", "Puck", "Charon", "Fenrir", "Aoede", "Zephyr", "Leda", "Orus"]
        let voice = request.voice.flatMap { voices.contains($0) ? $0 : nil } ?? "Kore"
        var result = try SpeechHTTP.request(address, contentType: "application/json")
        if let apiKey, !apiKey.isEmpty { result.setValue(apiKey, forHTTPHeaderField: GeminiWireFormat.apiKeyHeader) }
        result.httpBody = try JSONSerialization.data(withJSONObject: [
            "contents": [["parts": [["text": request.input]]]],
            "generationConfig": ["responseModalities": ["AUDIO"],
                                 "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": voice]]]]])
        return result
    }
    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        try CloudVoiceCodec.geminiSpeech(await executeRequest(buildVoiceOutputRequest(request)))
    }
}

final class ElevenLabsVoiceProvider: VoiceProvider {
    override var supportsVoiceInput: Bool { false }
    override var supportsVoiceOutput: Bool { true }
    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        let voice = SpeechHTTP.nonempty(request.model) ?? SpeechHTTP.nonempty(request.voice) ?? "21m00Tcm4TlvDq8ikWAM"
        var result = try SpeechHTTP.request(SpeechHTTP.versioned(baseURL, version: "/v1") + "/text-to-speech/" + voice, contentType: "application/json")
        result.setValue(apiKey ?? "", forHTTPHeaderField: "xi-api-key")
        result.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        result.httpBody = try JSONSerialization.data(withJSONObject: ["text": request.input, "model_id": "eleven_multilingual_v2",
            "voice_settings": ["stability": 0.5, "similarity_boost": 0.75]])
        return try await executeRequest(result)
    }
}

final class DeepgramVoiceProvider: VoiceProvider {
    override var supportsVoiceInput: Bool { true }
    override var supportsVoiceOutput: Bool { true }
    override func buildVoiceInputRequest(_ request: VoiceInputRequest) throws -> URLRequest {
        let model = SpeechHTTP.nonempty(request.model) ?? "nova-2"
        var address = SpeechHTTP.versioned(baseURL, version: "/v1") + "/listen?model=\(model)&smart_format=true"
        if let language = request.language, !language.isEmpty { address += "&language=" + language }
        var result = try SpeechHTTP.request(address, contentType: "audio/wav")
        result.setValue("Token " + (apiKey ?? ""), forHTTPHeaderField: "Authorization")
        result.httpBody = request.audioData
        return result
    }
    override func parseVoiceInputResponse(_ data: Data, request: VoiceInputRequest) throws -> VoiceInputResponse {
        try CloudVoiceCodec.deepgramTranscript(data, language: request.language)
    }
    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        let model = SpeechHTTP.nonempty(request.model) ?? "aura-asteria-en"
        var result = try SpeechHTTP.request(SpeechHTTP.versioned(baseURL, version: "/v1") + "/speak?model=" + model, contentType: "application/json")
        result.setValue("Token " + (apiKey ?? ""), forHTTPHeaderField: "Authorization")
        result.httpBody = try JSONSerialization.data(withJSONObject: ["text": request.input])
        return try await executeRequest(result)
    }
}

final class AzureTTSVoiceProvider: VoiceProvider {
    override var supportsVoiceInput: Bool { false }
    override var supportsVoiceOutput: Bool { true }
    override func defaultVoiceOutputModel() -> String { "azure-tts" }
    override func defaultVoiceOutputVoice() -> String { "zh-CN-XiaoxiaoNeural" }
    override func buildVoiceInputRequest(_ request: VoiceInputRequest) throws -> URLRequest {
        throw VoiceProviderError.unsupported("Azure transcription is unavailable.")
    }
    override func buildVoiceOutputRequest(_ request: VoiceOutputRequest) throws -> URLRequest {
        let voice = request.voice ?? defaultVoiceOutputVoice()
        let parts = voice.split(separator: "-")
        let language = parts.count >= 2 ? parts.prefix(2).joined(separator: "-") : "en-US"
        let escaped = request.input.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        var result = try SpeechHTTP.request(composedURLString(path: "/cognitiveservices/v1"), contentType: "application/ssml+xml")
        if let apiKey, !apiKey.isEmpty { result.setValue(apiKey, forHTTPHeaderField: "Ocp-Apim-Subscription-Key") }
        result.setValue("audio-24khz-48kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        result.httpBody = Data("<speak version=\"1.0\" xmlns=\"http://www.w3.org/2001/10/synthesis\" xml:lang=\"\(language)\"><voice name=\"\(voice)\">\(escaped)</voice></speak>".utf8)
        return result
    }
}

final class MimoVoiceProvider: VoiceProvider {
    override func defaultVoiceInputModel() -> String { "mimo-v2.5-asr" }
    override func defaultVoiceOutputModel() -> String { "mimo-v2.5-tts" }
    override func defaultVoiceOutputVoice() -> String { "mimo_default" }
    override func transcribe(_ request: VoiceInputRequest) async throws -> VoiceInputResponse {
        let body: [String: Any] = ["model": request.model ?? defaultVoiceInputModel(),
            "messages": [["role": "user", "content": [["type": "input_audio", "input_audio": ["data": request.audioData.base64EncodedString(), "format": "wav"]]]]],
            "asr_options": ["language": request.language.flatMap(Self.iso639_1) ?? "auto"]]
        return try CloudVoiceCodec.mimoTranscript(await executeRequest(makeJSONRequest(path: "/v1/chat/completions", body: body)))
    }
    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        let models = ["mimo-v2.5-tts", "mimo-v2.5-tts-voicedesign", "mimo-v2.5-tts-voiceclone"]
        let selection = request.model ?? defaultVoiceOutputModel()
        let isModel = models.contains(selection)
        let model = isModel ? selection : defaultVoiceOutputModel()
        let voice = isModel ? request.voice : selection
        var audio: [String: Any] = ["format": "wav"]
        if let voice, model != "mimo-v2.5-tts-voicedesign" { audio["voice"] = voice }
        let body: [String: Any] = ["model": model, "audio": audio,
            "messages": [["role": "user", "content": ""], ["role": "assistant", "content": request.input]]]
        return try CloudVoiceCodec.mimoSpeech(await executeRequest(makeJSONRequest(path: "/v1/chat/completions", body: body)))
    }
}

final class OpenRouterVoiceProvider: VoiceProvider {
    override func usesChatBasedASR(model: LLMModel) -> Bool {
        !Self.isDedicatedTranscriptionModel(model.id)
    }
    static func isDedicatedTranscriptionModel(_ modelId: String) -> Bool {
        let id = modelId.lowercased()
        return ["whisper", "transcribe", "deepgram/"].contains(where: id.contains)
    }
    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        let model = request.model ?? defaultVoiceOutputModel()
        let id = model.lowercased()
        guard id.contains("audio"), id.contains("gpt") || id.contains("openai") else { return try await super.synthesize(request) }
        let voices = ["alloy", "echo", "fable", "onyx", "nova", "shimmer", "coral", "verse", "ballad", "ash", "sage", "marin", "cedar"]
        let requestedVoice = request.voice?.lowercased() ?? defaultVoiceOutputVoice()
        let selectedVoice = voices.contains(requestedVoice) ? requestedVoice : defaultVoiceOutputVoice()
        let http = try makeJSONRequest(path: "/v1/chat/completions", body: ["model": model,
            "modalities": ["text", "audio"], "audio": ["voice": selectedVoice, "format": "pcm16"],
            "stream": true, "messages": [["role": "user", "content": request.input]]])
        var stream = OpenRouterAudioStream()
        try await transport.lines(http) { stream.consume($0) }
        return try stream.finish(model: model)
    }
    static func wrapPCM16InWAV(_ pcm: Data, sampleRate: Int) -> Data { VoicePCM.wav(pcm, sampleRate: sampleRate) }
}
