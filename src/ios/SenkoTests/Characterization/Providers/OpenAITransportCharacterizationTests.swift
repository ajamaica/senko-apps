import Foundation
import XCTest
@testable import Senko

/// Additional black-box contracts for the plain transport and media rewrite.
/// All requests use URLProtocol fixtures; no account or external service is used.
@MainActor
final class OpenAITransportCharacterizationTests: XCTestCase {
    private let model = LLMModel(id: "test-model", displayName: "Test", provider: "Test")
    private let messages = [LLMMessage(role: .user, content: "Hi")]

    override func tearDown() async throws { CharHTTPStub.deactivate() }

    func testCancellingPlainStreamStopsTheNetworkWithoutSyntheticFinish() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model)
        CharHTTPStub.activate([.hang(status: 200, headers: ["Content-Type": "text/event-stream"], chunks: [
            Data(#"data: {"choices":[{"delta":{"content":"Hello"}}]}"#.utf8) + Data("\n\n".utf8),
        ])])
        let stream = try await provider.streamMessage(messages: messages, systemPrompt: nil, maxTokens: 10, temperature: nil)
        let received = expectation(description: "Received first text chunk")
        let consumer = Task { () -> [String] in
            var events: [String] = []
            do {
                for try await chunk in stream {
                    events.append(CharEvents.describe(chunk))
                    if case .text = chunk { received.fulfill() }
                }
            } catch { /* Cancellation may end iteration or throw. */ }
            return events
        }
        await fulfillment(of: [received], timeout: 2)
        consumer.cancel()
        let events = await consumer.value
        for _ in 0..<100 {
            if CharHTTPStub.stopCount > 0 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(events, ["started", "text(Hello)"])
        XCTAssertGreaterThan(CharHTTPStub.stopCount, 0)
    }

    func testPlainResponsesBodyAndResult() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model)
        provider.forceResponsesAPI = true
        provider.chatExtraBody = ["model": "wrong", "metadata": ["purpose": "title"]]
        CharHTTPStub.activate([.json(200, #"{"output":[{"type":"message","content":[{"type":"output_text","text":"Title"}]}],"usage":{"input_tokens":9,"output_tokens":2,"input_tokens_details":{"cached_tokens":3}}}"#)])
        let result = try await provider.sendMessage(messages: messages, systemPrompt: "SYS", maxTokens: 20, temperature: 0.5)
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertEqual(request.url, "https://api.openai.com/v1/responses")
        CharGolden.assertJSON(request.body, #"{"input":[{"content":"Hi","role":"user"}],"instructions":"SYS","max_output_tokens":20,"metadata":{"purpose":"title"},"model":"test-model","parallel_tool_calls":true,"store":false,"stream":false}"#, "plain-responses-body")
        XCTAssertEqual(result.text, "Title")
        XCTAssertEqual(result.usage.map(CharEvents.usage), "in=6 out=2 cw=nil cr=3")
    }

    func testPlainStreamIgnoresMalformedEventsAndDoesNotInventFinishAtEOF() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model)
        CharHTTPStub.activate([.sse([
            "event: ignored\n\n", "data: not-json\n\n",
            "data:{\"choices\":[{\"delta\":{\"content\":\"\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"Hello\"}}]}\n\n",
        ])])
        let stream = try await provider.streamMessage(messages: messages, systemPrompt: nil, maxTokens: 10, temperature: nil)
        let result = await CharStream.collect(stream)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.items.map(CharEvents.describe), ["started", "text()", "text(Hello)"])
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertEqual((request.json?["stream_options"] as? [String: Bool])?["include_usage"], true)
    }

    func testModeSelection() {
        let key = OpenAIProvider(apiKey: "key", model: model)
        XCTAssertTrue(key.usesChatCompletionsAPI)
        key.forceResponsesAPI = true
        XCTAssertFalse(key.usesChatCompletionsAPI)
        let oauth = OpenAIProvider(oauthTokenProvider: { "token" }, model: model)
        XCTAssertFalse(oauth.usesChatCompletionsAPI)
        oauth.customBaseURL = "https://relay.example"
        XCTAssertTrue(oauth.usesChatCompletionsAPI)
        oauth.forceResponsesAPI = true
        XCTAssertFalse(oauth.usesChatCompletionsAPI)
    }

    func testPlainEndpointMatrix() async throws {
        let rows: [(String?, Bool, Bool, String?, Bool, String)] = [
            (nil, true, false, nil, false, "https://api.openai.com/v1/chat/completions"),
            ("https://relay.example/v1/", true, false, nil, false, "https://relay.example/v1/chat/completions"),
            ("https://relay.example/api", false, false, nil, true, "https://relay.example/api/responses"),
            ("https://azure.example/openai/v1/?api-version=1", true, true, nil, false, "https://azure.example/openai/deployments/test-model/chat/completions?api-version=1"),
            ("https://azure.example:8443/openai?api-version=1", true, true, "/relay?mode=test#gone", true, "https://azure.example:8443/openai/deployments/test-model/responses?api-version=1"),
        ]
        for (base, append, azure, override, responses, expected) in rows {
            nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model, customBaseURL: base, appendV1Suffix: append)
            provider.isAzure = azure
            provider.absoluteEndpointOverride = override
            provider.forceResponsesAPI = responses
            CharHTTPStub.activate([.json(200, responses ? #"{"output":[]}"# : #"{"choices":[{"message":{"content":"ok"}}]}"#)])
            _ = try await provider.sendMessage(messages: messages, systemPrompt: nil, maxTokens: 10, temperature: nil)
            let request = try XCTUnwrap(CharHTTPStub.captured.first)
            XCTAssertEqual(request.url, expected)
            XCTAssertEqual(request.header(azure ? "api-key" : "Authorization"), azure ? "key" : "Bearer key")
            XCTAssertNil(request.header(azure ? "Authorization" : "api-key"))
            CharHTTPStub.deactivate()
        }
    }

    func testModeledOverridesPreserveAzureDeploymentRouting() async throws {
        for azure in [false, true] {
            for responses in [false, true] {
                for streaming in [false, true] {
                    nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model,
                        customBaseURL: "https://relay.example:8443/openai?api-version=1")
                    provider.isAzure = azure
                    provider.forceResponsesAPI = responses
                    provider.absoluteEndpointOverride = "/custom?mode=test"
                    CharHTTPStub.activate([streaming ? .sse(["data: [DONE]\n\n"]) : .json(200, "{}")])
                    if streaming {
                        let stream = try await provider.streamMessage(messages: messages, systemPrompt: nil, maxTokens: 10, temperature: nil)
                        let result = await CharStream.collect(stream)
                        XCTAssertNil(result.error)
                    } else {
                        _ = try await provider.sendMessage(messages: messages, systemPrompt: nil, maxTokens: 10, temperature: nil)
                    }
                    let path = responses ? "responses" : "chat/completions"
                    let expected = azure
                        ? "https://relay.example:8443/openai/deployments/test-model/" + path + "?api-version=1"
                        : "https://relay.example:8443/custom?mode=test"
                    XCTAssertEqual(CharHTTPStub.captured.first?.url, expected,
                        "azure=\(azure) responses=\(responses) streaming=\(streaming)")
                    CharHTTPStub.deactivate()
                }
            }
        }
    }

    func testImageOverrideStillPrecedesAzureDeploymentRouting() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model,
            customBaseURL: "https://azure.example/openai?api-version=1")
        provider.isAzure = true
        provider.absoluteEndpointOverride = "/image?mode=test"
        CharHTTPStub.activate([.json(200, #"{"data":[]}"#)])
        _ = try await provider.generateImage(prompt: "Cat")
        XCTAssertEqual(CharHTTPStub.captured.first?.url, "https://azure.example/image?mode=test")
    }

    func testRawStreamUsesAzureRouteInsteadOfAbsoluteOverride() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model, customBaseURL: "https://azure.example/openai?api-version=1")
        provider.isAzure = true
        provider.absoluteEndpointOverride = "/ignored"
        CharHTTPStub.activate([.sse(["data: [DONE]\n\n"])])
        let (stream, status) = try await provider.streamRaw(body: ["model": "test-model", "stream": true], isResponsesAPI: true)
        let result = await CharStream.collect(stream)
        XCTAssertNil(result.error)
        XCTAssertEqual(status, 200)
        XCTAssertEqual(CharHTTPStub.captured.first?.url, "https://azure.example/openai/deployments/test-model/responses?api-version=1")
    }

    func testImageGenerationRetriesOnlyAutomaticallyAddedFormat() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model)
        provider.imageExtraBody = ["model": "wrong", "style": "natural"]
        CharHTTPStub.activate([
            .json(400, #"{"error":{"message":"unsupported response_format"}}"#),
            .json(200, #"{"data":[{"b64_json":"iVBORw==","revised_prompt":"A cat"},{"b64_json":"R0lGOA==","mime_type":"image/custom","revised_prompt":"A dog"}]}"#),
        ])
        let result = try await provider.generateImage(prompt: "Pets", n: 2, size: "1024x1024", quality: "high")
        let requests = CharHTTPStub.captured
        XCTAssertEqual(requests.count, 2)
        CharGolden.assertJSON(try XCTUnwrap(requests.first).body, #"{"model":"test-model","n":2,"prompt":"Pets","quality":"high","response_format":"b64_json","size":"1024x1024","style":"natural"}"#, "image-generation-initial")
        CharGolden.assertJSON(try XCTUnwrap(requests.last).body, #"{"model":"test-model","n":2,"prompt":"Pets","quality":"high","size":"1024x1024","style":"natural"}"#, "image-generation-retry")
        XCTAssertEqual(result.text, "A cat\nA dog")
        XCTAssertEqual(result.stopReason, "end_turn")
        XCTAssertEqual(result.mediaAttachments.map(\.mimeType), ["image/png", "image/custom"])
        XCTAssertEqual(result.mediaAttachments.map(\.data), [Data([0x89, 0x50, 0x4e, 0x47]), Data("GIF8".utf8)])
    }

    func testExplicitImageFormatDoesNotRetry() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model)
        provider.imageExtraBody = ["response_format": "url"]
        CharHTTPStub.activate([.json(400, #"{"error":{"message":"response_format not supported"}}"#)])
        do { _ = try await provider.generateImage(prompt: "Cat"); XCTFail("Expected rejection") }
        catch { XCTAssertEqual(CharEvents.error(error), "providerError([400] response_format not supported)") }
        XCTAssertEqual(CharHTTPStub.captured.count, 1)
    }

    func testImageDownloadUsesContentTypeAndSkipsFailedDownloads() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model)
        CharHTTPStub.activate([
            .json(200, #"{"data":[{"url":"https://images.example/good"},{"url":"https://images.example/bad"}]}"#),
            .http(status: 200, headers: ["Content-Type": "image/webp"], chunks: [Data("RIFFdata".utf8)], gap: 0),
            .fail(.notConnectedToInternet),
        ])
        let result = try await provider.generateImage(prompt: "Cat")
        XCTAssertEqual(result.mediaAttachments.count, 1)
        XCTAssertEqual(result.mediaAttachments.first?.mimeType, "image/webp")
        XCTAssertEqual(result.mediaAttachments.first?.data, Data("RIFFdata".utf8))
        XCTAssertEqual(CharHTTPStub.captured.map(\.method), ["POST", "GET", "GET"])
    }

    /// Changed with the model-use bridge rewrite (PR #871): an absolute
    /// endpoint override now applies to edits as it does to generations; it
    /// used to be ignored, so `--endpoint /path` never reached image edits.
    func testImageEditMultipartOrderAndAbsoluteOverride() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model, customBaseURL: "https://relay.example")
        provider.absoluteEndpointOverride = "/custom/edit"
        CharHTTPStub.activate([.json(200, #"{"data":[]}"#)])
        _ = try await provider.editImage(prompt: "Paint", images: [
            .init(mimeType: "image/png", data: Data("FIRST".utf8)),
            .init(mimeType: "image/jpeg", data: Data("SECOND".utf8)),
        ], n: 2, size: "auto", quality: "high")
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertEqual(request.url, "https://relay.example/custom/edit")
        let contentType = try XCTUnwrap(request.header("Content-Type"))
        XCTAssertTrue(contentType.hasPrefix("multipart/form-data; boundary=Boundary-"))
        let boundary = try XCTUnwrap(contentType.components(separatedBy: "boundary=").last)
        let parts = request.bodyText.components(separatedBy: "--" + boundary)
        XCTAssertEqual(parts.count, 10)
        for (part, name) in zip(parts.dropFirst(), ["model", "prompt", "n", "response_format", "size", "quality", "image", "image[]"]) {
            XCTAssertTrue(part.contains("name=\"\(name)\""), name)
        }
        XCTAssertTrue(request.bodyText.contains("filename=\"image0.png\"\r\nContent-Type: image/png\r\n\r\nFIRST"))
        XCTAssertTrue(request.bodyText.contains("filename=\"image1.jpeg\"\r\nContent-Type: image/jpeg\r\n\r\nSECOND"))
    }

    func testPassthroughPreservesStatusAndCallerHeadersAndOmitsGETBody() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model, customBaseURL: "https://relay.example/api")
        provider.extraHeaders = ["Authorization": "Bearer extra", "X-Test": "extra"]
        CharHTTPStub.activate([.json(418, "teapot")])
        let result = try await provider.rawPassthroughRequest(endpoint: "/raw?x=1", method: "GET", headers: ["Authorization": "Bearer caller", "X-Test": "caller"], bodyObject: ["ignored": true])
        XCTAssertEqual(result.status, 418)
        XCTAssertEqual(result.url, "https://relay.example/raw?x=1")
        XCTAssertEqual(result.contentType, "application/json")
        XCTAssertEqual(String(decoding: result.data, as: UTF8.self), "teapot")
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertTrue(request.body.isEmpty)
        XCTAssertEqual(request.header("Authorization"), "Bearer caller")
        XCTAssertEqual(request.header("X-Test"), "caller")
    }

    func testPassthroughRelativeEndpointAndSortedBody() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "", model: model, customBaseURL: "https://relay.example/api")
        CharHTTPStub.activate([.json(201, "{}")])
        _ = try await provider.rawPassthroughRequest(endpoint: "jobs?mode=test", method: "POST", headers: [:], bodyObject: ["z": 1, "a": 2])
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertEqual(request.url, "https://relay.example/api/v1/jobs?mode=test")
        XCTAssertEqual(request.bodyText, #"{"a":2,"z":1}"#)
        XCTAssertNil(request.header("Authorization"))
    }

    func testExcessiveNestingFailsBeforeSending() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model)
        var nested: [String: Any] = ["leaf": true]
        for _ in 0..<66 { nested = ["nested": nested] }
        CharHTTPStub.activate([.json(200, "{}")])
        do {
            _ = try await provider.rawPassthroughRequest(endpoint: "jobs", method: "POST", headers: [:], bodyObject: nested)
            XCTFail("Expected size guard")
        } catch { guard case LLMError.providerError = error else { return XCTFail("Unexpected error: \(error)") } }
        XCTAssertTrue(CharHTTPStub.captured.isEmpty)
    }

    func testManagedBodyAllowlistAndTokenClamping() {
        let provider = OpenAIProvider(apiKey: "", model: model)
        provider.managedTokenProvider = { "token" }
        provider.managedMaxOutputTokens = 800
        let body = provider.managedRequestBody([
            "model": "wrong", "messages": [], "max_tokens": 40, "max_completion_tokens": 90,
            "stream": false, "stream_options": ["include_usage": false],
            "temperature": 0.5, "metadata": ["private": true], "store": true,
        ])
        XCTAssertEqual(CharWire.canonical(body), CharWire.canonical([
            "model": "test-model", "messages": [], "max_completion_tokens": 40,
            "stream": true, "stream_options": ["include_usage": true], "temperature": 0.5,
        ]))
        XCTAssertEqual(provider.managedRequestBody([:])["max_completion_tokens"] as? Int, 800)
        XCTAssertEqual(provider.managedRequestBody(["max_tokens": -1])["max_completion_tokens"] as? Int, 1)
        // The service's own limit is used as given, up to a sanity ceiling.
        provider.managedMaxOutputTokens = 8192
        XCTAssertEqual(provider.managedRequestBody([:])["max_completion_tokens"] as? Int, 8192)
        provider.managedMaxOutputTokens = 1_000_000
        XCTAssertEqual(provider.managedRequestBody([:])["max_completion_tokens"] as? Int, SenkoManaged.outputTokenCeiling)
        provider.managedTokenProvider = nil
        XCTAssertEqual(provider.managedRequestBody(["unchanged": true])["unchanged"] as? Bool, true)
    }

    func testStreamsShareOneSessionSoRoundsReuseItsConnection() {
        XCTAssertTrue(OpenAIStreamSessions.shared.session() === OpenAIStreamSessions.shared.session())
        let managed = SenkoManagedStreams.shared.streamSession()
        XCTAssertTrue(SenkoManagedStreams.shared.streamSession() === managed)
        XCTAssertFalse(SenkoManagedStreams.shared.makeSession() === managed)
        // Signing out closes the shared session, and the next stream opens another.
        SenkoManagedStreams.shared.cancelAll()
        XCTAssertFalse(SenkoManagedStreams.shared.streamSession() === managed)
        SenkoManagedStreams.shared.cancelAll()
    }

    func testManagedUnsupportedCallsDoNotSendRequests() async {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "", model: model)
        provider.managedTokenProvider = { "token" }
        CharHTTPStub.activate([.json(200, "{}")])
        do {
            _ = try await provider.rawPassthroughRequest(endpoint: "/raw", method: "POST", headers: [:], bodyObject: [:])
            XCTFail("Expected unavailable")
        } catch { guard case SenkoAccountError.unavailable = error else { return XCTFail("Unexpected error: \(error)") } }
        do {
            _ = try await provider.generateImageViaCodexResponses(prompt: "Cat")
            XCTFail("Expected unavailable")
        } catch { guard case SenkoAccountError.unavailable = error else { return XCTFail("Unexpected error: \(error)") } }
        XCTAssertTrue(CharHTTPStub.captured.isEmpty)
    }

    func testCodexImageToolRequestAndResult() async throws {
        nonisolated(unsafe) let provider = OpenAIProvider(oauthTokenProvider: { "token" }, model: model)
        CharHTTPStub.activate([.sse([
            #"data: {"type":"response.output_item.done","item":{"type":"image_generation_call","status":"completed","result":"iVBORw==","revised_prompt":"Cat painting"}}"# + "\n\n",
            "data: [DONE]\n\n",
        ])])
        let result = try await provider.generateImageViaCodexResponses(prompt: "Cat", topLevelModel: "gpt-image-host", size: "ignored", quality: "ignored")
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertEqual(request.url, "https://chatgpt.com/backend-api/codex/responses")
        XCTAssertEqual(request.header("Version"), "0.144.1")
        XCTAssertEqual(result.text, "Cat painting")
        XCTAssertEqual(result.mediaAttachments.first?.data, Data([0x89, 0x50, 0x4e, 0x47]))
        CharGolden.assertJSON(request.body, #"{"include":[],"input":[{"content":"Use the image generation tool to create: Cat","role":"user"}],"instructions":"You are a helpful assistant. Use tools when available.","model":"gpt-image-host","parallel_tool_calls":true,"reasoning":{"effort":"low"},"store":false,"stream":true,"tool_choice":"auto","tools":[{"type":"image_generation"}]}"#, "codex-image-tool-body")
    }

    func testCodexImageToolPropagatesInBandFailure() async {
        nonisolated(unsafe) let provider = OpenAIProvider(oauthTokenProvider: { "token" }, model: model)
        CharHTTPStub.activate([.sse([
            #"data: {"type":"response.failed","response":{"error":{"message":"Image service unavailable"}}}"# + "\n\n",
        ])])
        do { _ = try await provider.generateImageViaCodexResponses(prompt: "Cat"); XCTFail("Expected failure") }
        catch { XCTAssertEqual(CharEvents.error(error), "providerError(Image service unavailable)") }
    }
}
