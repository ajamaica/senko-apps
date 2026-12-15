import Foundation

enum VoiceInputFormat: String {
    case json
    case text
    case srt
    case vtt
}

enum VoiceOutputFormat: String {
    case mp3
    case opus
    case wav
    case aac
}

struct VoiceInputRequest {
    let audioData: Data
    let model: String?
    let language: String?
    let responseFormat: VoiceInputFormat
    let prompt: String?
    let resolvedModel: LLMModel?
    let onDeviceRecognition: Bool?

    init(audioData: Data, model: String? = nil, language: String? = nil,
         responseFormat: VoiceInputFormat = .json, prompt: String? = nil,
         resolvedModel: LLMModel? = nil, onDeviceRecognition: Bool? = nil) {
        self.responseFormat = responseFormat
        self.onDeviceRecognition = onDeviceRecognition
        self.resolvedModel = resolvedModel
        self.prompt = prompt
        self.language = language
        self.model = model
        self.audioData = audioData
    }
}

struct VoiceInputResponse {
    let text: String
    let language: String?
    let duration: Double?
}

struct VoiceOutputRequest {
    let input: String
    let model: String?
    let voice: String?
    let speed: Float?
    let responseFormat: VoiceOutputFormat

    init(input: String, model: String? = nil, voice: String? = nil,
         speed: Float? = nil, responseFormat: VoiceOutputFormat = .mp3) {
        self.responseFormat = responseFormat
        self.speed = speed
        self.voice = voice
        self.model = model
        self.input = input
    }
}

protocol VoiceInputCapable {
    var supportsVoiceInput: Bool { get }
    func transcribe(_ request: VoiceInputRequest) async throws -> VoiceInputResponse
}

protocol VoiceOutputCapable {
    var supportsVoiceOutput: Bool { get }
    func synthesize(_ request: VoiceOutputRequest) async throws -> Data
}

typealias VoiceProviderCapable = VoiceInputCapable & VoiceOutputCapable

enum VoiceProviderError: LocalizedError {
    case unsupported(String)
    case httpError(Int, Data?)
    case parseError(String)
    case authError
    case noAudioData

    var errorDescription: String? {
        switch self {
        case let .unsupported(message), let .parseError(message):
            return message
        case .authError:
            return AppLocalized("Authentication failed. Check the API key.")
        case .noAudioData:
            return AppLocalized("No audio was returned.")
        case let .httpError(status, payload):
            let heading = "Request failed (HTTP \(Int32(truncatingIfNeeded: status)))"
            if let payload, let detail = Self.message(in: payload) {
                return heading + ": " + detail
            }
            if status == 404 {
                return AppLocalized("Request failed (HTTP 404) — check the provider's Base URL and model name")
            }
            return heading
        }
    }

    private static func message(in payload: Data) -> String? {
        if let fields = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] {
            let nested = fields["error"] as? [String: Any]
            let choices = [nested?["message"] as? String, fields["error"] as? String, fields["message"] as? String]
            for choice in choices {
                if let choice { return choice }
            }
        }
        guard let decoded = String(data: payload, encoding: .utf8) else { return nil }
        let text = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text.count < 200 ? text : nil
    }
}
