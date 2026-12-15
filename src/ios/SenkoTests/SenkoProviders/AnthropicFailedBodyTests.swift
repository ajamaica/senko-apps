import Foundation
import XCTest
@testable import Senko

/// The body of a failed Anthropic response travels with its own request. Two
/// requests failing at the same time each show their own error text, never the
/// other's (which may echo another conversation).
@MainActor
final class AnthropicFailedBodyTests: XCTestCase {
    override func tearDown() async throws { CharHTTPStub.deactivate() }

    private func model() -> LLMModel { LLMModel(id: "claude-opus-4-7", displayName: "claude-opus-4-7", provider: "Anthropic") }

    private static func failure(_ message: String) -> Data {
        Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"\#(message)"}}"#.utf8)
    }

    private func message(_ error: Error?) -> String {
        guard let error = error as? Senko.LLMError else { return "not an LLMError: \(String(describing: error))" }
        switch error {
        case .providerError(let message), .transientError(let message), .invalidAPIKey(let message): return message
        default: return String(describing: error)
        }
    }

    /// Two failures in flight together: B's stream fails at its headers and its
    /// body lands a moment later; A's plain request is still receiving its body
    /// in pieces that are not text on their own. Through the old shared slot A
    /// got whatever the slot held at that moment and B got nothing.
    func testTwoOverlappingFailuresEachKeepTheirOwnBody() async throws {
        let bodyA = Self.failure("echo A \u{e9}")
        // Split inside the two-byte "é", so neither half is text on its own.
        let split = try XCTUnwrap(bodyA.firstIndex(of: 0xC3)) + 1
        let firstA = bodyA.prefix(upTo: split), restA = bodyA.suffix(from: split)
        CharHTTPStub.activate { captured, _ in
            if captured.bodyText.contains("conversation-A") {
                return .http(status: 400, headers: ["Content-Type": "application/json"],
                             chunks: [Data(firstA), Data(restA)], gap: 0.35)
            }
            return .http(status: 400, headers: ["Content-Type": "application/json"],
                         chunks: [Self.failure("echo B")], gap: 0.1)
        }
        nonisolated(unsafe) let providerA = AnthropicProvider(apiKey: "test-key-123", model: model())
        nonisolated(unsafe) let providerB = AnthropicProvider(apiKey: "test-key-123", model: model())

        async let errorA: Error? = {
            do {
                _ = try await providerA.sendMessage(messages: [LLMMessage(role: .user, content: "conversation-A")],
                                                    systemPrompt: nil, maxTokens: 5, temperature: nil)
                return nil
            } catch { return error }
        }()
        async let errorB: Error? = {
            do {
                let stream = try await providerB.streamMessage(messages: [LLMMessage(role: .user, content: "conversation-B")],
                                                               systemPrompt: nil, maxTokens: 5, temperature: nil)
                for try await _ in stream {}
                return nil
            } catch { return error }
        }()
        let (a, b) = await (errorA, errorB)

        XCTAssertEqual(CharHTTPStub.captured.count, 2)
        XCTAssertEqual(message(a), "[invalid_request_error] echo A \u{e9}")
        XCTAssertEqual(message(b), "[invalid_request_error] echo B")
    }

    /// Another request's failed body (here an OpenAI-compatible chat's, which
    /// echoes that chat's text) is never shown in an Anthropic chat whose own
    /// failure came first to the error mapper.
    func testAnotherRequestsFailedBodyNeverShowsInThisChat() async throws {
        let other = #"{"error":{"type":"invalid_request_error","message":"text from the other chat"}}"#
        CharHTTPStub.activate { captured, _ in
            captured.url.contains("openai") ? .json(400, other)
                : .http(status: 401, headers: ["Content-Type": "application/json"],
                        chunks: [Self.failure("invalid x-api-key")], gap: 0.3)
        }
        nonisolated(unsafe) let openAI = OpenAIProvider(apiKey: "test-key-123", customBaseURL: "https://api.openai.example")
        _ = try? await openAI.sendMessage(messages: [LLMMessage(role: .user, content: "other chat")], systemPrompt: nil,
                                          maxTokens: 5, temperature: nil)
        nonisolated(unsafe) let provider = AnthropicProvider(apiKey: "test-key-123", model: model())
        var caught: Error?
        do {
            let stream = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "this chat")],
                                                          systemPrompt: nil, maxTokens: 5, temperature: nil)
            for try await _ in stream {}
        } catch { caught = error }
        XCTAssertEqual(CharHTTPStub.captured.count, 2)
        XCTAssertFalse(message(caught).contains("other chat"), message(caught))
        XCTAssertEqual(message(caught), "[invalid_request_error] invalid x-api-key")
    }

    /// A stream that fails on open waits for its body, so the message never
    /// depends on when the body arrives.
    func testStreamFailureWaitsForItsOwnLateBody() async throws {
        CharHTTPStub.activate([.http(status: 401, headers: ["Content-Type": "application/json"],
                                     chunks: [Self.failure("invalid x-api-key")], gap: 0.3)])
        nonisolated(unsafe) let provider = AnthropicProvider(apiKey: "test-key-123", model: model())
        var caught: Error?
        do {
            let stream = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "x")],
                                                          systemPrompt: nil, maxTokens: 5, temperature: nil)
            for try await _ in stream {}
        } catch { caught = error }
        guard case Senko.LLMError.invalidAPIKey(let detail)? = caught as? Senko.LLMError else {
            return XCTFail("\(String(describing: caught))")
        }
        XCTAssertEqual(detail, "[invalid_request_error] invalid x-api-key")
    }

    // MARK: Reading a failed stream's body (M1)

    private func streamOutcome(_ reply: CharHTTPStub.Reply, cancelAfter: TimeInterval?) async -> (Error?, Bool) {
        CharHTTPStub.activate([reply])
        nonisolated(unsafe) let provider = AnthropicProvider(apiKey: "test-key-123", model: model())
        final class Box: @unchecked Sendable { var error: Error? }
        let box = Box()
        let done = expectation(description: "the request ends")
        let task = Task {
            do {
                let stream = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "x")],
                                                              systemPrompt: nil, maxTokens: 5, temperature: nil)
                for try await _ in stream {}
            } catch { box.error = error }
            done.fulfill()
        }
        if let cancelAfter {
            try? await Task.sleep(nanoseconds: UInt64(cancelAfter * 1_000_000_000))
            task.cancel()
        }
        let finished = await XCTWaiter().fulfillment(of: [done], timeout: 5) == .completed
        if !finished { task.cancel() }
        return (box.error, finished)
    }

    func testReadingAFailedStreamsBodyStopsOnCancel() async {
        let (error, finished) = await streamOutcome(.hang(status: 401, headers: ["Content-Type": "application/json"],
                                                          chunks: [Data("{\"type\":\"error\",\n".utf8)]), cancelAfter: 0.5)
        XCTAssertTrue(finished, "Stop ends the read")
        guard case Senko.LLMError.cancelled? = error as? Senko.LLMError else { return XCTFail("\(String(describing: error))") }
        let deadline = Date().addingTimeInterval(2)
        while CharHTTPStub.stopCount == 0, Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertGreaterThan(CharHTTPStub.stopCount, 0, "the network request is stopped too")
    }

    func testAFailedStreamsBodyIsBoundedByBytesNotLines() async {
        let endless = Data(String(repeating: "x", count: 200_000).utf8) // one line, never ended
        let (error, finished) = await streamOutcome(.hang(status: 400, headers: ["Content-Type": "application/json"],
                                                          chunks: [endless]), cancelAfter: nil)
        XCTAssertTrue(finished, "the read stops at the byte limit")
        XCTAssertEqual(message(error), "HTTP 400")
    }
}
