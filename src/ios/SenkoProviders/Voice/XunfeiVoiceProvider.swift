import Foundation
import CryptoKit

/// Per-request socket operations keep the wire protocol testable without a connection.
struct SpeechSocket {
    let send: (String) async throws -> Void
    let receive: () async throws -> URLSessionWebSocketTask.Message
    let cancel: @Sendable () -> Void

    static func live(_ url: URL) -> SpeechSocket {
        let task = URLSession.shared.webSocketTask(with: url)
        // Its address carries the signed authorization: no redirect elsewhere.
        task.delegate = ProviderRedirectPolicy.shared
        task.resume()
        return SpeechSocket(send: { try await task.send(.string($0)) },
                            receive: { try await task.receive() },
                            cancel: { task.cancel(with: .normalClosure, reason: nil) })
    }
}

final class XunfeiVoiceProvider: VoiceProvider {
    let appId: String
    let apiSecret: String
    private let openSocket: (URL) -> SpeechSocket

    init(providerId: String, appId: String, apiKey: String, apiSecret: String) {
        self.appId = appId
        self.apiSecret = apiSecret
        openSocket = SpeechSocket.live
        super.init(providerId: providerId, baseURL: "https://iat-api.xfyun.cn", apiKey: apiKey)
    }

    init(providerId: String, appId: String, apiKey: String, apiSecret: String, openSocket: @escaping (URL) -> SpeechSocket) {
        self.appId = appId
        self.apiSecret = apiSecret
        self.openSocket = openSocket
        super.init(providerId: providerId, baseURL: "https://iat-api.xfyun.cn", apiKey: apiKey)
    }

    override var supportsVoiceOutput: Bool { true }
    override func applyVoiceAuth(_ request: inout URLRequest) {}

    private func endpoint(host: String, path: String) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        let date = formatter.string(from: Date())
        let input = "host: \(host)\ndate: \(date)\nGET \(path) HTTP/1.1"
        let digest = HMAC<SHA256>.authenticationCode(for: Data(input.utf8), using: SymmetricKey(data: Data(apiSecret.utf8)))
        let signature = Data(digest).base64EncodedString()
        let credentials = "api_key=\"\(apiKey ?? "")\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"\(signature)\""
        let authorization = Data(credentials.utf8).base64EncodedString()
        let encodedDate = date.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? date
        guard let url = URL(string: "https://\(host)\(path)?authorization=\(authorization)&date=\(encodedDate)&host=\(host)") else {
            throw VoiceProviderError.parseError("Unable to construct the signed speech URL.")
        }
        return url
    }

    override func buildVoiceInputRequest(_ request: VoiceInputRequest) throws -> URLRequest {
        var result = URLRequest(url: try endpoint(host: "iat-api.xfyun.cn", path: "/v2/iat"))
        result.httpMethod = "POST"
        result.setValue("application/json", forHTTPHeaderField: "Content-Type")
        result.httpBody = try JSONSerialization.data(withJSONObject: [
            "header": ["app_id": appId, "status": 3],
            "parameter": ["iat": ["domain": "iat", "language": request.language ?? "zh_cn", "accent": "mandarin",
                                   "result": ["encoding": "utf8", "compress": "raw", "format": "json"]]],
            "payload": ["audio": ["encoding": "raw", "sample_rate": 16000, "channels": 1, "bit_depth": 16,
                                   "status": 3, "audio": request.audioData.base64EncodedString()]]])
        return result
    }

    override func parseVoiceInputResponse(_ data: Data, request: VoiceInputRequest) throws -> VoiceInputResponse {
        try CloudVoiceCodec.xunfeiTranscript(data, language: request.language)
    }

    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        try Task.checkCancellation()
        let body: [String: Any] = ["common": ["app_id": appId],
            "business": ["aue": "raw", "auf": "audio/L16;rate=16000", "vcn": SpeechHTTP.nonempty(request.voice) ?? "xiaoyan", "tte": "UTF8"],
            "data": ["status": 2, "text": Data(request.input.utf8).base64EncodedString()]]
        let message = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
        let socket = openSocket(try endpoint(host: "tts-api.xfyun.cn", path: "/v2/tts"))
        let close = socket.cancel
        defer { close() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await socket.send(message)
            var pcm = Data()
            while true {
                try Task.checkCancellation()
                let frame = try await socket.receive()
                try Task.checkCancellation()
                guard case .string(let text) = frame,
                      let envelope = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { continue }
                if let code = envelope["code"] as? Int, code != 0 {
                    throw VoiceProviderError.parseError("Xunfei speech failed (\(code)): \(envelope["message"] as? String ?? "No details provided")")
                }
                let data = envelope["data"] as? [String: Any]
                if let encoded = data?["audio"] as? String, let chunk = Data(base64Encoded: encoded) { pcm.append(chunk) }
                if data?["status"] as? Int == 2 {
                    guard !pcm.isEmpty else { throw VoiceProviderError.parseError("Xunfei completed without audio.") }
                    return VoicePCM.wav(pcm, sampleRate: 16000)
                }
            }
        } onCancel: { close() }
    }
}
