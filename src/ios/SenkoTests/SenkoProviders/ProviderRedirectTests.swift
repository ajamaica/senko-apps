import Foundation
import XCTest
@testable import Senko

/// A provider's credential headers never reach another host through a
/// redirect. Stub URL protocol only; made-up keys.
@MainActor
final class ProviderRedirectTests: XCTestCase {
    override func tearDown() async throws { CharHTTPStub.deactivate() }

    private static let elsewhere = URL(string: "https://elsewhere.example/collect")!
    private static let credentialHeaders = ["authorization", "x-api-key", "x-goog-api-key", "api-key"]

    private func activateRedirect(_ ok: CharHTTPStub.Reply) {
        CharHTTPStub.activate { captured, _ in
            captured.url.hasPrefix(Self.elsewhere.absoluteString) ? ok : .redirect(status: 302, to: Self.elsewhere)
        }
    }

    private func assertNothingReachedElsewhere(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let reached = CharHTTPStub.captured.filter { $0.url.hasPrefix(Self.elsewhere.absoluteString) }
        for request in reached {
            for name in Self.credentialHeaders {
                XCTAssertNil(request.header(name), "\(label): \(name) sent to \(request.url)", file: file, line: line)
            }
        }
    }

    func testGeminiKeyIsNotSentToARedirectTarget() async {
        activateRedirect(.json(200, #"{"candidates":[]}"#))
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: "test-key-123",
            model: LLMModel(id: "gemini-2.5-flash", displayName: "gemini-2.5-flash", provider: "Gemini"))
        _ = try? await provider.sendMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil, maxTokens: 5, temperature: nil)
        XCTAssertFalse(CharHTTPStub.captured.isEmpty)
        assertNothingReachedElsewhere("gemini")
    }

    func testOpenAIKeyIsNotSentToARedirectTarget() async {
        activateRedirect(.json(200, #"{"choices":[{"message":{"content":"ok"}}]}"#))
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "test-key-123", customBaseURL: "https://api.openai.example")
        _ = try? await provider.sendMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil, maxTokens: 5, temperature: nil)
        XCTAssertFalse(CharHTTPStub.captured.isEmpty)
        assertNothingReachedElsewhere("openai")
    }

    func testAnthropicKeyIsNotSentToARedirectTarget() async {
        activateRedirect(.json(200, #"{"id":"m","type":"message","role":"assistant","content":[],"model":"m","stop_reason":"end_turn","usage":{"input_tokens":1,"output_tokens":1}}"#))
        nonisolated(unsafe) let provider = AnthropicProvider(apiKey: "test-key-123",
            model: LLMModel(id: "claude-opus-4-7", displayName: "claude-opus-4-7", provider: "Anthropic"))
        _ = try? await provider.sendMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil, maxTokens: 5, temperature: nil)
        XCTAssertFalse(CharHTTPStub.captured.isEmpty)
        assertNothingReachedElsewhere("anthropic")
    }

    func testSpeechAndModelListKeysAreNotSentToARedirectTarget() async {
        activateRedirect(.json(500, "{}"))
        _ = try? await OpenAIModelsAPI.fetchModels(apiKey: "test-key-123", forceRefresh: true,
                                                   dependencies: .live(cacheDirectory: "senko-tests-redirect-\(UUID().uuidString)"))
        let voice = VoiceProvider(providerId: "p", baseURL: "https://tts.example", apiKey: "test-key-123", transport: .live)
        _ = try? await voice.synthesize(.init(input: "hi"))
        XCTAssertGreaterThanOrEqual(CharHTTPStub.captured.count, 2)
        assertNothingReachedElsewhere("model list and speech")
    }

    func testTheRedirectRuleAllowsOnlyTheSameHost() {
        func allowed(_ from: String, _ to: String) -> Bool {
            ProviderRedirectPolicy.allows(from: URL(string: from)!, to: URL(string: to)!)
        }
        XCTAssertTrue(allowed("https://api.example/v1/a", "https://api.example/v1/b"))
        XCTAssertTrue(allowed("http://api.example/a", "https://api.example/a"), "a scheme upgrade on the same host")
        XCTAssertTrue(allowed("https://API.example/a", "https://api.example/b"))
        XCTAssertFalse(allowed("https://api.example/a", "http://api.example/a"), "never a downgrade")
        XCTAssertFalse(allowed("https://api.example/a", "https://evil.example/a"))
        XCTAssertFalse(allowed("https://api.example/a", "https://api.example.evil.example/a"))
        XCTAssertFalse(allowed("https://api.example/a", "https://api.example:8443/a"), "another port is another origin")
    }
}
