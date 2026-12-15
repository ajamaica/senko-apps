import Foundation
import Security
import XCTest
@testable import Senko

/// Review, second pass: Redirect rule details and the message. Stub URL protocol and made-up data only.
@MainActor
final class RedirectRefusalMessageTests: XCTestCase {
    override func tearDown() async throws {
        CharHTTPStub.deactivate()
    }

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return error?.localizedDescription ?? "nil"
        }
    }

    func testRedirectRuleTreatsAMissingPortAsTheDefault() {
        func allowed(_ from: String, _ to: String) -> Bool {
            ProviderRedirectPolicy.allows(from: URL(string: from)!, to: URL(string: to)!)
        }
        XCTAssertTrue(allowed("http://h.example/a", "http://h.example:80/b"))
        XCTAssertTrue(allowed("https://h.example:443/a", "https://h.example/b"))
        XCTAssertTrue(allowed("http://h.example:8080/a", "https://h.example:8080/a"), "an upgrade on the same explicit port")
        XCTAssertFalse(allowed("http://h.example:8080/a", "https://h.example:8443/a"))
    }

    func testARefusedRedirectNamesItsTarget() async {
        CharHTTPStub.activate { captured, _ in
            captured.url.contains("elsewhere.example") ? .json(200, "{}") : .redirect(status: 302, to: URL(string: "https://elsewhere.example/x")!)
        }
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: "test-key-123",
            model: LLMModel(id: "gemini-2.5-flash", displayName: "gemini-2.5-flash", provider: "Gemini"))
        var caught: Error?
        do { _ = try await provider.sendMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil, maxTokens: 5, temperature: nil) }
        catch { caught = error }
        XCTAssertTrue(text(caught).contains("elsewhere.example"), text(caught))
    }
}
