import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class OpenAIResponsesStreamTransportTests: XCTestCase {
    private enum Failure: Error { case source, mapped }
    private func source(_ lines: [String], error: Error? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { c in
            for line in lines { c.yield(line) }
            c.finish(throwing: error)
        }
    }
    private func stream(_ lines: [String], error: Error? = nil,
                        map: @escaping (Error) -> Error = { $0 }) -> AsyncThrowingStream<AgentStreamEvent, Error> {
        OpenAIResponsesStream.events(from: source(lines, error: error), thinkingEnabled: true,
                                     modelID: "model", providerKind: "family", report: { _ in }, mapError: map)
    }
    private func collect(_ stream: AsyncThrowingStream<AgentStreamEvent, Error>) async throws -> [String] {
        var result: [String] = []
        for try await event in stream { result.append(responsesEventText(event)) }
        return result
    }
    func testDoneStopsTransportButCompletedAllowsLaterEvents() async throws {
        let lines = try [responsesLine("response.completed"), responsesLine("response.output_text.delta", ["delta": "later"]),
                         responsesLine("response.completed"), "data: [DONE]", responsesLine("response.output_text.delta", ["delta": "ignored"])]
        let result = try await collect(stream(lines))
        XCTAssertEqual(result, ["done:endTurn", "start:text", "text:later", "done:endTurn"])
        let onlyDone = try await collect(stream(["data: [DONE]"]))
        XCTAssertTrue(onlyDone.isEmpty)
    }
    func testSourceErrorMapsAfterEarlierEvents() async throws {
        let mapped = expectation(description: "source error mapping")
        let output = stream([try responsesLine("response.output_text.delta", ["delta": "partial"])], error: Failure.source) { error in
            guard case Failure.source = error else { XCTFail("Wrong source error"); return error }
            mapped.fulfill(); return Failure.mapped
        }
        var events: [String] = []
        do {
            for try await event in output { events.append(responsesEventText(event)) }
            XCTFail("Missing error")
        } catch { guard case Failure.mapped = error else { return XCTFail("Wrong mapped error") } }
        XCTAssertEqual(events, ["start:text", "text:partial"])
        await fulfillment(of: [mapped], timeout: 5)
    }
    func testTransientProviderFailureReachesMapperWithItsClassification() async throws {
        let mapped = expectation(description: "provider error mapping")
        let output = stream([try responsesLine("response.failed", ["response": ["error": ["code": "rate_limit_exceeded", "message": "later"]]])]) { error in
            guard case LLMError.transientError(let message) = error else { XCTFail("Wrong classification"); return error }
            XCTAssertEqual(message, "[rate_limit_exceeded] later"); mapped.fulfill(); return Failure.mapped
        }
        do { _ = try await collect(output); XCTFail("Missing error") }
        catch { guard case Failure.mapped = error else { return XCTFail("Wrong mapped error") } }
        await fulfillment(of: [mapped], timeout: 5)
    }
    func testIncompletePreservesPartialTextBeforeError() async throws {
        let output = stream(try [responsesLine("response.output_text.delta", ["delta": "partial"]),
                                responsesLine("response.incomplete", ["response": ["incomplete_details": ["reason": "content_filter"]]])])
        var events: [String] = []
        do {
            for try await event in output { events.append(responsesEventText(event)) }
            XCTFail("Missing incomplete error")
        } catch {
            guard case LLMError.providerError(let message) = error else { return XCTFail("Wrong error") }
            XCTAssertEqual(message, "Response ended incomplete (reason: content_filter)")
        }
        XCTAssertEqual(events, ["start:text", "text:partial"])
    }
    func testEOFDoesNotCompletePendingTool() async throws {
        let result = try await collect(stream([try responsesLine("response.output_item.added", ["item": ["type": "function_call", "id": "i", "call_id": "c", "name": "f"]])]))
        XCTAssertEqual(result, ["start:tool:c|i:f"])
    }
    func testConcurrentStreamsKeepReasoningAndReplayMetadataIsolated() async throws {
        try await withThrowingTaskGroup(of: (Int, [String]).self) { group in
            for index in 0..<64 {
                let lines = try [responsesLine("response.reasoning_text.delta", ["item_id": "r", "delta": "text\(index)"]),
                                 responsesLine("response.completed", ["response": ["output": [["type": "reasoning", "id": "r", "encrypted_content": "cipher\(index)", "summary": [["text": "summary"]]]]]])]
                group.addTask {
                    let source = AsyncThrowingStream<String, Error> { c in
                        for line in lines { c.yield(line) }; c.finish()
                    }
                    let output = OpenAIResponsesStream.events(from: source, thinkingEnabled: true, modelID: "model\(index)",
                                                              providerKind: "family", report: { _ in }, mapError: { $0 })
                    var events: [String] = []
                    for try await event in output { events.append(responsesEventText(event)) }
                    return (index, events)
                }
            }
            for try await (index, events) in group {
                XCTAssertEqual(events, ["think:text\(index)", "reasoning:text\(index)",
                    #"echo:family:model\#(index):[{"encrypted":"cipher\#(index)","id":"r","summary":["summary"]}]"#, "done:endTurn"])
            }
        }
    }
    func testCancellationReachesPendingSourceRead() async throws {
        let first = expectation(description: "first text")
        let cancelled = expectation(description: "source cancelled")
        var input: AsyncThrowingStream<String, Error>.Continuation!
        let source = AsyncThrowingStream<String, Error> { input = $0 }
        input.onTermination = { if case .cancelled = $0 { cancelled.fulfill() } }
        defer { input.finish() }
        input.yield(try responsesLine("response.output_text.delta", ["delta": "first"]))
        let output = OpenAIResponsesStream.events(from: source, thinkingEnabled: true, modelID: "model", providerKind: "family",
                                                 report: { _ in }, mapError: { $0 })
        let consumer = Task {
            do { for try await event in output { if case .textDelta = event { first.fulfill() } } }
            catch { /* Cancellation may finish or throw, as in the original adapter. */ }
        }
        await fulfillment(of: [first], timeout: 5)
        consumer.cancel()
        await fulfillment(of: [cancelled], timeout: 5)
        await consumer.value
    }
}
