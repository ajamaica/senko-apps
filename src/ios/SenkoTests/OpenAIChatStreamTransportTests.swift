import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class OpenAIChatStreamTransportTests: XCTestCase {
    private enum Failure: Error { case source, mapped }
    private func source(_ lines: [String], error: Error? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish(throwing: error)
        }
    }
    private func collect(_ stream: AsyncThrowingStream<AgentStreamEvent, Error>) async throws -> [String] {
        var result: [String] = []
        for try await event in stream { result.append(chatStreamEventText(event)) }
        return result
    }
    func testActualAdapterStopsAtDoneAndKeepsEarlierFinishEvent() async throws {
        let lines = try [chatStreamLine(["content": "hello"], finish: "stop"), "data: [DONE]", chatStreamLine(["content": "ignored"])]
        let stream = OpenAIChatStream.events(from: source(lines), thinkingEnabled: false, interleavedField: nil,
            report: { _ in }, mapError: { $0 })
        let result = try await collect(stream)
        XCTAssertEqual(result, ["start:text", "text:hello", "done:endTurn", "done:endTurn"])
    }
    func testSourceFailureMapsAfterPreviouslyEmittedEvents() async throws {
        let mapped = expectation(description: "mapper receives source error")
        let stream = OpenAIChatStream.events(from: source([try chatStreamLine(["content": "partial"])], error: Failure.source),
            thinkingEnabled: false, interleavedField: nil, report: { _ in XCTFail("No EOF diagnostic on failure") },
            mapError: { error in
                guard case Failure.source = error else { XCTFail("Wrong source error"); return error }
                mapped.fulfill(); return Failure.mapped
            })
        var result: [String] = []
        do {
            for try await event in stream { result.append(chatStreamEventText(event)) }
            XCTFail("Missing mapped error")
        } catch { guard case Failure.mapped = error else { return XCTFail("Wrong mapped error") } }
        XCTAssertEqual(result, ["start:text", "text:partial"])
        await fulfillment(of: [mapped], timeout: 5)
    }
    func testProviderErrorFlowsThroughCallerErrorMapper() async throws {
        let mapped = expectation(description: "mapper receives provider error")
        let stream = OpenAIChatStream.events(from: source([#"data:{"error":{"message":"bad","code":400}}"#]),
            thinkingEnabled: false, interleavedField: nil, report: { _ in }, mapError: { error in
                guard case LLMError.providerError(let message) = error else { XCTFail("Wrong provider error"); return error }
                XCTAssertEqual(message, "[400] bad")
                mapped.fulfill(); return Failure.mapped
            })
        do { _ = try await collect(stream); XCTFail("Missing error") }
        catch { guard case Failure.mapped = error else { return XCTFail("Wrong mapped error") } }
        await fulfillment(of: [mapped], timeout: 5)
    }
    func testEOFDoesNotSynthesizeDoneOrFlushUndecidedPrefix() async throws {
        let report = expectation(description: "empty response diagnostic")
        let stream = OpenAIChatStream.events(from: source([try chatStreamLine(["content": "<thin"])]),
            thinkingEnabled: true, interleavedField: nil, report: {
                guard case .emptyStream(let lines, let data, _) = $0 else { return XCTFail("Wrong diagnostic") }
                XCTAssertEqual(lines, 1); XCTAssertEqual(data, 1); report.fulfill()
            }, mapError: { $0 })
        let result = try await collect(stream)
        XCTAssertTrue(result.isEmpty)
        await fulfillment(of: [report], timeout: 5)
    }
    func testEmptyTransportReportsZeroLines() async throws {
        let report = expectation(description: "empty transport diagnostic")
        let stream = OpenAIChatStream.events(from: source([]), thinkingEnabled: true, interleavedField: nil, report: {
            guard case .emptyStream(let lines, let data, let preview) = $0 else { return XCTFail("Wrong diagnostic") }
            XCTAssertEqual(lines, 0); XCTAssertEqual(data, 0); XCTAssertEqual(preview, ""); report.fulfill()
        }, mapError: { $0 })
        let result = try await collect(stream)
        XCTAssertTrue(result.isEmpty)
        await fulfillment(of: [report], timeout: 5)
    }
    func testConcurrentStreamsKeepTheirOwnTextAndReasoning() async throws {
        try await withThrowingTaskGroup(of: (Int, [String]).self) { group in
            for index in 0..<64 {
                let line = try chatStreamLine(["content": "<think>reason\(index)</think> body\(index) "], finish: "stop")
                group.addTask {
                    let input = AsyncThrowingStream<String, Error> { c in c.yield(line); c.finish() }
                    let stream = OpenAIChatStream.events(from: input, thinkingEnabled: true, interleavedField: nil,
                                                         report: { _ in }, mapError: { $0 })
                    var events: [String] = []
                    for try await event in stream { events.append(chatStreamEventText(event)) }
                    return (index, events)
                }
            }
            for try await (index, events) in group {
                XCTAssertEqual(events, ["think:reason\(index)", "start:text", "text:body\(index)",
                                        "reasoning:reason\(index)", "done:endTurn"])
            }
        }
    }

    func testCancellingConsumerCancelsPendingSourceRead() async throws {
        let firstText = expectation(description: "consumer saw text")
        let terminated = expectation(description: "source read cancelled")
        var input: AsyncThrowingStream<String, Error>.Continuation!
        let lines = AsyncThrowingStream<String, Error> { input = $0 }
        input.onTermination = { reason in
            if case .cancelled = reason { terminated.fulfill() }
        }
        defer { input.finish() }
        input.yield(try chatStreamLine(["content": "first"]))
        let stream = OpenAIChatStream.events(from: lines, thinkingEnabled: false, interleavedField: nil,
                                            report: { _ in }, mapError: { $0 })
        let consumer = Task {
            do {
                for try await event in stream {
                    if case .textDelta = event { firstText.fulfill() }
                }
            } catch { /* AsyncThrowingStream may finish or throw on cancellation. */ }
        }
        await fulfillment(of: [firstText], timeout: 5)
        consumer.cancel()
        await fulfillment(of: [terminated], timeout: 5)
        await consumer.value
    }
}
