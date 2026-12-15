import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

// Canonical event recorder shared with transport tests. Uses the real event enum.
func chatStreamEventText(_ event: AgentStreamEvent) -> String {
    switch event {
    case .contentBlockStart(.text): return "start:text"
    case .contentBlockStart(.toolUse(let id, let name)): return "start:tool:\(id):\(name)"
    case .textDelta(let text): return "text:\(text)"
    case .thinkingDelta(let text): return "think:\(text)"
    case .reasoningContent(let text): return "reasoning:\(text)"
    case .toolInputDelta(let name, let args, _): return "input:\(name):\(args)"
    case .toolCallComplete(let id, let name, let args, let metadata):
        let json = (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "INVALID"
        return "complete:\(id):\(name):\(json):\(metadata == nil ? "nil" : "metadata")"
    case .usage(let u): return "usage:\(u.inputTokens):\(u.outputTokens):\(u.cacheCreationInputTokens.map(String.init) ?? "nil"):\(u.cacheReadInputTokens.map(String.init) ?? "nil")"
    case .done(let reason): return "done:\(reason)"
    case .reasoningEcho: return "UNEXPECTED_ECHO"
    }
}

func chatStreamLine(_ delta: [String: Any] = [:], finish: String? = nil, usage: [String: Any]? = nil) throws -> String {
    var choice: [String: Any] = ["delta": delta]
    if let finish { choice["finish_reason"] = finish }
    var event: [String: Any] = ["choices": [choice]]
    if let usage { event["usage"] = usage }
    return "data: " + String(decoding: try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]), as: UTF8.self)
}

final class OpenAIChatStreamDecoderTests: XCTestCase {
    private func decode(_ lines: [String], enabled: Bool = true, field: String? = nil) throws -> [String] {
        var decoder = OpenAIChatStreamDecoder(thinkingEnabled: enabled, interleavedField: field), events: [String] = []
        for line in lines { try decoder.consume(line, emit: { events.append(chatStreamEventText($0)) }) }
        return events
    }
    func testUsageReasoningTextToolsAndFinishStayInOrder() throws {
        let line = try chatStreamLine(["reasoning_content": "r", "content": "hi", "tool_calls": [
            ["index": 0, "id": "a", "function": ["name": "f", "arguments": "{}"]]
        ]], finish: "tool_calls", usage: ["prompt_tokens": 10, "completion_tokens": 3])
        XCTAssertEqual(try decode([line]), ["usage:10:3:nil:nil", "think:r", "start:text", "text:hi", "start:tool:a:f", "input:f:{}", "complete:a:f:{}:nil", "reasoning:r", "done:toolUse"])
    }
    func testEmptyFinishDoesNotCompletePartialToolsAndEmptyIdsDoNotResetThem() throws {
        let a = try chatStreamLine(["tool_calls": [["index": 0, "id": "id", "function": ["name": "tool", "arguments": "{\"x\":"]]]], finish: "")
        let b = try chatStreamLine(["tool_calls": [["index": 0, "id": "", "function": ["name": "", "arguments": "1}"]]]], finish: "tool_calls")
        XCTAssertEqual(try decode([a,b]), ["start:tool:id:tool", "input:tool:{\"x\":", "input:tool:{\"x\":1}", "complete:id:tool:{\"x\":1}:nil", "done:toolUse"])
    }
    func testParallelToolsFinishInIndexOrderAndRepeatedStartResetsArguments() throws {
        let a = try chatStreamLine(["tool_calls": [
            ["index": 4, "id": "old", "function": ["name": "four", "arguments": "bad"]],
            ["index": -1, "id": "first", "function": ["name": "minus", "arguments": "{\"a\":1}"]],
            ["index": 4, "id": "new", "function": ["name": "four", "arguments": "{}"]]
        ]], finish: "stop")
        let results = try decode([a]).filter { $0.hasPrefix("complete:") }
        XCTAssertEqual(results, ["complete:first:minus:{\"a\":1}:nil", "complete:new:four:{}:nil"])
    }
    func testOrphanArgumentsAndIncompleteStartsAreIgnored() throws {
        let line = try chatStreamLine(["tool_calls": [["index": 0, "function": ["arguments": "{}"]],
            ["id": "missing-index", "function": ["name": "f"]], ["index": 1, "id": "id", "function": ["name": ""]]]], finish: "stop")
        XCTAssertEqual(try decode([line]), ["done:endTurn"])
    }
    func testToolBoundaryFlushesUndecidedTextBeforeToolStartAndNextTextReopensBlock() throws {
        let a = try chatStreamLine(["content": "<thin"])
        let b = try chatStreamLine(["tool_calls": [["index": 0, "id": "id", "function": ["name": "f"]]]])
        let c = try chatStreamLine(["content": "body"])
        XCTAssertEqual(try decode([a,b,c]), ["start:text", "text:<thin", "start:tool:id:f", "start:text", "text:body"])
    }
    func testEmptyReasoningIsPersistedWhenThinkingIsOff() throws {
        let line = try chatStreamLine(["reasoning_content": ""], finish: "stop")
        XCTAssertEqual(try decode([line], enabled: false), ["reasoning:", "done:endTurn"])
    }
    func testInterleavedFieldRetainsEnabledAndDuplicateFieldBehavior() throws {
        let line = try chatStreamLine(["reasoning_content": "a", "reasoning": "b", "custom": "c"], finish: "stop")
        XCTAssertEqual(try decode([line], field: "reasoning"), ["think:a", "think:b", "think:b", "reasoning:abb", "done:endTurn"])
        XCTAssertEqual(try decode([line], field: "reasoning_content"), ["think:a", "think:b", "reasoning:ab", "done:endTurn"])
        XCTAssertEqual(try decode([line], enabled: false, field: "custom"), ["reasoning:ab", "done:endTurn"])
    }
    func testInlineReasoningStillAccumulatesWithThinkingOff() throws {
        let line = try chatStreamLine(["content": "<think>hidden</think> answer "], finish: "stop")
        XCTAssertEqual(try decode([line], enabled: false), ["start:text", "text:answer", "reasoning:hidden", "done:endTurn"])
    }
    func testFinishReasonThenUsageThenDonePreservesBothDoneEvents() throws {
        let a = try chatStreamLine(["content": "text"], finish: "length")
        XCTAssertEqual(try decode([a, #"data:{"usage":{"prompt_tokens":2}}"#, "data: [DONE]"]), ["start:text", "text:text", "done:maxTokens", "usage:2:0:nil:nil", "done:endTurn"])
        XCTAssertEqual(try decode([try chatStreamLine(finish: "content_filter")]), ["done:refusal"])
    }
    func testDoneDoesNotCompleteUnfinishedToolArgumentsAndEOFDoesNotFlushPrefix() throws {
        let tool = try chatStreamLine(["tool_calls": [["index": 0, "id": "id", "function": ["name": "f", "arguments": "{}"]]]])
        XCTAssertEqual(try decode([tool, "data: [DONE]"]), ["start:tool:id:f", "input:f:{}", "done:toolUse"])
        XCTAssertEqual(try decode([try chatStreamLine(["content": "<thin"])]), [])
    }
    func testSSEFramingMalformedDataAndOnlyFirstChoice() throws {
        let first = #"data:{"choices":[{"delta":{"content":"a"}},{"delta":{"content":"ignored"}}]}"#
        XCTAssertEqual(try decode([":ping", "event: message", "DATA: {}", "data: broken", "data: []", first, "data: [DONE]", first]), ["start:text", "text:a", "done:endTurn"])
    }
    func testUsageCachePrecedenceNegativeResultAndOverflowFallback() throws {
        let cases: [([String: Any], String)] = [
            (["prompt_tokens": 10, "prompt_cache_hit_tokens": 2], "usage:8:0:nil:2"),
            (["prompt_tokens": 10, "prompt_cache_hit_tokens": 2, "prompt_tokens_details": ["cached_tokens": 3, "cache_creation_input_tokens": 7]], "usage:7:0:7:3"),
            (["prompt_tokens": 1, "prompt_cache_hit_tokens": 8], "usage:1:0:nil:8"),
            (["prompt_tokens": Int.min, "prompt_cache_hit_tokens": 1], "usage:\(Int.min):0:nil:1"),
            (["prompt_tokens": Int.max, "prompt_cache_hit_tokens": -1], "usage:\(Int.max):0:nil:-1")
        ]
        for (usage, expected) in cases { XCTAssertEqual(try decode([try chatStreamLine(usage: usage)]), [expected]) }
    }
    func testProviderErrorPrecedesUsageAndPreservesCodeAndMessage() throws {
        var decoder = OpenAIChatStreamDecoder(thinkingEnabled: false, interleavedField: nil), events: [String] = []
        XCTAssertThrowsError(try decoder.consume(#"data:{"error":{"message":"bad","code":429},"usage":{"prompt_tokens":1}}"#, emit: { events.append(chatStreamEventText($0)) })) { error in
            guard case LLMError.providerError(let message) = error else { return XCTFail("Wrong error") }
            XCTAssertEqual(message, "[429] bad")
        }
        XCTAssertTrue(events.isEmpty)
    }
    func testDiagnosticsPreserveEmptyArgumentsAndFinishOrdering() throws {
        var decoder = OpenAIChatStreamDecoder(thinkingEnabled: true, interleavedField: nil), observations: [String] = []
        let line = try chatStreamLine(["tool_calls": [["index": 0, "id": "id", "function": ["name": "f", "arguments": "[]"]]]], finish: "content_filter")
        try decoder.consume(line, emit: { observations.append(chatStreamEventText($0)) }, report: {
            switch $0 {
            case .finish: observations.append("diagnostic:finish")
            case .emptyArguments(let raw, let name, let id): observations.append("diagnostic:empty:\(raw):\(name):\(id)")
            case .refusal: observations.append("diagnostic:refusal")
            default: XCTFail("Unexpected diagnostic")
            }
        })
        XCTAssertEqual(observations, ["start:tool:id:f", "input:f:[]", "diagnostic:finish", "diagnostic:empty:[]:f:id", "complete:id:f:{}:nil", "diagnostic:refusal", "done:refusal"])
    }
    func testEmptyStreamDiagnosticsAreBoundedAndDedicatedReasoningSuppressesThem() throws {
        var decoder = OpenAIChatStreamDecoder(thinkingEnabled: true, interleavedField: nil)
        for i in 0..<10 { try decoder.consume(i == 0 ? String(repeating: "x", count: 241) : "data: bad", emit: { _ in XCTFail("Unexpected event") }) }
        var didReport = false
        decoder.reportEnd {
            guard case .emptyStream(let lines, let data, let preview) = $0 else { return XCTFail("Wrong diagnostic") }
            didReport = true
            XCTAssertEqual(lines, 10); XCTAssertEqual(data, 9)
            XCTAssertEqual(preview.components(separatedBy: " | ").count, 8)
            XCTAssertTrue(preview.hasPrefix(String(repeating: "x", count: 240) + "…"))
        }
        XCTAssertTrue(didReport)
        try decoder.consume(try chatStreamLine(["reasoning_content": ""]), emit: { _ in })
        decoder.reportEnd { _ in XCTFail("Dedicated reasoning suppresses empty-stream diagnostic") }
    }
}
