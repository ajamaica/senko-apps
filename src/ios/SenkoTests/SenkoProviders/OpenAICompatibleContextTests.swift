import Foundation
import Security
import XCTest
@testable import Senko

/// Review, second pass: Context rejections in any OpenAI-compatible shape. Stub URL protocol and made-up data only.
@MainActor
final class OpenAICompatibleContextTests: XCTestCase {
    override func tearDown() async throws {
        CharHTTPStub.deactivate()
    }

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return error?.localizedDescription ?? "nil"
        }
    }

    func testContextRejectionsOutsideErrorAreStillRecognised() {
        let provider = OpenAIProvider(apiKey: "test-key-123", customBaseURL: "https://relay.example")
        let vllm = provider.mapHTTPError(statusCode: 400,
            body: #"{"object":"error","message":"This model's maximum context length is 8192 tokens. However, you requested 9000 tokens.","type":"BadRequestError","code":400}"#)
        XCTAssertTrue(vllm.isContextTooLarge, "\(vllm)")
        XCTAssertTrue(text(vllm).contains("maximum context length is 8192 tokens"), text(vllm))
        let proxy = provider.mapHTTPError(statusCode: 400, body: #"{"detail":"Input exceeds the context window of this model."}"#)
        XCTAssertTrue(proxy.isContextTooLarge, "\(proxy)")
        XCTAssertTrue(text(proxy).contains("Input exceeds the context window"), text(proxy))
        let hidden = provider.mapHTTPError(statusCode: 400, body: #"{"detail":[{"loc":["body"],"msg":"prompt exceeds the context size"}]}"#)
        XCTAssertTrue(hidden.isContextTooLarge, "\(hidden)")
        XCTAssertFalse(text(hidden).contains("loc"), text(hidden))
    }
}
