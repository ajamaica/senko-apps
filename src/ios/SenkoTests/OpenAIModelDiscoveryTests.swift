import XCTest
import CryptoKit
@testable import Senko

final class OpenAIModelDiscoveryTests: XCTestCase {
    private final class Fixture {
        var data = Data(#"{"data":[]}"#.utf8)
        var status: Int? = 200
        var failure: Error?
        var cached: [LLMModel]?
        var requests: [URLRequest] = []
        var events: [String] = []
        var saved: [[LLMModel]] = []
        var enriched: [[LLMModel]] = []
        var dependencies: ModelDiscoveryDependencies {
            .init(transport: { request in
                self.events.append("transport"); self.requests.append(request)
                if let error = self.failure { throw error }
                let response = self.status.map { HTTPURLResponse(url: request.url!, statusCode: $0, httpVersion: nil, headerFields: nil)! }
                    ?? URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
                return (self.data, response)
            }, cache: .init(load: { key in self.events.append("load:"+key); return self.cached },
                save: { models, key in self.events.append("save:"+key); self.saved.append(models) }),
                enrich: { models in self.events.append("enrich"); self.enriched.append(models); return models.map { var m=$0; m.contextWindow=456; return m } })
        }
        func rows(_ rows: [[String: Any]]) throws { data = try JSONSerialization.data(withJSONObject: ["data": rows], options: [.sortedKeys]) }
    }

    func testCacheHitPrecedesURLValidationAndForceRefreshSkipsLoad() async throws {
        let f = Fixture(); f.cached = []
        let cached = try await OpenAIModelsAPI.fetchModels(apiKey: "", baseURL: "http://[", dependencies: f.dependencies)
        XCTAssertEqual(cached, []); XCTAssertEqual(f.events, ["load:"])
        do { _ = try await OpenAIModelsAPI.fetchModels(apiKey: "", baseURL: "http://[", forceRefresh: true, dependencies: f.dependencies); XCTFail() }
        catch Senko.LLMError.providerError(let message) { XCTAssertEqual(message, "Invalid base URL: http://[") }
        XCTAssertEqual(f.events, ["load:"]); XCTAssertTrue(f.saved.isEmpty)
        f.events = []
        _ = try await OpenAIModelsAPI.fetchModels(apiKey: "", forceRefresh: true, dependencies: f.dependencies)
        XCTAssertEqual(f.events, ["transport", "enrich", "save:"]); XCTAssertEqual(f.saved, [[]])
    }

    func testRequestJoiningHeadersAndEndpointPresenceRules() async throws {
        for (base, append, path) in [("https://relay.test/root/v1///", true, "/root/v1/models"),
                                    ("https://relay.test/root/v1///", false, "/root/v1/models"),
                                    ("https://relay.test/root?x=1#frag", true, "/root/v1/models")] {
            let f = Fixture(); try f.rows([["id":"voice"]])
            let result = try await OpenAIModelsAPI.fetchModels(apiKey: "key", baseURL: base, appendV1Suffix: append, userAgent: "custom-agent", dependencies: f.dependencies)
            XCTAssertEqual(result.map(\.id), ["voice"])
            let request = try XCTUnwrap(f.requests.first)
            XCTAssertEqual(request.url?.path, path); XCTAssertEqual(request.httpMethod, "GET"); XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "custom-agent")
            if base.contains("?") { XCTAssertEqual(request.url?.query, "x=1"); XCTAssertEqual(request.url?.fragment, "frag") }
        }
        let f = Fixture(); try f.rows([["id":"voice"]])
        let official = try await OpenAIModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies)
        XCTAssertTrue(official.isEmpty)
        let explicit = try await OpenAIModelsAPI.fetchModels(apiKey: "k", baseURL: "https://api.openai.com", dependencies: f.dependencies)
        XCTAssertEqual(explicit.map(\.id), ["voice"])
    }

    func testOfficialFilteringRetainsExactPrefixesSuffixesOrderAndDuplicates() async throws {
        let f = Fixture()
        let ids = ["gpt-x", "o1", "o3-mini", "o4-x", "codex-a", "chatgpt-x", "gpt-x-audio", "gpt-x-transcribe", "gpt-x-tts", "gpt-x-embedding", "gpt-x-realtime", "gpt-x-instruct", "gpt-x:ft-a", "GPT-x", "voice", "gpt-x", "gpt-x-audio-preview"]
        try f.rows(ids.map { ["id":$0] })
        let result = try await OpenAIModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies)
        XCTAssertEqual(result.map(\.id), ["gpt-x", "o1", "o3-mini", "o4-x", "codex-a", "chatgpt-x", "gpt-x", "gpt-x-audio-preview"])
        XCTAssertEqual(result.map(\.contextWindow), Array(repeating: 456, count: 8))
        XCTAssertEqual(f.events, ["load:k", "transport", "enrich", "save:k"]); XCTAssertEqual(f.saved, [result])
    }

    func testModalityPrecedenceExplicitEmptyAndVoiceAliases() async throws {
        let f = Fixture()
        try f.rows([
            ["id":"default"], ["id":"empty", "input_modalities":[String](), "output_modalities":[String]()],
            ["id":"voice", "input_modalities":["AUDIO_INPUT"], "output_modalities":["transcription"]],
            ["id":"tts", "input_modalities":["text"], "output_modalities":["speech_output"]],
            ["id":"override", "input_modalities":[String](), "architecture":["input_modalities":["image"],"output_modalities":["video"]]],
            ["id":"malformed", "input_modalities":["image", 3], "architecture":["input_modalities":["pdf"],"output_modalities":["image"]]],
            ["id":"unknown", "input_modalities":["future"], "output_modalities":["future"]]
        ])
        let result = try await OpenAIModelsAPI.fetchModels(apiKey: "k", baseURL: "https://relay.test", dependencies: f.dependencies)
        XCTAssertEqual(result.map(\.modalityOverride), [.textOnly, [], [.audioInput,.textOutput], [.textInput,.audioOutput], [.videoOutput], [.pdfInput,.imageOutput], []])
        XCTAssertTrue(result.allSatisfy { $0.provider == "OpenAI" })
    }

    /// A llama.cpp-style server listed its model with `meta.n_ctx` 32768; the
    /// unknown-id 128K default let Senko ask for 16384 output tokens on a 17K
    /// prompt, which the server refused. The server's limits are read in their
    /// common spellings and outlive enrichment (the fixture's enrich sets 456).
    func testServerReportedContextWindowAndMaxOutputSurviveEnrichment() async throws {
        let f = Fixture()
        try f.rows([
            ["id":"llamacpp", "meta":["n_ctx":32768, "n_ctx_train":131072]],
            ["id":"train", "meta":["n_ctx_train":40960]],
            ["id":"router", "context_length":200000, "top_provider":["max_completion_tokens":8192]],
            ["id":"vllm", "max_model_len":65536],
            ["id":"generic", "context_window":16384, "max_completion_tokens":2048],
            ["id":"zero", "context_length":0, "meta":["n_ctx":0], "max_completion_tokens":0],
            ["id":"plain"]
        ])
        let result = try await OpenAIModelsAPI.fetchModels(apiKey: "k", baseURL: "http://100.64.0.1:11437", dependencies: f.dependencies)
        XCTAssertEqual(result.map(\.contextWindow), [32768, 40960, 200000, 65536, 16384, 456, 456])
        XCTAssertEqual(result.map(\.maxOutputTokens), [nil, nil, 8192, nil, 2048, nil, nil])
        XCTAssertEqual(f.saved, [result])
    }

    func testAllDirectionFlagsAndNormalizationSuffixOrder() async throws {
        let f = Fixture()
        try f.rows([["id":"all", "input_modalities":["text_input","IMAGE","pdf_input","audio_input","video"], "output_modalities":["text_output","image","audio_output","video_output","pdf"]]])
        let result = try await OpenAIModelsAPI.fetchModels(apiKey:"k",baseURL:"https://relay.test",dependencies:f.dependencies)
        XCTAssertEqual(result[0].modalityOverride, ModelModality.allInputs.union(.allOutputs))
        for (raw, expected) in [("IMAGE_INPUT","image"),("audio_output_input","audio"),("audio_input_output","audio_input"),(" text "," text ")] {
            XCTAssertEqual(OpenAIModelsAPI.normalizeModality(raw), expected)
        }
    }

    func testStrictEnvelopeAndPartialRowsKeepLegacyCasting() async throws {
        for body in ["{}", "[]", #"{"data":[{"id":"gpt-x"},3]}"#, #"{"data":null}"#] {
            let f = Fixture(); f.data = Data(body.utf8)
            do { _ = try await OpenAIModelsAPI.fetchModels(apiKey:"k",dependencies:f.dependencies); XCTFail(body) }
            catch Senko.LLMError.decodingError(let error) {
                XCTAssertEqual((error as NSError).domain,"OpenAIModelsAPI")
                XCTAssertEqual((error as NSError).code,-1)
                XCTAssertEqual(error.localizedDescription,"Missing data array in response")
            }
            XCTAssertTrue(f.enriched.isEmpty); XCTAssertTrue(f.saved.isEmpty)
        }
        let f = Fixture(); try f.rows([["id":3],["id":"", "name":""],["id":"gpt-x", "name":3]])
        let result = try await OpenAIModelsAPI.fetchModels(apiKey:"k",baseURL:"",dependencies:f.dependencies)
        XCTAssertEqual(result.map(\.id),["","gpt-x"])
        XCTAssertEqual(result.map(\.displayName),["",modelDisplayName(from:"gpt-x")])
    }

    func testHTTPFailuresNonHTTPAndUTF8FallbackHaveExactErrorPolicies() async throws {
        let body = String(repeating:"👩🏽‍💻",count:600)
        for status in [nil, 199, 300, 401, 403, 429, 500] as [Int?] {
            let f = Fixture(); f.status=status; f.data=Data(body.utf8)
            do { _ = try await OpenAIModelsAPI.fetchModels(apiKey:"k",dependencies:f.dependencies); XCTFail() }
            catch Senko.LLMError.invalidAPIKey(let detail) {
                XCTAssertTrue(status==401 || status==403)
                XCTAssertEqual(detail,"OpenAI HTTP \(status!)")
            } catch Senko.LLMError.providerError(let message) {
                XCTAssertEqual(message,"Failed to fetch OpenAI models (HTTP \(status ?? -1))")
            }
            XCTAssertEqual(f.events,["load:k","transport"]); XCTAssertTrue(f.saved.isEmpty)
        }
        let f = Fixture(); f.status=500;f.data=Data([255])
        do { _ = try await OpenAIModelsAPI.fetchModels(apiKey:"k",dependencies:f.dependencies); XCTFail() }
        catch Senko.LLMError.providerError(let message) { XCTAssertEqual(message,"Failed to fetch OpenAI models (HTTP 500)") }
    }

    func testCancellationAndJSONErrorsPropagateWithoutCacheWrite() async throws {
        let f = Fixture(); f.failure=CancellationError()
        do { _ = try await OpenAIModelsAPI.fetchModels(apiKey:"k",dependencies:f.dependencies); XCTFail() } catch is CancellationError {}
        f.failure=nil;f.data=Data("invalid".utf8)
        do { _ = try await OpenAIModelsAPI.fetchModels(apiKey:"k",dependencies:f.dependencies); XCTFail() }
        catch { XCTAssertEqual((error as NSError).domain,NSCocoaErrorDomain) }
        XCTAssertEqual(f.requests.count,2);XCTAssertTrue(f.saved.isEmpty);XCTAssertTrue(f.enriched.isEmpty)
    }

    func testOAuthEnrichesExactCodexCatalogAndUsesReturnedValue() {
        var received: [[LLMModel]]=[]
        let replacement=[LLMModel(id:"replacement",displayName:"Replacement",provider:"Test")]
        let result=OpenAIModelsAPI.fetchModelsOAuth(enrich: { models in received.append(models);return replacement })
        XCTAssertEqual(received,[LLMModel.allOpenAICodexOAuth]);XCTAssertEqual(result,replacement)
    }

    func testSharedDiskCacheReadsLegacyOpenAIEntryAndHandlesBlockedWrites() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let key="",digest=SHA256.hash(data:Data(key.utf8)).map { String(format:"%02x",$0) }.joined()
        let file=root.appendingPathComponent(digest+".json")
        var now=Date(timeIntervalSinceReferenceDate:123)
        try Data(#"{"models":[{"id":"legacy","displayName":"Legacy","provider":"OpenAI"}],"date":123}"#.utf8).write(to:file)
        let cache=ModelDiscoveryCache.disk(directory:root,now:{ now })
        XCTAssertEqual(cache.load(key)?.first?.id,"legacy")
        now=now.addingTimeInterval(7*86400)
        XCTAssertNil(cache.load(key))
        let blocked=root.appendingPathComponent("file")
        try Data().write(to:blocked)
        let unwritable=ModelDiscoveryCache.disk(directory:blocked)
        unwritable.save([],key)
        XCTAssertNil(unwritable.load(key))
    }
}
