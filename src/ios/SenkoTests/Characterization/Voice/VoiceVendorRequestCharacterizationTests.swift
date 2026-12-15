import CryptoKit
import Foundation
import XCTest
@testable import Senko

/// Voice spec §3.1–§3.4 / §17.3 G4: the wire shape of every vendor request.
/// Requests go through a real `URLSession` whose only protocol class is a stub,
/// so URL, method, headers and body are read as the network would see them.
final class VoiceVendorRequestCharacterizationTests: XCTestCase {
    private let wav = Data([0x52, 0x49, 0x46, 0x46, 1, 2, 3, 4])

    override func setUp() { VoiceWireStub.reset() }

    private func transport() -> VoiceRequestTransport { VoiceWireStub.transport() }

    private func body(_ r: VoiceWireStub.Captured) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: r.body) as? [String: Any], String(decoding: r.body, as: UTF8.self))
    }

    private func last() throws -> VoiceWireStub.Captured { try XCTUnwrap(VoiceWireStub.captured().last) }

    // MARK: OpenAI-compatible base

    func testBaseTranscriptionRequest() async throws {
        VoiceWireStub.respond(#"{"text":"hello"}"#)
        let p = VoiceProvider(providerId: "p", baseURL: "https://asr.example/openai/v1/", apiKey: "k", transport: transport())
        let r = try await p.transcribe(.init(audioData: wav, language: "zh-Hans-CN"))
        XCTAssertEqual(r.text, "hello")
        let req = try last()
        XCTAssertEqual(req.method, "POST")
        XCTAssertEqual(req.url, "https://asr.example/openai/v1/audio/transcriptions")
        XCTAssertEqual(req.headers["Authorization"], "Bearer k")
        let type = try XCTUnwrap(req.headers["Content-Type"])
        XCTAssertTrue(type.hasPrefix("multipart/form-data; boundary=VoiceBoundary-"), type)
        let text = String(decoding: req.body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"model\"\r\n\r\nwhisper-1\r\n"))
        XCTAssertTrue(text.contains("name=\"language\"\r\n\r\nzh\r\n"))
        XCTAssertTrue(text.contains("name=\"response_format\"\r\n\r\njson\r\n"))
    }

    func testBaseSpeechRequestAndNoAuthWithoutKey() async throws {
        VoiceWireStub.respond(bytes: Data([9, 9]))
        let p = VoiceProvider(providerId: "p", baseURL: "https://tts.example", apiKey: "", transport: transport())
        let audio = try await p.synthesize(.init(input: "hi"))
        XCTAssertEqual(audio, Data([9, 9]))
        let req = try last()
        XCTAssertEqual(req.url, "https://tts.example/v1/audio/speech")
        XCTAssertNil(req.headers["Authorization"])
        XCTAssertEqual(req.headers["Content-Type"], "application/json")
        let b = try body(req)
        XCTAssertEqual(b["model"] as? String, "tts-1")
        XCTAssertEqual(b["voice"] as? String, "alloy")
        XCTAssertEqual(b["input"] as? String, "hi")
        XCTAssertEqual(b["response_format"] as? String, "mp3")
        XCTAssertNil(b["speed"])
    }

    func testChatBasedASRShape() async throws {
        VoiceWireStub.respond(#"{"choices":[{"message":{"content":"words"}}]}"#)
        let p = VoiceProvider(providerId: "p", baseURL: "https://x.example", apiKey: "k", transport: transport())
        for (id, chat) in [("qwen2.5-omni", true), ("gpt-4o-audio-preview", true), ("qwen-audio", true),
                           ("whisper-1", false), ("audio-only", false)] {
            XCTAssertEqual(p.usesChatBasedASR(model: LLMModel(id: id, displayName: id, provider: "OpenAI")), chat, id)
        }
        let model = LLMModel(id: "gpt-4o-audio-preview", displayName: "A", provider: "OpenAI")
        _ = try await p.transcribe(.init(audioData: wav, language: nil, resolvedModel: model))
        let req = try last()
        XCTAssertEqual(req.url, "https://x.example/v1/chat/completions")
        let b = try body(req)
        XCTAssertEqual(b["model"] as? String, "gpt-4o-mini-audio-preview", "request model absent → default")
        XCTAssertEqual(b["max_tokens"] as? Int, 4096)
        XCTAssertEqual(b["temperature"] as? Int, 0)
        let messages = try XCTUnwrap(b["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["system", "user"])
        XCTAssertTrue((messages[0]["content"] as? String)?.hasSuffix("Language hint: auto.") == true)
        let part = try XCTUnwrap((messages[1]["content"] as? [[String: Any]])?.first)
        XCTAssertEqual(part["type"] as? String, "input_audio")
        XCTAssertEqual((part["input_audio"] as? [String: String]), ["data": wav.base64EncodedString(), "format": "wav"])
    }

    // MARK: Vendors

    func testGroqAndAlibabaAndXAIDefaults() async throws {
        VoiceWireStub.respond(#"{"text":"t"}"#)
        let groq = GroqVoiceProvider(providerId: "g", baseURL: "https://api.groq.com/openai/v1", apiKey: "k", transport: transport())
        XCTAssertFalse(groq.supportsVoiceOutput)
        _ = try await groq.transcribe(.init(audioData: wav))
        XCTAssertTrue(String(decoding: try last().body, as: UTF8.self).contains("\r\n\r\nwhisper-large-v3-turbo\r\n"))
        do {
            _ = try await groq.synthesize(.init(input: "x"))
            XCTFail("Groq TTS should throw")
        } catch VoiceProviderError.unsupported {}

        let ali = AlibabaVoiceProvider(providerId: "a", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", apiKey: "k", transport: transport())
        _ = try await ali.transcribe(.init(audioData: wav))
        XCTAssertTrue(String(decoding: try last().body, as: UTF8.self).contains("\r\n\r\nparaformer-realtime-v2\r\n"))
        VoiceWireStub.respond(bytes: Data([1]))
        _ = try await ali.synthesize(.init(input: "x"))
        let aliTTS = try body(try last())
        XCTAssertEqual(aliTTS["model"] as? String, "cosyvoice-v2")
        XCTAssertEqual(aliTTS["voice"] as? String, "longxiaochun")

        VoiceWireStub.respond(#"{"text":"t"}"#)
        let xai = XAIVoiceProvider(providerId: "x", baseURL: "https://api.x.ai", apiKey: "k", transport: transport())
        _ = try await xai.transcribe(.init(audioData: wav))
        XCTAssertEqual(try last().url, "https://api.x.ai/v1/stt")
        XCTAssertTrue(String(decoding: try last().body, as: UTF8.self).contains("\r\n\r\ngrok-stt\r\n"))
        VoiceWireStub.respond(bytes: Data([1]))
        _ = try await xai.synthesize(.init(input: "x"))
        let xb = try body(try last())
        XCTAssertEqual(xb["model"] as? String, "grok-tts-1")
        XCTAssertEqual(xb["voice"] as? String, "eve")
    }

    func testMiniMaxSpeech() async throws {
        VoiceWireStub.respond(#"{"data":{"audio":"0102"},"base_resp":{"status_code":0}}"#)
        let p = MiniMaxVoiceProvider(providerId: "m", baseURL: "https://api.minimax.io/anthropic/v1/", apiKey: "k", transport: transport())
        XCTAssertFalse(p.supportsVoiceInput)
        _ = try? await p.synthesize(.init(input: "你好", voice: "male-qn", speed: 1.5))
        let req = try last()
        XCTAssertEqual(req.url, "https://api.minimax.io/v1/t2a_v2")
        let b = try body(req)
        XCTAssertEqual(b["model"] as? String, "speech-2.8-hd")
        XCTAssertEqual(b["text"] as? String, "你好")
        XCTAssertEqual(b["stream"] as? Bool, false)
        let v = try XCTUnwrap(b["voice_setting"] as? [String: Any])
        XCTAssertEqual(v["voice_id"] as? String, "male-qn")
        XCTAssertEqual(v["speed"] as? Int, 150)
        XCTAssertEqual(v["vol"] as? Int, 100)
        XCTAssertEqual(v["pitch"] as? Int, 0)
        let a = try XCTUnwrap(b["audio_setting"] as? [String: Any])
        XCTAssertEqual(a["sample_rate"] as? Int, 32000)
        XCTAssertEqual(a["bitrate"] as? Int, 128000)
        XCTAssertEqual(a["format"] as? String, "mp3")
    }

    func testDoubaoRecognizeAndSpeech() async throws {
        VoiceWireStub.respond(#"{"result":{"text":"好"}}"#)
        let p = DoubaoVoiceProvider(providerId: "d", apiKey: "dk", transport: transport())
        _ = try? await p.transcribe(.init(audioData: wav))
        var req = try last()
        XCTAssertEqual(req.url, "https://openspeech.bytedance.com/api/v3/auc/bigmodel/recognize/flash")
        XCTAssertEqual(req.headers["X-Api-Key"], "dk")
        XCTAssertNil(req.headers["Authorization"])
        XCTAssertEqual(req.headers["X-Api-Resource-Id"], "volc.bigasr.auc_turbo")
        XCTAssertEqual(req.headers["X-Api-Sequence"], "-1")
        XCTAssertNotNil(UUID(uuidString: req.headers["X-Api-Request-Id"] ?? ""))
        var b = try body(req)
        XCTAssertEqual((b["user"] as? [String: String])?["uid"], "senko_user")
        XCTAssertEqual((b["audio"] as? [String: String])?["data"], wav.base64EncodedString())
        XCTAssertEqual((b["request"] as? [String: String])?["model_name"], "bigmodel")

        let cases: [(String?, String?, String, String)] = [
            (nil, nil, "zh_female_cancan_uranus_bigtts", "seed-tts-2.0"),
            ("zh_female_shuangkuaisisi_moon_bigtts", nil, "zh_female_shuangkuaisisi_moon_bigtts", "seed-tts-1.0"),
            (nil, "saturn_voice", "saturn_voice", "seed-tts-2.0"),
            ("seed-tts-2.0", nil, "zh_female_cancan_uranus_bigtts", "seed-tts-2.0"),
        ]
        for (model, voice, speaker, resource) in cases {
            VoiceWireStub.respond(#"{"code":0,"data":"AQI="}"# + "\n" + #"{"code":20000000}"#)
            _ = try? await p.synthesize(.init(input: "hi", model: model, voice: voice, responseFormat: .wav))
            req = try last()
            XCTAssertEqual(req.url, "https://openspeech.bytedance.com/api/v3/tts/unidirectional")
            XCTAssertEqual(req.headers["X-Api-Resource-Id"], resource, speaker)
            XCTAssertEqual(req.headers["Connection"], "keep-alive")
            b = try body(req)
            let params = try XCTUnwrap(b["req_params"] as? [String: Any])
            XCTAssertEqual(params["speaker"] as? String, speaker)
            XCTAssertEqual(params["text"] as? String, "hi")
            XCTAssertEqual((params["audio_params"] as? [String: Any])?["format"] as? String, "wav")
            XCTAssertEqual((params["audio_params"] as? [String: Any])?["sample_rate"] as? Int, 24000)
        }
    }

    func testGeminiSpeech() async throws {
        VoiceWireStub.respond(#"{"candidates":[{"content":{"parts":[{"inlineData":{"data":"AQI="}}]}}]}"#)
        let p = GeminiVoiceProvider(providerId: "g", baseURL: "https://generativelanguage.googleapis.com", apiKey: "gk", transport: transport())
        XCTAssertFalse(p.supportsVoiceInput)
        _ = try? await p.synthesize(.init(input: "hi", voice: "Puck"))
        var req = try last()
        XCTAssertEqual(req.url, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-tts:generateContent")
        XCTAssertEqual(req.headers["x-goog-api-key"], "gk")
        let b = try body(req)
        XCTAssertEqual(((b["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: String]]), [["text": "hi"]])
        let config = try XCTUnwrap(b["generationConfig"] as? [String: Any])
        XCTAssertEqual(config["responseModalities"] as? [String], ["AUDIO"])
        let name = ((((config["speechConfig"] as? [String: Any])?["voiceConfig"] as? [String: Any])?["prebuiltVoiceConfig"]) as? [String: String])?["voiceName"]
        XCTAssertEqual(name, "Puck")
        _ = try? await p.synthesize(.init(input: "hi", voice: "alloy"))
        req = try last()
        XCTAssertTrue(String(decoding: req.body, as: UTF8.self).contains("\"Kore\""), "unknown voice → Kore")
    }

    func testElevenLabsAndDeepgramAndAzure() async throws {
        VoiceWireStub.respond(bytes: Data([1]))
        let el = ElevenLabsVoiceProvider(providerId: "e", baseURL: "https://api.elevenlabs.io", apiKey: "ek", transport: transport())
        _ = try await el.synthesize(.init(input: "hi"))
        var req = try last()
        XCTAssertEqual(req.url, "https://api.elevenlabs.io/v1/text-to-speech/21m00Tcm4TlvDq8ikWAM")
        XCTAssertEqual(req.headers["xi-api-key"], "ek")
        XCTAssertEqual(req.headers["Accept"], "audio/mpeg")
        var b = try body(req)
        XCTAssertEqual(b["model_id"] as? String, "eleven_multilingual_v2")
        XCTAssertEqual(b["voice_settings"] as? [String: Double], ["stability": 0.5, "similarity_boost": 0.75])
        _ = try await el.synthesize(.init(input: "hi", model: "pNInz6obpgDQGcFmaJgB", voice: "other"))
        XCTAssertEqual(try last().url, "https://api.elevenlabs.io/v1/text-to-speech/pNInz6obpgDQGcFmaJgB")

        VoiceWireStub.respond(#"{"results":{"channels":[{"alternatives":[{"transcript":"dg"}]}]}}"#)
        let dg = DeepgramVoiceProvider(providerId: "d", baseURL: "https://api.deepgram.com", apiKey: "dk", transport: transport())
        let r = try await dg.transcribe(.init(audioData: wav, language: "en-US"))
        XCTAssertEqual(r.text, "dg")
        req = try last()
        XCTAssertEqual(req.url, "https://api.deepgram.com/v1/listen?model=nova-2&smart_format=true&language=en-US")
        XCTAssertEqual(req.headers["Authorization"], "Token dk")
        XCTAssertEqual(req.headers["Content-Type"], "audio/wav")
        XCTAssertEqual(req.body, wav)
        VoiceWireStub.respond(bytes: Data([1]))
        _ = try await dg.synthesize(.init(input: "hi"))
        req = try last()
        XCTAssertEqual(req.url, "https://api.deepgram.com/v1/speak?model=aura-asteria-en")
        XCTAssertEqual(try body(req) as? [String: String], ["text": "hi"])

        let az = AzureTTSVoiceProvider(providerId: "a", baseURL: "https://eastasia.tts.speech.microsoft.com", apiKey: "ak", transport: transport())
        _ = try await az.synthesize(.init(input: "a<b & c>", voice: "ja-JP-NanamiNeural"))
        req = try last()
        XCTAssertEqual(req.url, "https://eastasia.tts.speech.microsoft.com/cognitiveservices/v1")
        XCTAssertEqual(req.headers["Ocp-Apim-Subscription-Key"], "ak")
        XCTAssertEqual(req.headers["Content-Type"], "application/ssml+xml")
        XCTAssertEqual(req.headers["X-Microsoft-OutputFormat"], "audio-24khz-48kbitrate-mono-mp3")
        XCTAssertEqual(String(decoding: req.body, as: UTF8.self),
                       #"<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="ja-JP"><voice name="ja-JP-NanamiNeural">a&lt;b &amp; c&gt;</voice></speak>"#)
        _ = try await az.synthesize(.init(input: "x"))
        XCTAssertTrue(String(decoding: try last().body, as: UTF8.self).contains(#"xml:lang="zh-CN"><voice name="zh-CN-XiaoxiaoNeural">"#))
        b = [:]
        _ = b
    }

    func testMimoRecognizeAndSpeech() async throws {
        VoiceWireStub.respond(#"{"choices":[{"message":{"content":"米"}}]}"#)
        let p = MimoVoiceProvider(providerId: "m", baseURL: "https://api.xiaomimimo.com/v1", apiKey: "k", transport: transport())
        _ = try? await p.transcribe(.init(audioData: wav, language: "zh-CN"))
        var req = try last()
        XCTAssertEqual(req.url, "https://api.xiaomimimo.com/v1/chat/completions")
        var b = try body(req)
        XCTAssertEqual(b["model"] as? String, "mimo-v2.5-asr")
        XCTAssertEqual(b["asr_options"] as? [String: String], ["language": "zh"])

        VoiceWireStub.respond(#"{"choices":[{"message":{"audio":{"data":"AQI="}}}]}"#)
        _ = try? await p.synthesize(.init(input: "读这个", model: "冰糖"))
        req = try last()
        b = try body(req)
        XCTAssertEqual(b["model"] as? String, "mimo-v2.5-tts")
        XCTAssertEqual(b["audio"] as? [String: String], ["format": "wav", "voice": "冰糖"])
        let messages = try XCTUnwrap(b["messages"] as? [[String: String]])
        XCTAssertEqual(messages, [["role": "user", "content": ""], ["role": "assistant", "content": "读这个"]])
        _ = try? await p.synthesize(.init(input: "x", model: "mimo-v2.5-tts-voicedesign", voice: "ignored"))
        b = try body(try last())
        XCTAssertEqual(b["model"] as? String, "mimo-v2.5-tts-voicedesign")
        XCTAssertEqual(b["audio"] as? [String: String], ["format": "wav"])
    }

    func testOpenRouterRouting() async throws {
        XCTAssertTrue(OpenRouterVoiceProvider.isDedicatedTranscriptionModel("openai/whisper-1"))
        XCTAssertTrue(OpenRouterVoiceProvider.isDedicatedTranscriptionModel("x/gpt-4o-transcribe"))
        XCTAssertTrue(OpenRouterVoiceProvider.isDedicatedTranscriptionModel("deepgram/nova-3"))
        XCTAssertFalse(OpenRouterVoiceProvider.isDedicatedTranscriptionModel("openai/gpt-4o-audio-preview"))

        VoiceWireStub.respond("data: {\"choices\":[{\"delta\":{\"audio\":{\"data\":\"AQI=\"}}}]}\n\ndata: [DONE]\n\n")
        let p = OpenRouterVoiceProvider(providerId: "o", baseURL: "https://openrouter.ai/api", apiKey: "k", transport: transport())
        _ = try? await p.synthesize(.init(input: "hi", model: "openai/gpt-4o-audio-preview", voice: "NOVA"))
        let req = try last()
        XCTAssertEqual(req.url, "https://openrouter.ai/api/v1/chat/completions")
        let b = try body(req)
        XCTAssertEqual(b["stream"] as? Bool, true)
        XCTAssertEqual(b["modalities"] as? [String], ["text", "audio"])
        XCTAssertEqual(b["audio"] as? [String: String], ["voice": "nova", "format": "pcm16"])
        _ = try? await p.synthesize(.init(input: "hi", model: "openai/gpt-4o-audio-preview", voice: "robot"))
        XCTAssertEqual((try body(try last()))["audio"] as? [String: String], ["voice": "alloy", "format": "pcm16"])
    }

    // MARK: Xunfei signed URL (§3.4.1)

    func testXunfeiSignedRecognitionURL() throws {
        let p = XunfeiVoiceProvider(providerId: "x", appId: "app", apiKey: "key", apiSecret: "secret")
        let req = try p.buildVoiceInputRequest(.init(audioData: wav, language: "zh-CN"))
        XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
        let url = try XCTUnwrap(req.url?.absoluteString)
        XCTAssertTrue(url.hasPrefix("https://iat-api.xfyun.cn/v2/iat?authorization="), url)
        let comps = try XCTUnwrap(URLComponents(string: url))
        XCTAssertEqual(comps.queryItems?.map(\.name), ["authorization", "date", "host"])
        let date = try XCTUnwrap(comps.queryItems?[1].value)
        XCTAssertEqual(comps.queryItems?[2].value, "iat-api.xfyun.cn")
        // The date is today's wall clock in RFC-1123 GMT form.
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        let parsed = try XCTUnwrap(f.date(from: date), date)
        XCTAssertLessThan(abs(parsed.timeIntervalSinceNow), 30)
        XCTAssertTrue(date.hasSuffix(" GMT"))
        // The authorization decodes to the documented string with an independently computed signature.
        let origin = "host: iat-api.xfyun.cn\ndate: \(date)\nGET /v2/iat HTTP/1.1"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(origin.utf8), using: SymmetricKey(data: Data("secret".utf8)))
        let signature = Data(mac).base64EncodedString()
        let auth = try XCTUnwrap(comps.queryItems?[0].value)
        XCTAssertEqual(String(decoding: try XCTUnwrap(Data(base64Encoded: auth)), as: UTF8.self),
                       "api_key=\"key\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"\(signature)\"")
        // Body: language passed through as given (R6e), 16 kHz raw declared.
        let b = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any])
        XCTAssertEqual(b["header"] as? [String: AnyHashable], ["app_id": "app", "status": 3])
        let iat = try XCTUnwrap((b["parameter"] as? [String: Any])?["iat"] as? [String: Any])
        XCTAssertEqual(iat["language"] as? String, "zh-CN")
        XCTAssertEqual(iat["domain"] as? String, "iat")
        XCTAssertEqual(iat["accent"] as? String, "mandarin")
        let audio = try XCTUnwrap((b["payload"] as? [String: Any])?["audio"] as? [String: Any])
        XCTAssertEqual(audio["sample_rate"] as? Int, 16000)
        XCTAssertEqual(audio["encoding"] as? String, "raw")
        XCTAssertEqual(audio["audio"] as? String, wav.base64EncodedString())
        let defaultLang = try p.buildVoiceInputRequest(.init(audioData: wav))
        let db = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(defaultLang.httpBody)) as? [String: Any])
        XCTAssertEqual(((db["parameter"] as? [String: Any])?["iat"] as? [String: Any])?["language"] as? String, "zh_cn")
    }

    func testXunfeiShouldSendXunfeiLanguageCode() throws {
        let p = XunfeiVoiceProvider(providerId: "x", appId: "app", apiKey: "key", apiSecret: "secret")
        let req = try p.buildVoiceInputRequest(.init(audioData: wav, language: "zh-CN"))
        let b = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any])
        XCTExpectFailure("R6e: Xunfei receives the raw tag `zh-CN`; its API expects `zh_cn`")
        XCTAssertEqual(((b["parameter"] as? [String: Any])?["iat"] as? [String: Any])?["language"] as? String, "zh_cn")
    }

    // MARK: Errors and status mapping

    func testStatusMappingAndErrorText() async throws {
        let p = VoiceProvider(providerId: "p", baseURL: "https://x.example", apiKey: "k", transport: transport())
        VoiceWireStub.respond(#"{"error":"bad"}"#, status: 401)
        do { _ = try await p.synthesize(.init(input: "x")); XCTFail() } catch VoiceProviderError.authError {}
        VoiceWireStub.respond(#"{"error":{"message":"quota"}}"#, status: 429)
        do { _ = try await p.synthesize(.init(input: "x")); XCTFail() } catch {
            XCTAssertEqual(error.localizedDescription, "Request failed (HTTP 429): quota")
        }
        XCTAssertEqual(VoiceProviderError.httpError(404, nil).localizedDescription,
                       "Request failed (HTTP 404) — check the provider's Base URL and model name")
        XCTAssertEqual(VoiceProviderError.httpError(500, Data("short text".utf8)).localizedDescription,
                       "Request failed (HTTP 500): short text")
        XCTAssertEqual(VoiceProviderError.httpError(502, Data(String(repeating: "x", count: 300).utf8)).localizedDescription,
                       "Request failed (HTTP 502)")
        XCTAssertEqual(VoiceProviderError.httpError(400, Data(#"{"message":"m"}"#.utf8)).localizedDescription,
                       "Request failed (HTTP 400): m")
    }
}

/// A `URLProtocol` stub that records requests and answers with canned bytes.
final class VoiceWireStub: URLProtocol, @unchecked Sendable {
    struct Captured { let url: String; let method: String; let headers: [String: String]; let body: Data }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [Captured] = []
    nonisolated(unsafe) private static var answer: (Data, Int) = (Data(), 200)

    static func reset() { lock.lock(); log = []; answer = (Data(), 200); lock.unlock() }
    static func respond(_ text: String, status: Int = 200) { respond(bytes: Data(text.utf8), status: status) }
    static func respond(bytes: Data, status: Int = 200) { lock.lock(); answer = (bytes, status); lock.unlock() }
    static func captured() -> [Captured] { lock.lock(); defer { lock.unlock() }; return log }

    static func transport() -> VoiceRequestTransport {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VoiceWireStub.self]
        let session = URLSession(configuration: config)
        return VoiceRequestTransport(
            data: { try await session.data(for: $0) },
            lines: { request, consume in
                let (data, response) = try await session.data(for: request)
                try VoiceRequestTransport.validate(response, body: data)
                for line in String(decoding: data, as: UTF8.self).components(separatedBy: "\n") {
                    if !consume(line) { break }
                }
            })
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 65536)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
            stream.close()
        }
        Self.lock.lock()
        Self.log.append(Captured(url: request.url?.absoluteString ?? "", method: request.httpMethod ?? "",
                                 headers: request.allHTTPHeaderFields ?? [:], body: body))
        let (data, status) = Self.answer
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
