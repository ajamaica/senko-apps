import Foundation
import XCTest
@testable import Senko

/// A failed Gemini stream's body is read with its line breaks, far enough for
/// an error with a long `details` list, and its documented message is taken
/// from the first complete JSON value in it. Stub URL protocol; made-up data.
@MainActor
final class GeminiStreamErrorTextTests: XCTestCase {
    override func tearDown() async throws { CharHTTPStub.deactivate() }

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return String(describing: error)
        }
    }

    private func geminiStreamError(_ body: String, status: Int = 429) async -> String {
        CharHTTPStub.activate([.json(status, body)])
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: "test-key-123",
            model: LLMModel(id: "gemini-2.5-flash", displayName: "gemini-2.5-flash", provider: "Gemini"))
        do {
            let chunks = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil,
                                                          maxTokens: 5, temperature: nil)
            for try await _ in chunks {}
            return "no error"
        } catch { return text(error) }
    }

    func testGeminiStreamShowsTheMessageOfALongErrorBody() async {
        let details = (0..<200).map { #"{"@type":"type.googleapis.com/google.rpc.Help","links":[{"url":"https://ai.google.dev/\#($0)"}]}"# }
        let body = "[{\n  \"error\": {\n    \"code\": 400,\n    \"message\": \"Request contains an invalid argument.\",\n    \"status\": \"INVALID_ARGUMENT\",\n    \"details\": [\n" + details.joined(separator: ",\n") + "\n    ]\n  }\n}\n]\n"
        XCTAssertGreaterThan(body.utf8.count, 8_000)
        let shown = await geminiStreamError(body, status: 400)
        XCTAssertEqual(shown, "Gemini API error 400: Request contains an invalid argument.")
    }

    func testGeminiStreamFindsTheFirstJSONValueAfterAPrefix() async {
        let shown = await geminiStreamError("upstream said:\n{\"error\":{\"code\":400,\"message\":\"Bad request.\"}}\ntrailing", status: 400)
        XCTAssertEqual(shown, "Gemini API error 400: Bad request.")
    }
}
