import Foundation
import Security
import XCTest
@testable import Senko

/// Review, second pass: OAuth token-endpoint errors. Stub URL protocol and made-up data only.
@MainActor
final class OAuthTokenErrorTextTests: XCTestCase {
    override func tearDown() async throws {
        CharHTTPStub.deactivate()
    }

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return error?.localizedDescription ?? "nil"
        }
    }

    func testOAuthTokenErrorsAreMaskedButStillClassified() async {
        let body = #"{"error":"invalid_grant","error_description":"refresh token sk-madeupmadeupmadeup1234 for https://u:p@auth.internal/x?t=abc is invalid"}"#
        CharHTTPStub.activate([.json(400, body)])
        var caught: Error?
        do { _ = try await ClaudeOAuthWire.requestToken(body: ClaudeOAuthWire.refreshBody("made-up-refresh")) } catch { caught = error }
        let shown = text(caught)
        XCTAssertFalse(shown.contains("madeupmadeup"), shown)
        XCTAssertFalse(shown.contains("u:p@"), shown)
        guard let error = caught as? Senko.LLMError else { return XCTFail("\(String(describing: caught))") }
        XCTAssertTrue(OAuthRefreshErrorClassifier.isTokenInvalid(error, fatalErrorCodes: ["invalid_grant"]))
        CharHTTPStub.activate([.json(400, body)])
        do { _ = try await CodexOAuthWire.requestToken(body: CodexOAuthWire.refreshBody("made-up-refresh")) } catch { caught = error }
        XCTAssertFalse(text(caught).contains("madeupmadeup"), text(caught))
        CharHTTPStub.activate([.json(400, body)])
        do { _ = try await OpenRouterOAuthWire.exchange(code: "c", verifier: "v") } catch { caught = error }
        XCTAssertFalse(text(caught).contains("madeupmadeup"), text(caught))
    }
}
