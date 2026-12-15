import XCTest
@testable import Senko

/// `StreamConsumer` reading real `AsyncThrowingStream`s into a recording sink.
@MainActor
final class StreamConsumerTests: XCTestCase {
    private typealias S = AgentScript

    private final class RecordingSink: StreamEffectSink, @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        private var blocks = 0
        var log: [String] { lock.withLock { names } }

        func perform(_ effect: StreamEffect) async -> StreamAnswer? {
            lock.withLock {
                switch effect {
                case .openTextBlock, .openThinkingBlock:
                    names.append(effect.label)
                    blocks += 1
                    return .block(blocks - 1)
                case .openToolBlock:
                    names.append(effect.label)
                    blocks += 1
                    return nil
                case .completeTool:
                    names.append(effect.label)
                    return .block(blocks - 1)
                case .askSpeechEnabled:
                    return .speechEnabled(false)
                case .previewTool:
                    names.append(effect.label)
                    return .previewApplied(true)
                default:
                    names.append(effect.label)
                    return nil
                }
            }
        }
    }

    private func consumer(_ sink: RecordingSink) -> StreamConsumer<RecordingSink> {
        StreamConsumer(sink: sink, diagnostics: StreamDiagnostics(session: "s", provider: "p", model: "m",
                                                                   appState: { "active" }))
    }

    private func stream(_ events: [AgentStreamEvent], error: Error? = nil) -> AsyncThrowingStream<AgentStreamEvent, Error> {
        AsyncThrowingStream { c in
            events.forEach { c.yield($0) }
            c.finish(throwing: error)
        }
    }

    func testCleanStreamReturnsTheResult() async throws {
        let sink = RecordingSink()
        let result = try await consumer(sink).consume(stream(S.text("Hi") + S.tool("t", "x", ["a": 1]) + [S.toolUse]))
        XCTAssertEqual(result.stopReason, .toolUse)
        XCTAssertEqual(result.toolEntries.map(\.id), ["t"])
        XCTAssertEqual(result.toolEntries.first?.blockIdx, 1)
        XCTAssertEqual(sink.log, ["dismiss", "openText", "render", "dismiss", "beforeTool", "openTool", "preview",
                                  "complete", "meta"])
    }

    func testStreamErrorPropagatesWithoutFinishing() async {
        let sink = RecordingSink()
        do {
            _ = try await consumer(sink).consume(stream(S.text("x"), error: URLError(.timedOut)))
            XCTFail("expected the stream error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        XCTAssertFalse(sink.log.contains("final"), "only a cancellation renders the final text")
    }

    func testCancellationRendersOpenTextThenThrows() async {
        let sink = RecordingSink()
        let held = AsyncThrowingStream<AgentStreamEvent, Error> { c in
            S.text("Partial").forEach { c.yield($0) }
        }
        let reader = consumer(sink)
        let task = Task { @MainActor in try await reader.consume(held) }
        for _ in 0..<200 where !sink.log.contains("render") { try? await Task.sleep(nanoseconds: 5_000_000) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(sink.log.last, "final")
    }

    nonisolated func testStallTimeoutIsTwoMinutes() {
        XCTAssertEqual(StreamConsumer<RecordingSink>.stallTimeout, 120)
    }
}

private extension StreamEffect {
    var label: String {
        switch self {
        case .dismissAwaitingIndicator: return "dismiss"
        case .sealThinkingBlock: return "seal"
        case .openTextBlock: return "openText"
        case .pushTextBeforeTool: return "beforeTool"
        case .openToolBlock: return "openTool"
        case .askSpeechEnabled: return "askSpeech"
        case .clearPreviousSpeech: return "clearSpeech"
        case .feedSpeech: return "feed"
        case .pushStreamingText: return "render"
        case .previewTool: return "preview"
        case .completeTool: return "complete"
        case .recordToolMetadata: return "meta"
        case .openThinkingBlock: return "openThinking"
        case .appendThinking: return "think"
        case .publishThinking: return "publishThinking"
        case .setThinkingContent: return "thinkingContent"
        case .pushFinalText: return "final"
        }
    }
}
