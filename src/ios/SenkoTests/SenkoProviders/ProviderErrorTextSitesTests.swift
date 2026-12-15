import Foundation
import XCTest
@testable import Senko

/// Every provider error path shows the status and, when the body is that
/// provider's documented error shape, its message (capped, masked); any other
/// body gives the status alone. Stub transports only; made-up data.
@MainActor
final class ProviderErrorTextSitesTests: XCTestCase {
    override func tearDown() async throws { CharHTTPStub.deactivate() }

    private static let proxyPage = "<html>Blocked by proxy 10.0.0.7 for: my private prompt</html>"
    private static let longTail = String(repeating: "x", count: 900)
    private static let leakyMessage = "bad key sk-madeupmadeupmadeup1234 at https://u:p@relay.internal/v1?token=t0k " + longTail

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return String(describing: error)
        }
    }

    private func assertClean(_ shown: String, file: StaticString = #filePath, line: UInt = #line) {
        for leak in ["private prompt", "10.0.0.7", "madeupmadeup", "u:p@", "t0k"] {
            XCTAssertFalse(shown.contains(leak), "\(leak) in: \(shown)", file: file, line: line)
        }
        XCTAssertLessThanOrEqual(shown.count, 400, shown, file: file, line: line)
    }

    // MARK: OpenAI-compatible chat

    private func openAIError(_ reply: CharHTTPStub.Reply) async -> Error? {
        CharHTTPStub.activate([reply])
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "test-key-123", customBaseURL: "https://api.openai.example")
        do {
            _ = try await provider.sendMessage(messages: [LLMMessage(role: .user, content: "my private prompt")],
                                               systemPrompt: nil, maxTokens: 5, temperature: nil)
            return nil
        } catch { return error }
    }

    func testOpenAIChatErrors() async {
        for status in [400, 401, 404, 503] {
            let shown = text(await openAIError(.json(status, Self.proxyPage)))
            assertClean(shown)
            XCTAssertTrue(shown.hasSuffix("\(status)"), shown)
        }
        let documented = text(await openAIError(.json(400, #"{"error":{"message":"\#(Self.leakyMessage)","type":"invalid_request_error"}}"#)))
        assertClean(documented)
        XCTAssertTrue(documented.hasPrefix("[400] bad key sk-•••"), documented)
        let auth = text(await openAIError(.json(401, #"{"error":{"message":"Incorrect API key provided.","type":"invalid_request_error"}}"#)))
        XCTAssertEqual(auth, "HTTP 401: Incorrect API key provided.")
    }

    // MARK: Model lists

    private func dependencies(_ status: Int, _ body: String) -> ModelDiscoveryDependencies {
        ModelDiscoveryDependencies(transport: { request in
            (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }, cache: ModelDiscoveryCache(load: { _ in nil }, save: { _, _ in }), enrich: { $0 })
    }

    func testModelListErrors() async {
        for status in [400, 401] {
            for body in [Self.proxyPage, #"{"error":{"message":"\#(Self.leakyMessage)"}}"#] {
                var shown: [String] = []
                do { _ = try await OpenAIModelsAPI.fetchModels(apiKey: "test-key-123", forceRefresh: true, dependencies: dependencies(status, body)) }
                catch { shown.append(text(error)) }
                do { _ = try await AnthropicModelsAPI.fetchModels(apiKey: "test-key-123", forceRefresh: true, dependencies: dependencies(status, body)) }
                catch { shown.append(text(error)) }
                do { _ = try await GeminiModelsAPI.fetchModels(apiKey: "test-key-123", forceRefresh: true, dependencies: dependencies(status, body)) }
                catch { shown.append(text(error)) }
                do { _ = try await OpenRouterModelsAPI.fetchModels(apiKey: "test-key-123", forceRefresh: true, dependencies: dependencies(status, body)) }
                catch { shown.append(text(error)) }
                XCTAssertEqual(shown.count, 4)
                shown.forEach { assertClean($0) }
            }
        }
    }

    // MARK: Anthropic

    func testAnthropicBodiesOutsideTheDocumentedShapeAreNotShown() {
        XCTAssertNil(AnthropicErrorPolicy.message(fromBody: Self.proxyPage))
        XCTAssertNil(AnthropicErrorPolicy.message(fromBody: #"{"detail":"my private prompt"}"#))
        let long = AnthropicErrorPolicy.message(fromBody: #"{"type":"error","error":{"type":"invalid_request_error","message":"\#(Self.leakyMessage)"}}"#)
        assertClean(long ?? "")
        XCTAssertEqual(long?.hasPrefix("[invalid_request_error] bad key sk-•••"), true, long ?? "nil")
    }

    // MARK: Doubao speech and MCP sign-in

    func testDoubaoSpeechErrorCarriesNoBody() {
        XCTAssertThrowsError(try CloudVoiceCodec.doubaoSpeech(Data(Self.proxyPage.utf8))) { error in
            assertClean(error.localizedDescription)
        }
    }

    func testMCPTokenExchangeErrorCarriesNoRawBody() async {
        CharHTTPStub.activate([.json(400, Self.proxyPage)])
        do {
            _ = try await MCPOAuthController.exchange([("grant_type", "authorization_code")], at: URL(string: "https://auth.example/token")!)
            XCTFail("expected a failure")
        } catch { assertClean(error.localizedDescription) }
        CharHTTPStub.activate([.json(400, #"{"error":"invalid_grant","error_description":"The code \#(Self.leakyMessage)"}"#)])
        do {
            _ = try await MCPOAuthController.exchange([("grant_type", "authorization_code")], at: URL(string: "https://auth.example/token")!)
        } catch {
            assertClean(error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("invalid_grant"), error.localizedDescription)
        }
    }
}
