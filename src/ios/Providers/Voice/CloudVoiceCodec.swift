import Foundation

/// Envelope decisions for cloud voice responses. Projection is deliberately strict for
/// object arrays, but media stays encoded until its vendor's selection rules choose it.
enum CloudVoiceCodec {
    static func openAITranscript(_ data: Data) throws -> VoiceInputResponse {
        struct Transcript: Decodable {
            let text: String
            let language: String?
            let duration: Double?
        }
        if let value = try? JSONDecoder().decode(Transcript.self, from: data) {
            return VoiceInputResponse(text: value.text, language: value.language, duration: value.duration)
        }
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            throw VoiceProviderError.parseError("Empty or undecodable ASR response")
        }
        return VoiceInputResponse(text: text, language: nil, duration: nil)
    }

    static func chatTranscript(_ data: Data) throws -> VoiceInputResponse {
        struct Envelope: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        let text = envelope.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return VoiceInputResponse(text: text, language: nil, duration: nil)
    }

    static func miniMaxSpeech(_ data: Data) throws -> Data {
        let envelope = VoiceObject(data)
        if let status = envelope?.object("base_resp"), let code = status.integer("status_code"), code != 0 {
            throw VoiceProviderError.parseError("MiniMax TTS error [\(code)]: \(status.string("status_msg") ?? "unknown error")")
        }
        // Current deployments use hex; some return base64 in the same slot.
        // A present, malformed string must not silently select the legacy slot.
        if let primary = envelope?.object("data")?.string("audio") {
            guard let audio = strictHex(primary) ?? Data(base64Encoded: primary) else {
                throw VoiceProviderError.parseError("MiniMax TTS: data.audio is neither hex nor base64")
            }
            return audio
        }
        guard let audio = envelope?.object("audio")?.base64("audio") else {
            throw VoiceProviderError.parseError("Unexpected MiniMax TTS response format")
        }
        return audio
    }

    private static func strictHex(_ encoded: String) -> Data? {
        let bytes = encoded.utf8
        guard !bytes.isEmpty, bytes.count.isMultiple(of: 2) else { return nil }
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48
            case 65...70: return byte - 55
            case 97...102: return byte - 87
            default: return nil
            }
        }
        // Validate before allocating output; a base64 string usually fails immediately.
        guard bytes.allSatisfy({ digit($0) != nil }) else { return nil }
        var result = Data(capacity: bytes.count / 2)
        var cursor = bytes.makeIterator()
        while let high = cursor.next(), let low = cursor.next() {
            result.append((digit(high)! << 4) | digit(low)!)
        }
        return result
    }

    static func doubaoSpeech(_ data: Data) throws -> Data {
        var audio = Data()
        for line in data.split(separator: 10) {
            guard let frame = VoiceObject(Data(line)), frame.integer("code") == 0,
                  let encoded = frame.string("data"), !encoded.isEmpty,
                  let chunk = Data(base64Encoded: encoded) else { continue }
            audio.append(chunk)
        }
        guard !audio.isEmpty else {
            throw VoiceProviderError.parseError("Doubao v3 TTS: no audio frames in response (\(data.count) bytes).")
        }
        return audio
    }

    static func doubaoTranscript(_ data: Data, language: String?) throws -> VoiceInputResponse {
        let envelope = VoiceObject(data)
        guard let text = envelope?.object("result")?.string("text") else {
            throw VoiceProviderError.parseError("Unexpected Doubao v3 ASR response format")
        }
        let milliseconds = envelope?.object("audio_info")?.number("duration")
        return VoiceInputResponse(text: text, language: language, duration: milliseconds.map { $0 / 1000 })
    }

    static func mimoTranscript(_ data: Data) throws -> VoiceInputResponse {
        let envelope = VoiceObject(data)
        guard let text = envelope?.firstObject("choices")?.object("message")?.string("content") else {
            throw VoiceProviderError.parseError("Unexpected MiMo ASR response format")
        }
        return VoiceInputResponse(text: text, language: nil, duration: envelope?.object("usage")?.number("seconds"))
    }

    static func mimoSpeech(_ data: Data) throws -> Data {
        guard let audio = VoiceObject(data)?.firstObject("choices")?.object("message")?.object("audio")?.base64("data") else {
            throw VoiceProviderError.parseError("Unexpected MiMo TTS response format")
        }
        return audio
    }

    static func geminiSpeech(_ data: Data) throws -> Data {
        guard let parts = VoiceObject(data)?.firstObject("candidates")?.object("content")?.objects("parts") else {
            throw VoiceProviderError.parseError("Unexpected Gemini TTS response")
        }
        for part in parts {
            guard let inline = part.object("inlineData"), let audio = inline.base64("data") else { continue }
            let mime = inline.string("mimeType") ?? "audio/L16;rate=24000"
            if mime.lowercased().contains("wav") { return audio }
            let rate = mime.range(of: "rate=").flatMap { Int(mime[$0.upperBound...].prefix(while: \.isNumber)) } ?? 24000
            return VoicePCM.wav(audio, sampleRate: rate)
        }
        throw VoiceProviderError.parseError("No audio in Gemini TTS response")
    }

    static func deepgramTranscript(_ data: Data, language: String?) throws -> VoiceInputResponse {
        guard let text = VoiceObject(data)?.object("results")?.firstObject("channels")?.firstObject("alternatives")?.string("transcript") else {
            throw VoiceProviderError.parseError("Unexpected Deepgram ASR response")
        }
        return VoiceInputResponse(text: text, language: language, duration: nil)
    }

    static func xunfeiTranscript(_ data: Data, language: String?) throws -> VoiceInputResponse {
        let envelope = VoiceObject(data)
        guard envelope?.object("header")?.integer("code") == 0,
              let bytes = envelope?.object("payload")?.object("result")?.base64("text"),
              let result = VoiceObject(bytes) else {
            throw VoiceProviderError.parseError("Unexpected Xunfei ASR response format")
        }
        let text = (result.objects("ws") ?? []).flatMap { $0.objects("cw") ?? [] }
            .compactMap { $0.string("w") }.joined()
        return VoiceInputResponse(text: text, language: language, duration: nil)
    }
}

/// Incremental SSE audio decoder. The caller owns I/O and stops when consume returns
/// false. No later event can resurrect a stream after [DONE].
struct OpenRouterAudioStream {
    private var pcm = Data()
    private(set) var transcript = ""
    private var finished = false

    mutating func consume(_ line: String) -> Bool {
        guard !finished else { return false }
        guard line.hasPrefix("data:") else { return true }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            finished = true
            return false
        }
        guard let choices = VoiceObject(Data(payload.utf8))?.objects("choices") else { return true }
        for choice in choices {
            guard let audio = choice.object("delta")?.object("audio") else { continue }
            if let chunk = audio.base64("data") { pcm.append(chunk) }
            if let text = audio.string("transcript") { transcript += text }
        }
        return true
    }

    func finish(model: String) throws -> Data {
        guard !pcm.isEmpty else {
            let detail = transcript.isEmpty ? "" : " (transcript: \(transcript.prefix(80)))"
            throw VoiceProviderError.parseError("OpenRouter returned no audio data for \(model)" + detail)
        }
        return VoicePCM.wav(pcm, sampleRate: 24000)
    }
}

/// The cloud APIs here all supply signed, little-endian, mono PCM16.
enum VoicePCM {
    static func wav(_ samples: Data, sampleRate: Int) -> Data {
        var header: [UInt8] = []
        header.reserveCapacity(44)
        func ascii(_ text: String) { header.append(contentsOf: text.utf8) }
        func littleEndian(_ value: UInt32, bytes: Int = 4) {
            for offset in 0..<bytes { header.append(UInt8(truncatingIfNeeded: value >> (8 * offset))) }
        }
        ascii("RIFF")
        littleEndian(36 + UInt32(samples.count))
        ascii("WAVEfmt ")
        littleEndian(16)
        littleEndian(1, bytes: 2) // PCM
        littleEndian(1, bytes: 2) // mono
        littleEndian(UInt32(sampleRate))
        littleEndian(UInt32(sampleRate * 2))
        littleEndian(2, bytes: 2) // block alignment
        littleEndian(16, bytes: 2)
        ascii("data")
        littleEndian(UInt32(samples.count))
        var result = Data(capacity: 44 + samples.count)
        result.append(contentsOf: header)
        result.append(samples)
        return result
    }
}

/// Binary multipart writer with a fixed field order shared by compatible ASR APIs.
enum VoiceMultipart {
    static func encode(_ request: VoiceInputRequest, model: String, language: String?, boundary: String) -> Data {
        var body = Data()
        func text(_ value: String) { body.append(contentsOf: value.utf8) }
        func field(_ name: String, _ value: String) {
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        text("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(request.audioData)
        text("\r\n")
        field("model", model)
        if let language { field("language", language) }
        field("response_format", request.responseFormat.rawValue)
        if let prompt = request.prompt { field("prompt", prompt) }
        text("--\(boundary)--\r\n")
        return body
    }
}

/// Preserve JSONSerialization's established scalar casts and all-or-nothing object
/// array casts. In particular, never compactMap a malformed choices/parts array.
private struct VoiceObject {
    private let fields: [String: Any]
    init?(_ data: Data) {
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.fields = fields
    }
    private init(_ fields: [String: Any]) { self.fields = fields }
    func string(_ key: String) -> String? { fields[key] as? String }
    func integer(_ key: String) -> Int? { fields[key] as? Int }
    func number(_ key: String) -> Double? { fields[key] as? Double }
    func object(_ key: String) -> VoiceObject? { (fields[key] as? [String: Any]).map(VoiceObject.init) }
    func objects(_ key: String) -> [VoiceObject]? { (fields[key] as? [[String: Any]]).map { $0.map(VoiceObject.init) } }
    func firstObject(_ key: String) -> VoiceObject? { (fields[key] as? [[String: Any]])?.first.map(VoiceObject.init) }
    func base64(_ key: String) -> Data? { string(key).flatMap { Data(base64Encoded: $0) } }
}
