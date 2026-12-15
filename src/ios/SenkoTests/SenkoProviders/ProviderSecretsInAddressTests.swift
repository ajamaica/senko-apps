import Foundation
import XCTest
@testable import Senko

/// A provider key never travels in a request address: addresses end up in
/// proxy logs, crash reports and request captures. Requests are read as a stub
/// URL protocol receives them; nothing leaves the process.
@MainActor
final class ProviderSecretsInAddressTests: XCTestCase {
    private let key = "test-key-123"

    override func setUp() { VoiceWireStub.reset() }
    override func tearDown() async throws { CharHTTPStub.deactivate() }

    private func assertNoKey(in address: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(address.contains(key), "key in address: \(address)", file: file, line: line)
        let items = URLComponents(string: address)?.queryItems ?? []
        XCTAssertFalse(items.contains { $0.name.lowercased() == "key" }, "key query item in \(address)", file: file, line: line)
    }

    func testGeminiSpeechSendsTheKeyAsAHeader() async throws {
        VoiceWireStub.respond(#"{"candidates":[{"content":{"parts":[{"inlineData":{"data":"AQI="}}]}}]}"#)
        let provider = GeminiVoiceProvider(providerId: "g", baseURL: "https://generativelanguage.googleapis.com",
                                           apiKey: key, transport: VoiceWireStub.transport())
        _ = try? await provider.synthesize(.init(input: "hi"))
        let request = try XCTUnwrap(VoiceWireStub.captured().last)
        XCTAssertEqual(request.url, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-tts:generateContent")
        assertNoKey(in: request.url)
        XCTAssertEqual(request.headers.first { $0.key.lowercased() == "x-goog-api-key" }?.value, key)
    }

    func testGeminiSpeechWithoutAKeySendsNoKeyHeader() async throws {
        VoiceWireStub.respond(#"{"candidates":[]}"#)
        let provider = GeminiVoiceProvider(providerId: "g", baseURL: "https://relay.example", apiKey: nil,
                                           transport: VoiceWireStub.transport())
        _ = try? await provider.synthesize(.init(input: "hi"))
        let request = try XCTUnwrap(VoiceWireStub.captured().last)
        XCTAssertFalse(request.url.contains("key="), request.url)
        XCTAssertNil(request.headers.first { $0.key.lowercased() == "x-goog-api-key" })
    }

    func testGeminiChatStreamSendsTheKeyAsAHeader() async throws {
        let model = LLMModel(id: "gemini-2.5-flash", displayName: "gemini-2.5-flash", provider: "Gemini")
        let ok = #"{"candidates":[{"content":{"role":"model","parts":[{"text":"ok"}]},"finishReason":"STOP"}]}"#
        CharHTTPStub.activate([.sse(["data: " + ok + "\n\n"])])
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: key, model: model)
        let stream = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil,
                                                      maxTokens: 5, temperature: nil)
        _ = await CharStream.collect(stream)
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertEqual(request.url, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse")
        assertNoKey(in: request.url)
        XCTAssertEqual(request.header("x-goog-api-key"), key)
    }

    func testGeminiChatNonStreamAddressHasNoQuery() async throws {
        let model = LLMModel(id: "gemini-2.5-flash", displayName: "gemini-2.5-flash", provider: "Gemini")
        let ok = #"{"candidates":[{"content":{"role":"model","parts":[{"text":"ok"}]},"finishReason":"STOP"}]}"#
        CharHTTPStub.activate([.json(200, ok)])
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: key, model: model)
        _ = try await provider.sendMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil,
                                           maxTokens: 5, temperature: nil)
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        XCTAssertEqual(request.url, "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")
        XCTAssertEqual(request.header("x-goog-api-key"), key)
    }

    func testGeminiAgentToolsStreamSendsTheKeyAsAHeader() async throws {
        let model = LLMModel(id: "gemini-2.5-flash", displayName: "gemini-2.5-flash", provider: "Gemini")
        CharHTTPStub.activate([.sse(["data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"A\"}]},\"finishReason\":\"STOP\"}]}\n\n"])])
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: key, model: model)
        let stream = try await provider.streamWithTools(contents: [["role": "user", "parts": [["text": "go"]]]], systemPrompt: nil,
                                                        maxTokens: 10, tools: [], thinkingLevel: .off)
        _ = await CharStream.collect(stream)
        let request = try XCTUnwrap(CharHTTPStub.captured.first)
        assertNoKey(in: request.url)
        XCTAssertEqual(request.header("x-goog-api-key"), key)
    }

    /// Not on the main actor: the discovery closures run on the caller's executor.
    nonisolated func testGeminiModelListSendsTheKeyAsAHeaderAndKeepsTheBaseQuery() async throws {
        let key = "test-key-123"
        final class Sent: @unchecked Sendable { var requests: [URLRequest] = [] }
        let sent = Sent()
        let body = Data(#"{"models":[{"name":"models/m","supportedGenerationMethods":["generateContent"]}]}"#.utf8)
        let dependencies = ModelDiscoveryDependencies(transport: { request in
            sent.requests.append(request)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, cache: ModelDiscoveryCache(load: { _ in nil }, save: { _, _ in }), enrich: { $0 })
        let models = try await GeminiModelsAPI.fetchModels(apiKey: key, customBaseURL: "https://relay.example/v1beta?tenant=a",
                                                           forceRefresh: true, dependencies: dependencies)
        XCTAssertEqual(models.map(\.id), ["m"])
        let request = try XCTUnwrap(sent.requests.first)
        let address = request.url?.absoluteString ?? ""
        XCTAssertFalse(address.contains(key), address)
        XCTAssertEqual(address, "https://relay.example/v1beta/models?tenant=a")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), key)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }
}
