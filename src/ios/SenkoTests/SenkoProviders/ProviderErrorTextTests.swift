import Foundation
import XCTest
@testable import Senko

/// Error text shown to the user or logged never carries a raw provider or
/// proxy body (it can hold the user's prompt, echoed keys, internal
/// addresses). A provider's documented error message is shown, capped and
/// masked; anything else becomes a status line. Made-up data only.
@MainActor
final class ProviderErrorTextTests: XCTestCase {
    override func tearDown() async throws { CharHTTPStub.deactivate() }

    private let model = LLMModel(id: "gemini-2.5-flash", displayName: "gemini-2.5-flash", provider: "Gemini")

    private func geminiError(_ reply: CharHTTPStub.Reply, stream: Bool) async -> Senko.LLMError? {
        CharHTTPStub.activate([reply])
        nonisolated(unsafe) let provider = GeminiProvider(apiKey: "test-key-123", model: model)
        do {
            if stream {
                let chunks = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "my private prompt")],
                                                              systemPrompt: nil, maxTokens: 5, temperature: nil)
                for try await _ in chunks {}
            } else {
                _ = try await provider.sendMessage(messages: [LLMMessage(role: .user, content: "my private prompt")],
                                                   systemPrompt: nil, maxTokens: 5, temperature: nil)
            }
            return nil
        } catch { return error as? Senko.LLMError }
    }

    private func text(_ error: Senko.LLMError?) -> String {
        switch error {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return String(describing: error)
        }
    }

    // MARK: Gemini

    func testGeminiShowsTheDocumentedErrorMessageWithItsStatus() async {
        let body = #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}"#
        for stream in [false, true] {
            let error = await geminiError(.json(400, body), stream: stream)
            XCTAssertEqual(text(error), "Gemini API error 400: API key not valid. Please pass a valid API key.", "stream=\(stream)")
        }
        let array = #"[{"error":{"code":403,"message":"Permission denied.","status":"PERMISSION_DENIED"}}]"#
        guard case .invalidAPIKey(let detail)? = await geminiError(.json(403, array), stream: true) else { return XCTFail("auth expected") }
        XCTAssertEqual(detail, "Gemini HTTP 403: Permission denied.")
    }

    func testGeminiNeverShowsARawBody() async {
        let proxy = "<html>Blocked by proxy 10.0.0.7 for request containing: my private prompt</html>"
        for (status, stream) in [(400, false), (400, true), (401, false), (503, true), (404, false)] {
            let shown = text(await geminiError(.json(status, proxy), stream: stream))
            XCTAssertFalse(shown.contains("private prompt"), "\(status) stream=\(stream): \(shown)")
            XCTAssertFalse(shown.contains("10.0.0.7"), shown)
            XCTAssertTrue(shown.hasSuffix(" \(status)"), shown)
        }
    }

    func testGeminiMessageIsCappedAndMasked() async {
        let long = String(repeating: "x", count: 900)
        let body = #"{"error":{"code":400,"message":"key AIzaSyMadeUpMadeUpMadeUp123 at https://u:p@relay.example/v1?key=test-key-123 \#(long)"}}"#
        let shown = text(await geminiError(.json(400, body), stream: false))
        XCTAssertFalse(shown.contains("MadeUpMadeUp"), shown)
        XCTAssertFalse(shown.contains("test-key-123"), shown)
        XCTAssertFalse(shown.contains("u:p@"), shown)
        XCTAssertTrue(shown.contains("https://•••@relay.example/v1?key=•••"), shown)
        XCTAssertLessThanOrEqual(shown.count, "Gemini API error 400: ".count + 300)
    }

    func testGeminiContextRejectionStillCompacts() async {
        let body = #"{"error":{"code":400,"message":"The input token count (1200000) exceeds the maximum number of tokens allowed (1048576).","status":"INVALID_ARGUMENT"}}"#
        let error = await geminiError(.json(400, body), stream: false)
        XCTAssertEqual(error?.isContextTooLarge, true, text(error))
    }

    // MARK: Mirror test

    private final class DetailedRefusal: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost, userInfo: [
                NSLocalizedDescriptionKey: "Could not connect through https://made-up:pass@proxy.internal:8080/login?ticket=abc123",
            ]))
        }
        override func stopLoading() {}
    }

    func testMirrorTestMasksAddressesInTheErrorText() async throws {
        let mirror = try XCTUnwrap(MirrorEntry.allMirrors.first)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DetailedRefusal.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let result = await MirrorSpeedTestViewModel.measure(mirror, session: session)
        let shown = try XCTUnwrap(result.error)
        XCTAssertFalse(shown.contains("made-up:pass"), shown)
        XCTAssertFalse(shown.contains("abc123"), shown)
        XCTAssertTrue(shown.contains("https://•••@proxy.internal:8080/login?ticket=•••"), shown)
    }
}
