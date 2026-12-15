import Foundation
import XCTest
@testable import Senko

final class CloudVoiceCodecTests: XCTestCase {
    private let binary = Data([0, 255, 13, 10, 128])

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testMultipartPreservesBoundaryFieldOrderAndBinary() {
        let provider = VoiceProvider(providerId: "local", baseURL: "https://voice.invalid/v1")
        let request = VoiceInputRequest(audioData: binary, model: "asr", language: "zh-Hans-CN", responseFormat: .srt, prompt: "Senko café")
        var expected = Data("--fixed\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        expected.append(binary)
        expected.append(Data("\r\n--fixed\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nasr\r\n--fixed\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\nzh\r\n--fixed\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\nsrt\r\n--fixed\r\nContent-Disposition: form-data; name=\"prompt\"\r\n\r\nSenko café\r\n--fixed--\r\n".utf8))
        XCTAssertEqual(provider.buildMultipartBody(request, boundary: "fixed"), expected)
    }

    func testBaseRequestDefaultsAndVersionDeduplication() throws {
        for version in ["v1", "v2", "v3"] {
            let provider = VoiceProvider(providerId: "local", baseURL: "https://voice.invalid/\(version)/", apiKey: "fixture")
            XCTAssertEqual(provider.composedURLString(path: "/\(version)/audio"), "https://voice.invalid/\(version)/audio")
        }
        let provider = VoiceProvider(providerId: "local", baseURL: "https://voice.invalid/v1", apiKey: "fixture")
        let request = try provider.buildVoiceOutputRequest(.init(input: "hello", speed: 1.25))
        XCTAssertEqual(request.url?.absoluteString, "https://voice.invalid/v1/audio/speech")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        let body = try json(request)
        XCTAssertEqual(body["model"] as? String, "tts-1")
        XCTAssertEqual(body["voice"] as? String, "alloy")
        XCTAssertEqual(body["speed"] as? Double, 1.25)
        XCTAssertEqual(body["response_format"] as? String, "mp3")
    }

    func testASRJSONAndRawTextFallback() throws {
        let provider = VoiceProvider(providerId: "local", baseURL: "https://voice.invalid")
        let input = VoiceInputRequest(audioData: binary)
        let result = try provider.parseVoiceInputResponse(Data(#"{"text":"hi","duration":1.5,"language":"en"}"#.utf8), request: input)
        XCTAssertEqual(result.text, "hi")
        XCTAssertEqual(result.duration, 1.5)
        XCTAssertEqual(result.language, "en")
        XCTAssertEqual(try provider.parseVoiceInputResponse(Data(" raw\n".utf8), request: input).text, " raw\n")
        XCTAssertThrowsError(try provider.parseVoiceInputResponse(Data(), request: input))
        XCTAssertThrowsError(try provider.parseVoiceInputResponse(Data([255]), request: input))
    }

    func testISOPrimaryLanguageAndEmptyTag() {
        XCTAssertEqual(VoiceProvider.iso639_1(from: " en-US "), "en")
        XCTAssertEqual(VoiceProvider.iso639_1(from: "zh-Hans-CN"), "zh")
        XCTAssertNil(VoiceProvider.iso639_1(from: "  "))
    }

    func testChatASRPrecedesUnsupportedInputGuard() async throws {
        let provider = RecordingBaseProvider(providerId: "local", baseURL: "https://voice.invalid/v1")
        provider.response = Data(#"{"choices":[{"message":{"content":"  words\n"}}]}"#.utf8)
        let model = LLMModel(id: "gpt-audio-mini", displayName: "Audio", provider: "OpenAI")
        let result = try await provider.transcribe(.init(audioData: binary, model: model.id, language: "fr-CA", resolvedModel: model))
        XCTAssertEqual(result.text, "words")
        XCTAssertEqual(provider.requests.first?.url?.path, "/v1/chat/completions")
        let body = try json(XCTUnwrap(provider.requests.first))
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertTrue((messages[0]["content"] as? String)?.contains("Language hint: fr.") == true)
    }

    func testMiniMaxNormalizesChatHostAndSeparatesModelFromVoice() throws {
        for suffix in ["/anthropic", "/anthropic/v1/", "/v1", "///"] {
            let provider = MiniMaxVoiceProvider(providerId: "local", baseURL: "https://api.minimax.io\(suffix)", apiKey: "fixture")
            let request = try provider.buildVoiceOutputRequest(.init(input: "hi", model: "speech-2.8-hd", voice: "speech-2.8-hd", speed: 0.75, responseFormat: .wav))
            XCTAssertEqual(request.url?.absoluteString, "https://api.minimax.io/v1/t2a_v2")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            let body = try json(request)
            let voice = try XCTUnwrap(body["voice_setting"] as? [String: Any])
            XCTAssertEqual(voice["voice_id"] as? String, "female-shaonv")
            XCTAssertEqual(voice["speed"] as? Int, 75)
            XCTAssertEqual((body["audio_setting"] as? [String: Any])?["format"] as? String, "wav")
        }
    }

    func testDoubaoSpeakerResourceRulesAndAuth() throws {
        let provider = DoubaoVoiceProvider(providerId: "local", apiKey: "fixture")
        for (model, expectedSpeaker, resource) in [("seed-tts-2.0", "zh_female_cancan_uranus_bigtts", "seed-tts-2.0"), ("saturn_voice", "saturn_voice", "seed-tts-2.0"), ("old_voice", "old_voice", "seed-tts-1.0")] {
            let request = try provider.buildVoiceOutputRequest(.init(input: "hi", model: model, voice: "ignored", responseFormat: .opus))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Key"), "fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Resource-Id"), resource)
            let params = try XCTUnwrap(try json(request)["req_params"] as? [String: Any])
            XCTAssertEqual(params["speaker"] as? String, expectedSpeaker)
            XCTAssertEqual((params["audio_params"] as? [String: Any])?["format"] as? String, "mp3")
        }
    }

    func testDoubaoASRMillisecondsAndRequestHeaders() throws {
        let provider = DoubaoVoiceProvider(providerId: "local", apiKey: "fixture")
        let input = VoiceInputRequest(audioData: binary, language: "zh-CN")
        let request = try provider.buildVoiceInputRequest(input)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Resource-Id"), "volc.bigasr.auc_turbo")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Sequence"), "-1")
        XCTAssertNotNil(UUID(uuidString: request.value(forHTTPHeaderField: "X-Api-Request-Id") ?? ""))
        XCTAssertEqual((try json(request)["audio"] as? [String: Any])?["data"] as? String, binary.base64EncodedString())
        let result = try provider.parseVoiceInputResponse(Data(#"{"result":{"text":"你好"},"audio_info":{"duration":1250}}"#.utf8), request: input)
        XCTAssertEqual(result.text, "你好")
        XCTAssertEqual(result.language, "zh-CN")
        XCTAssertEqual(result.duration, 1.25)
    }

    func testDeepgramRawASRAndFirstAlternative() throws {
        let provider = DeepgramVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", apiKey: "fixture")
        let input = VoiceInputRequest(audioData: binary, model: "", language: "en-US")
        let request = try provider.buildVoiceInputRequest(input)
        XCTAssertEqual(request.url?.absoluteString, "https://voice.invalid/v1/listen?model=nova-2&smart_format=true&language=en-US")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token fixture")
        XCTAssertEqual(request.httpBody, binary)
        let data = Data(#"{"results":{"channels":[{"alternatives":[{"transcript":"first"},{"transcript":"second"}]}]}}"#.utf8)
        XCTAssertEqual(try provider.parseVoiceInputResponse(data, request: input).text, "first")
        XCTAssertThrowsError(try provider.parseVoiceInputResponse(Data(#"{"results":{"channels":[{},1]}}"#.utf8), request: input))
    }

    func testAzureSSMLEscapesTextAndRetainsVoiceLocale() throws {
        let provider = AzureTTSVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", apiKey: "fixture")
        let request = try provider.buildVoiceOutputRequest(.init(input: "A & <B> café", voice: "en-GB-SoniaNeural"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key"), "fixture")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/ssml+xml")
        XCTAssertEqual(String(data: try XCTUnwrap(request.httpBody), encoding: .utf8), "<speak version=\"1.0\" xmlns=\"http://www.w3.org/2001/10/synthesis\" xml:lang=\"en-GB\"><voice name=\"en-GB-SoniaNeural\">A &amp; &lt;B&gt; café</voice></speak>")
    }

    func testWAVBytesAreMonoLittleEndianPCM16() {
        let expected = Data([82,73,70,70,40,0,0,0,87,65,86,69,102,109,116,32,16,0,0,0,1,0,1,0,192,93,0,0,128,187,0,0,2,0,16,0,100,97,116,97,4,0,0,0,0,128,255,127])
        XCTAssertEqual(OpenRouterVoiceProvider.wrapPCM16InWAV(Data([0,128,255,127]), sampleRate: 24000), expected)
    }

    func testOpenRouterDedicatedASRRules() {
        for id in ["openai/whisper-1", "openai/gpt-4o-mini-transcribe", "deepgram/nova-3"] {
            XCTAssertTrue(OpenRouterVoiceProvider.isDedicatedTranscriptionModel(id))
        }
        for id in ["amazon/nova-2-lite-v1", "google/gemini-3.6-flash", "openai/gpt-audio-mini"] {
            XCTAssertFalse(OpenRouterVoiceProvider.isDedicatedTranscriptionModel(id))
        }
    }

    func testGeminiRequestDefaultsAndHeaderAuth() throws {
        let provider = GeminiVoiceProvider(providerId: "local", baseURL: "https://voice.invalid/v1beta", apiKey: "fixture")
        let request = try provider.buildVoiceOutputRequest(.init(input: "hi", voice: "alloy"))
        XCTAssertEqual(request.url?.absoluteString, "https://voice.invalid/v1beta/models/gemini-2.5-flash-preview-tts:generateContent")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "fixture")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body = try json(request)
        let config = try XCTUnwrap(body["generationConfig"] as? [String: Any])
        XCTAssertEqual(config["responseModalities"] as? [String], ["AUDIO"])
        let speech = config["speechConfig"] as? [String: Any]
        let voice = speech?["voiceConfig"] as? [String: Any]
        XCTAssertEqual((voice?["prebuiltVoiceConfig"] as? [String: Any])?["voiceName"] as? String, "Kore")
    }
}

private final class RecordingBaseProvider: VoiceProvider {
    var requests: [URLRequest] = []
    var response = Data()
    override var supportsVoiceInput: Bool { false }
    override func executeRequest(_ request: URLRequest) async throws -> Data {
        requests.append(request)
        return response
    }
}

extension CloudVoiceCodecTests {
    func testMiniMaxEntryUsesHexBeforeBase64AndLegacyFallback() async throws {
        let fixture = VoiceFixture()
        let provider = MiniMaxVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", transport: fixture.transport)
        for (raw, expected) in [(#"{"data":{"audio":"deadBEEF"},"audio":{"audio":"aGk="}}"#, Data([222,173,190,239])), (#"{"data":{"audio":"aGk="}}"#, Data("hi".utf8)), (#"{"audio":{"audio":"aGk="}}"#, Data("hi".utf8))] {
            fixture.body = Data(raw.utf8)
            let audio = try await provider.synthesize(.init(input: "hello"))
            XCTAssertEqual(audio, expected)
        }
        XCTAssertEqual(fixture.requests.count, 3)
    }

    func testMiniMaxRejectsInvalidPrimaryAudioBeforeLegacyFallback() async {
        let fixture = VoiceFixture(body: #"{"data":{"audio":"not-valid!"},"audio":{"audio":"aGk="}}"#)
        let provider = MiniMaxVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", transport: fixture.transport)
        do {
            _ = try await provider.synthesize(.init(input: "hello"))
            XCTFail("Invalid primary audio must not select legacy audio")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("neither hex nor base64"))
        }
    }

    func testMiniMaxStatusErrorPrecedesDecodableAudio() async {
        let fixture = VoiceFixture(body: #"{"base_resp":{"status_code":1008,"status_msg":"balance"},"data":{"audio":"deadbeef"}}"#)
        let provider = MiniMaxVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", transport: fixture.transport)
        do {
            _ = try await provider.synthesize(.init(input: "hi"))
            XCTFail("Nonzero status must fail")
        } catch { XCTAssertTrue(error.localizedDescription.contains("MiniMax TTS error [1008]: balance")) }
    }

    func testDoubaoEntrySkipsMalformedAndNonzeroFrames() async throws {
        let fixture = VoiceFixture(body: "garbage\n{\"code\":1,\"data\":\"eA==\"}\n{\"code\":0,\"data\":\"AAE=\"}\n{\"code\":0,\"data\":\"!\"}\n{\"code\":0,\"data\":\"Av8=\"}\n")
        let provider = DoubaoVoiceProvider(providerId: "local", apiKey: "fixture", transport: fixture.transport)
        let result = try await provider.synthesize(.init(input: "hi"))
        XCTAssertEqual(result, Data([0,1,2,255]))
        XCTAssertEqual(fixture.requests.first?.url?.path, "/api/v3/tts/unidirectional")
    }

    func testDoubaoNoAudioNamesTheSizeNotTheBody() {
        let raw = String(repeating: "x", count: 600)
        XCTAssertThrowsError(try CloudVoiceCodec.doubaoSpeech(Data(raw.utf8))) { error in
            XCTAssertFalse(error.localizedDescription.contains("xxx"))
            XCTAssertTrue(error.localizedDescription.contains("600 bytes"), error.localizedDescription)
        }
    }

    func testGeminiSelectsFirstValidInlineAudioOnlyInFirstCandidate() async throws {
        let fixture = VoiceFixture(body: #"{"candidates":[{"content":{"parts":[{"text":"note"},{"inlineData":{"data":"!"}},{"inlineData":{"data":"AP8=","mimeType":"audio/L16;rate=16000;channels=1"}},{"inlineData":{"data":"eA=="}}]}},{"content":{"parts":[{"inlineData":{"data":"eQ=="}}]}}]}"#)
        let provider = GeminiVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", transport: fixture.transport)
        let audio = try await provider.synthesize(.init(input: "hello"))
        XCTAssertEqual(audio.suffix(2), Data([0,255]))
        XCTAssertEqual(Array(audio[24..<32]), [128,62,0,0,0,125,0,0])
        fixture.body = Data(#"{"candidates":[{"content":{"parts":[]}},{"content":{"parts":[{"inlineData":{"data":"eQ=="}}]}}]}"#.utf8)
        do { _ = try await provider.synthesize(.init(input: "hi")); XCTFail("Must not use second candidate") }
        catch { XCTAssertTrue(error.localizedDescription.contains("No audio in Gemini")) }
    }

    func testGeminiStrictPartsWAVPassthroughAndDefaultRate() throws {
        XCTAssertThrowsError(try CloudVoiceCodec.geminiSpeech(Data(#"{"candidates":[{"content":{"parts":[{"inlineData":{"data":"eA=="}},1]}}]}"#.utf8)))
        let wav = try CloudVoiceCodec.geminiSpeech(Data(#"{"candidates":[{"content":{"parts":[{"inlineData":{"data":"UklGRg==","mimeType":"audio/X-WAV"}}]}}]}"#.utf8))
        XCTAssertEqual(wav, Data("RIFF".utf8))
        for mime in ["audio/L16", "audio/L16;rate=oops", "audio/L16;RATE=16000"] {
            let fixture: [String: Any] = ["candidates": [["content": ["parts": [["inlineData": ["data": "AAE=", "mimeType": mime]]]]]]]
            let audio = try CloudVoiceCodec.geminiSpeech(JSONSerialization.data(withJSONObject: fixture))
            XCTAssertEqual(Array(audio[24..<28]), [192,93,0,0])
        }
    }

    func testMimoEntrySeparatesVoiceCatalogIDsAndOmitsVoiceForDesign() async throws {
        let fixture = VoiceFixture(body: #"{"choices":[{"message":{"audio":{"data":"AAH/"}}}]}"#)
        let provider = MimoVoiceProvider(providerId: "local", baseURL: "https://voice.invalid/v1", apiKey: "fixture", transport: fixture.transport)
        for (model, requestedVoice, expectedModel, expectedVoice) in [("custom-speaker", "ignored", "mimo-v2.5-tts", "custom-speaker" as String?), ("mimo-v2.5-tts", "named", "mimo-v2.5-tts", "named"), ("mimo-v2.5-tts-voicedesign", "ignored", "mimo-v2.5-tts-voicedesign", nil)] {
            let result = try await provider.synthesize(.init(input: "hello", model: model, voice: requestedVoice))
            XCTAssertEqual(result, Data([0,1,255]))
            let request = try XCTUnwrap(fixture.requests.last)
            XCTAssertEqual(request.url?.path, "/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            let body = try json(request)
            XCTAssertEqual(body["model"] as? String, expectedModel)
            XCTAssertEqual((body["audio"] as? [String: Any])?["voice"] as? String, expectedVoice)
            XCTAssertEqual((body["audio"] as? [String: Any])?["format"] as? String, "wav")
        }
    }

    func testMimoASREntryUsesLanguageAndUsageSeconds() async throws {
        let fixture = VoiceFixture(body: #"{"choices":[{"message":{"content":" words "}}],"usage":{"seconds":2.5}}"#)
        let provider = MimoVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", transport: fixture.transport)
        let result = try await provider.transcribe(.init(audioData: binary, language: "en-GB"))
        XCTAssertEqual(result.text, " words ")
        XCTAssertEqual(result.duration, 2.5)
        XCTAssertNil(result.language)
        let body = try json(XCTUnwrap(fixture.requests.last))
        XCTAssertEqual(body["model"] as? String, "mimo-v2.5-asr")
        XCTAssertEqual((body["asr_options"] as? [String: Any])?["language"] as? String, "en")
    }

    func testMimoStrictChoicesAndFirstMessage() {
        for raw in [#"{"choices":[{"message":{"audio":{"data":"eA=="}}},1]}"#, #"{"choices":[{"message":{}},{"message":{"audio":{"data":"eA=="}}}]}"#, #"{"choices":[{"message":{"audio":{"data":"!"}}}]}"#] {
            XCTAssertThrowsError(try CloudVoiceCodec.mimoSpeech(Data(raw.utf8)))
        }
    }

    func testElevenLabsEntryDefaultsAndVoiceIDPriority() async throws {
        let fixture = VoiceFixture()
        fixture.body = binary
        let provider = ElevenLabsVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", apiKey: "fixture", transport: fixture.transport)
        for (model, voice, expected) in [(nil, nil, "21m00Tcm4TlvDq8ikWAM"), ("", "named", "named"), ("catalog", "ignored", "catalog")] as [(String?, String?, String)] {
            let result = try await provider.synthesize(.init(input: "hi", model: model, voice: voice))
            XCTAssertEqual(result, binary)
            let request = try XCTUnwrap(fixture.requests.last)
            XCTAssertEqual(request.url?.path, "/v1/text-to-speech/\(expected)")
            XCTAssertEqual(request.value(forHTTPHeaderField: "xi-api-key"), "fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "audio/mpeg")
            XCTAssertEqual(try json(request)["model_id"] as? String, "eleven_multilingual_v2")
        }
    }

    func testDeepgramSynthesisEntryDefaultsAndAuth() async throws {
        let fixture = VoiceFixture()
        fixture.body = binary
        let provider = DeepgramVoiceProvider(providerId: "local", baseURL: "https://voice.invalid/v1", apiKey: "fixture", transport: fixture.transport)
        let result = try await provider.synthesize(.init(input: "hello", model: ""))
        XCTAssertEqual(result, binary)
        let request = try XCTUnwrap(fixture.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://voice.invalid/v1/speak?model=aura-asteria-en")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token fixture")
        XCTAssertEqual(try json(request)["text"] as? String, "hello")
    }

    func testOpenRouterEntryStreamsAllChoicesAndStopsAtDONE() async throws {
        let fixture = VoiceFixture()
        fixture.lines = [":comment", "data:garbage", #"data:{"choices":[{"delta":{"audio":{"data":"AAE=","transcript":"one"}}},{"delta":{"audio":{"data":"Av8=","transcript":"two"}}}]}"#, "data: \t[DONE] ", #"data:{"choices":[{"delta":{"audio":{"data":"eA=="}}}]}"#]
        let provider = OpenRouterVoiceProvider(providerId: "local", baseURL: "https://voice.invalid/api/v1", apiKey: "fixture", transport: fixture.transport)
        let result = try await provider.synthesize(.init(input: "hi", model: "openai/gpt-audio", voice: "openai/gpt-audio"))
        XCTAssertEqual(result.count, 48)
        XCTAssertEqual(result.suffix(4), Data([0,1,2,255]))
        XCTAssertEqual(fixture.consumedLines, 4)
        let request = try XCTUnwrap(fixture.requests.first)
        XCTAssertEqual(request.url?.path, "/api/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        let body = try json(request)
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["modalities"] as? [String], ["text", "audio"])
        XCTAssertEqual((body["audio"] as? [String: Any])?["voice"] as? String, "alloy")
        XCTAssertEqual((body["audio"] as? [String: Any])?["format"] as? String, "pcm16")
    }

    func testOpenRouterTranscriptConcatenatesAndTruncatesAt80Characters() {
        var stream = OpenRouterAudioStream()
        let first = String(repeating: "a", count: 50)
        let second = String(repeating: "b", count: 50)
        let payload: [String: Any] = ["choices": [["delta": ["audio": ["transcript": first]]], ["delta": ["audio": ["transcript": second]]]]]
        let line = "data:" + String(data: try! JSONSerialization.data(withJSONObject: payload), encoding: .utf8)!
        XCTAssertTrue(stream.consume(line))
        XCTAssertEqual(stream.transcript, first + second)
        XCTAssertThrowsError(try stream.finish(model: "fixture")) { error in
            XCTAssertTrue(error.localizedDescription.contains(first + String(repeating: "b", count: 30)))
            XCTAssertFalse(error.localizedDescription.contains(String(repeating: "b", count: 31)))
        }
    }

    func testOpenRouterStrictChoicesSkipsWholeMixedArrayAndInvalidBase64() throws {
        var stream = OpenRouterAudioStream()
        XCTAssertTrue(stream.consume(#"data:{"choices":[{"delta":{"audio":{"data":"eA=="}}},3]}"#))
        XCTAssertTrue(stream.consume(#"data:{"choices":[{"delta":{"audio":{"data":"!","transcript":"heard"}}}]}"#))
        XCTAssertEqual(stream.transcript, "heard")
        XCTAssertThrowsError(try stream.finish(model: "fixture"))
        XCTAssertTrue(stream.consume(#"data:{"choices":[{"delta":{"audio":{"data":"AAE="}}}]}"#))
        XCTAssertFalse(stream.consume("data:[DONE]"))
        XCTAssertFalse(stream.consume(#"data:{"choices":[{"delta":{"audio":{"data":"eA=="}}}]}"#))
        XCTAssertEqual(try stream.finish(model: "fixture").suffix(2), Data([0,1]))
    }

    func testOpenRouterUnknownOutputUsesInheritedEndpointAndKnownVoiceLowercases() async throws {
        let fixture = VoiceFixture()
        fixture.body = binary
        let provider = OpenRouterVoiceProvider(providerId: "local", baseURL: "https://voice.invalid", transport: fixture.transport)
        let result = try await provider.synthesize(.init(input: "hi", model: "fish-audio/model"))
        XCTAssertEqual(result, binary)
        XCTAssertEqual(fixture.requests.last?.url?.path, "/v1/audio/speech")
        fixture.lines = [#"data:{"choices":[{"delta":{"audio":{"data":"AAE="}}}]}"#]
        _ = try await provider.synthesize(.init(input: "hi", model: "openai/gpt-audio", voice: "CoRaL"))
        XCTAssertEqual((try json(XCTUnwrap(fixture.requests.last))["audio"] as? [String: Any])?["voice"] as? String, "coral")
    }

    func testTransportHTTPStatusAndNonHTTPFailures() async {
        let fixture = VoiceFixture(body: #"{"message":"fixture failure"}"#)
        let provider = VoiceProvider(providerId: "local", baseURL: "https://voice.invalid", transport: fixture.transport)
        for status in [401, 403, 429] {
            fixture.status = status
            do { _ = try await provider.synthesize(.init(input: "hi")); XCTFail("HTTP failure expected") }
            catch let error as Senko.VoiceProviderError {
                switch error {
                case .authError: XCTAssertTrue([401,403].contains(status))
                case .httpError(let code, let body): XCTAssertEqual(code, 429); XCTAssertEqual(body, fixture.body)
                default: XCTFail("Wrong HTTP failure: \(error)")
                }
            } catch { XCTFail("Wrong error: \(error)") }
        }
        fixture.nonHTTP = true
        do { _ = try await provider.synthesize(.init(input: "hi")); XCTFail("Non HTTP failure expected") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Non-HTTP response")) }
    }

    func testXunfeiASRDecodesNestedWordsWithoutChangingFraming() throws {
        let provider = XunfeiVoiceProvider(providerId: "local", appId: "app", apiKey: "key", apiSecret: "secret")
        let text = Data(#"{"ws":[{"cw":[{"w":"你"},{"w":"好"}]},{"cw":[{"w":"世界"}]}]}"#.utf8).base64EncodedString()
        let response: [String: Any] = ["header": ["code": 0], "payload": ["result": ["text": text]]]
        let input = VoiceInputRequest(audioData: binary, language: "zh_cn")
        XCTAssertEqual(try provider.parseVoiceInputResponse(JSONSerialization.data(withJSONObject: response), request: input).text, "你好世界")
        let request = try provider.buildVoiceInputRequest(input)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let payload = try json(request)["payload"] as? [String: Any]
        XCTAssertEqual((payload?["audio"] as? [String: Any])?["audio"] as? String, binary.base64EncodedString())
    }
}

private final class VoiceFixture {
    var body: Data
    var status = 200
    var nonHTTP = false
    var requests: [URLRequest] = []
    var lines: [String] = []
    var consumedLines = 0

    init(body: String = "") { self.body = Data(body.utf8) }

    var transport: VoiceRequestTransport {
        VoiceRequestTransport(data: { request in
            self.requests.append(request)
            let response: URLResponse = self.nonHTTP
                ? URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
                : HTTPURLResponse(url: request.url!, statusCode: self.status, httpVersion: nil, headerFields: nil)!
            return (self.body, response)
        }, lines: { request, consume in
            self.requests.append(request)
            for line in self.lines {
                self.consumedLines += 1
                if !consume(line) { break }
            }
        })
    }
}

extension CloudVoiceCodecTests {
    func testASRWrongOptionalTypesFallBackToUnmodifiedJSONText() throws {
        let provider = VoiceProvider(providerId: "local", baseURL: "https://voice.invalid")
        for raw in [#"{"text":"hello","language":42}"#, #"{"text":"hello","duration":"1.5"}"#] {
            let result = try provider.parseVoiceInputResponse(Data(raw.utf8), request: .init(audioData: Data()))
            XCTAssertEqual(result.text, raw)
            XCTAssertNil(result.duration)
            XCTAssertNil(result.language)
        }
    }

    func testMultipartDefaultOmitsAbsentFieldsAndEmptyLanguage() {
        let provider = VoiceProvider(providerId: "local", baseURL: "https://voice.invalid")
        let body = provider.buildMultipartBody(.init(audioData: Data(), language: "  "), boundary: "b")
        XCTAssertEqual(String(data: body, encoding: .utf8), "--b\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n\r\n--b\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nwhisper-1\r\n--b\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\njson\r\n--b--\r\n")
    }

    func testMiniMaxNonHexBase64AndEmptyPrimaryCompatibility() throws {
        XCTAssertEqual(try CloudVoiceCodec.miniMaxSpeech(Data(#"{"data":{"audio":"////"}}"#.utf8)), Data([255,255,255]))
        XCTAssertEqual(try CloudVoiceCodec.miniMaxSpeech(Data(#"{"data":{"audio":""},"audio":{"audio":"eA=="}}"#.utf8)), Data())
        XCTAssertThrowsError(try CloudVoiceCodec.miniMaxSpeech(Data(#"{"data":{"audio":"abc"},"audio":{"audio":"eA=="}}"#.utf8)))
    }

    func testGeminiStrictCandidateArrayAndEmptyValidAudio() throws {
        XCTAssertThrowsError(try CloudVoiceCodec.geminiSpeech(Data(#"{"candidates":[{"content":{"parts":[{"inlineData":{"data":"eA=="}}]}},null]}"#.utf8)))
        let audio = try CloudVoiceCodec.geminiSpeech(Data(#"{"candidates":[{"content":{"parts":[{"inlineData":{"data":""}},{"inlineData":{"data":"eA=="}}]}}]}"#.utf8))
        XCTAssertEqual(audio.count, 44)
        XCTAssertEqual(Array(audio.suffix(4)), [0,0,0,0])
    }

    func testChatASRMalformedChoicesDoNotSilentlyPickValidSubset() throws {
        XCTAssertThrowsError(try CloudVoiceCodec.chatTranscript(Data(#"{"choices":[{"message":{"content":"ok"}},4]}"#.utf8)))
        XCTAssertThrowsError(try CloudVoiceCodec.chatTranscript(Data(#"{"choices":[{"message":{"content":1}}]}"#.utf8)))
        XCTAssertEqual(try CloudVoiceCodec.chatTranscript(Data(#"{"choices":[]}"#.utf8)).text, "")
    }

    func testProviderDefaultsAndCapabilitiesRemainAvailable() throws {
        let groq = GroqVoiceProvider(providerId: "local", baseURL: "https://voice.invalid")
        XCTAssertFalse(groq.supportsVoiceOutput)
        XCTAssertEqual(groq.defaultVoiceInputModel(), "whisper-large-v3-turbo")
        XCTAssertThrowsError(try groq.buildVoiceOutputRequest(.init(input: "hi")))
        let alibaba = AlibabaVoiceProvider(providerId: "local", baseURL: "https://voice.invalid")
        XCTAssertEqual(alibaba.defaultVoiceInputModel(), "paraformer-realtime-v2")
        let aliBody = try json(alibaba.buildVoiceOutputRequest(.init(input: "hi")))
        XCTAssertEqual(aliBody["model"] as? String, "cosyvoice-v2")
        XCTAssertEqual(aliBody["voice"] as? String, "longxiaochun")
        let xai = XAIVoiceProvider(providerId: "local", baseURL: "https://voice.invalid/v1")
        XCTAssertEqual(try xai.buildVoiceInputRequest(.init(audioData: Data())).url?.path, "/v1/stt")
        XCTAssertEqual(xai.defaultVoiceInputModel(), "grok-stt")
    }
}
