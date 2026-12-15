import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

func responsesLine(_ type: String, _ fields: [String: Any] = [:]) throws -> String {
    var event = fields; event["type"] = type
    return "data: " + String(decoding: try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]), as: UTF8.self)
}
func responsesEventText(_ event: AgentStreamEvent) -> String {
    func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "INVALID"
    }
    switch event {
    case .contentBlockStart(.text): return "start:text"
    case .contentBlockStart(.toolUse(let id, let name)): return "start:tool:\(id):\(name)"
    case .textDelta(let text): return "text:\(text)"
    case .thinkingDelta(let text): return "think:\(text)"
    case .reasoningContent(let text): return "reasoning:\(text)"
    case .toolInputDelta(let name, let text, _): return "input:\(name):\(text)"
    case .toolCallComplete(let id, let name, let args, let metadata):
        return "complete:\(id):\(name):\(json(args)):\(metadata == nil ? "nil" : "metadata")"
    case .usage(let usage):
        return "usage:\(usage.inputTokens):\(usage.outputTokens):\(usage.cacheCreationInputTokens.map(String.init) ?? "nil"):\(usage.cacheReadInputTokens.map(String.init) ?? "nil")"
    case .done(let reason): return "done:\(reason)"
    case .reasoningEcho(let echo):
        let items: [[String: Any]] = echo.items.map { item in
            switch item {
            case .openaiReasoning(let id, let encrypted, let summary):
                return ["id": id, "encrypted": encrypted as Any? ?? NSNull(), "summary": summary]
            }
        }
        return "echo:\(echo.providerKind):\(echo.modelId):\(json(items))"
    }
}

final class OpenAIResponsesStreamDecoderTests: XCTestCase {
    private func decode(_ lines: [String], enabled: Bool = true) throws -> [String] {
        var decoder = OpenAIResponsesStreamDecoder(thinkingEnabled: enabled, modelID: "model", providerKind: "family")
        var events: [String] = []
        for line in lines { try decoder.consume(line, emit: { events.append(responsesEventText($0)) }) }
        return events
    }
    private func item(_ event: String, _ kind: String, _ fields: [String: Any] = [:]) throws -> String {
        var value = fields; value["type"] = kind
        return try responsesLine("response.output_item." + event, ["item": value])
    }
    private func completed(_ response: [String: Any] = [:]) throws -> String {
        try responsesLine("response.completed", ["response": response])
    }
    func testTextEventOpensBlockBeforeCheckingDeltaAndEmitsEmptyStrings() throws {
        let lines = try [responsesLine("response.output_text.delta"), responsesLine("response.output_text.delta", ["delta": ""]),
                         responsesLine("response.output_text.delta", ["delta": 1]), responsesLine("response.output_text.delta", ["delta": " hi "])]
        XCTAssertEqual(try decode(lines), ["start:text", "text:", "text: hi "])
    }
    func testRepeatedReasoningAnnouncementClearsTextWithoutMovingOrder() throws {
        let lines = try [item("added", "reasoning", ["id": "a"]), responsesLine("response.reasoning_text.delta", ["delta": "old"]),
                         item("added", "reasoning", ["id": "b"]), responsesLine("response.reasoning_summary_text.delta", ["delta": "second"]),
                         item("added", "reasoning", ["id": "a"]), responsesLine("response.reasoning_text.delta", ["delta": "new"]), completed()]
        XCTAssertEqual(try decode(lines), ["think:old", "think:second", "think:new", "reasoning:new\n\nsecond", "done:endTurn"])
    }
    func testReasoningDoneOnlyClearsMatchingFallbackAndOrphansStillStream() throws {
        let lines = try [item("added", "reasoning", ["id": "a"]), item("done", "reasoning", ["id": "other"]),
                         responsesLine("response.reasoning_text.delta", ["delta": "kept"]), item("done", "reasoning", ["id": "a"]),
                         responsesLine("response.reasoning_text.delta", ["delta": "live-only"]),
                         responsesLine("response.reasoning_text.delta", ["item_id": "c", "delta": "explicit"]), completed()]
        XCTAssertEqual(try decode(lines), ["think:kept", "think:live-only", "think:explicit", "reasoning:kept\n\nexplicit", "done:endTurn"])
    }
    func testMissingReasoningIDUsesEmptyKeyAndRepeatedAnnouncementDoesNotResetIt() throws {
        let lines = try [item("added", "reasoning"), responsesLine("response.reasoning_text.delta", ["delta": "a"]),
                         item("added", "reasoning"), responsesLine("response.reasoning_text.delta", ["delta": "b"]),
                         item("done", "reasoning"), responsesLine("response.reasoning_text.delta", ["delta": "orphan"]), completed()]
        XCTAssertEqual(try decode(lines), ["think:a", "think:b", "think:orphan", "reasoning:ab", "done:endTurn"])
    }
    func testThinkingOffStillAccumulatesTextForHistory() throws {
        let lines = try [responsesLine("response.reasoning_text.delta", ["item_id": "r", "delta": "kept"]), completed()]
        XCTAssertEqual(try decode(lines, enabled: false), ["reasoning:kept", "done:endTurn"])
    }
    func testFinalReplayUsesOutputOrderAndRetainsEmptyEncryptedAndSummaryStrings() throws {
        let output: [[String: Any]] = [
            ["type": "reasoning", "id": "b", "encrypted_content": "cipher", "summary": [["text": "s"], ["text": 2]]],
            ["type": "reasoning", "id": "a", "summary": [["text": ""]]],
            ["type": "reasoning", "id": "", "encrypted_content": ""],
            ["type": "reasoning", "id": "drop"], ["type": "reasoning", "encrypted_content": "no-id"],
            ["type": "message", "id": "not-reasoning", "encrypted_content": "x"]]
        XCTAssertEqual(try decode([completed(["output": output])]), [
            #"echo:family:model:[{"encrypted":"cipher","id":"b","summary":["s"]},{"encrypted":null,"id":"a","summary":[""]},{"encrypted":"","id":"","summary":[]}]"#,
            "done:endTurn"])
    }
    func testEncryptedOnlyItemCreatesNoThinkingOrAggregatedText() throws {
        let lines = try [item("added", "reasoning", ["id": "r"]), item("done", "reasoning", ["id": "r", "encrypted_content": "cipher"]),
                         completed(["output": [["type": "reasoning", "id": "r", "encrypted_content": "cipher"]]])]
        XCTAssertEqual(try decode(lines), [#"echo:family:model:[{"encrypted":"cipher","id":"r","summary":[]}]"#, "done:endTurn"])
    }
    func testToolItemsCompleteInWireOrderAndIgnoreFinalArguments() throws {
        let lines = try [item("added", "function_call", ["id": "b", "call_id": "cb", "name": "two"]),
                         item("added", "function_call", ["id": "a", "call_id": "ca", "name": "one"]),
                         responsesLine("response.function_call_arguments.delta", ["item_id": "b", "delta": "{\"x\":1}"]),
                         item("done", "function_call", ["id": "a", "arguments": "{\"ignored\":1}"]),
                         item("done", "function_call", ["id": "b"]), item("done", "function_call", ["id": "b"]), completed()]
        XCTAssertEqual(try decode(lines), ["start:tool:cb|b:two", "start:tool:ca|a:one", "input:two:{\"x\":1}",
                                          "complete:ca|a:one:{}:nil", "complete:cb|b:two:{\"x\":1}:nil", "done:toolUse"])
    }
    func testRepeatedToolStartResetsArgumentsAndReopensTextBlock() throws {
        let lines = try [responsesLine("response.output_text.delta", ["delta": "before"]),
                         item("added", "function_call", ["id": "x", "call_id": "old", "name": "old"]),
                         responsesLine("response.function_call_arguments.delta", ["item_id": "x", "delta": "bad"]),
                         item("added", "function_call", ["id": "x", "call_id": "new", "name": "new"]),
                         responsesLine("response.function_call_arguments.delta", ["item_id": "x", "delta": "{}"]),
                         item("done", "function_call", ["id": "x"]), responsesLine("response.output_text.delta", ["delta": "after"])]
        XCTAssertEqual(try decode(lines), ["start:text", "text:before", "start:tool:old|x:old", "input:old:bad", "start:tool:new|x:new",
                                          "input:new:{}", "complete:new|x:new:{}:nil", "start:text", "text:after"])
    }
    func testEmptyToolIDsAreAcceptedButMissingFieldsAndOrphanDeltasAreIgnored() throws {
        let lines = try [item("added", "function_call", ["id": "bad", "name": "missing-call-id"]),
                         responsesLine("response.function_call_arguments.delta", ["item_id": "bad", "delta": "{}"]),
                         item("added", "function_call", ["id": "", "call_id": "", "name": ""]),
                         responsesLine("response.function_call_arguments.delta", ["item_id": "", "delta": ""]),
                         item("done", "function_call", ["id": ""])]
        XCTAssertEqual(try decode(lines), ["start:tool:|:", "input::", "complete:|::{}:nil"])
    }
    func testDoneAndEOFDoNotSynthesizeCompletionOrFlushPendingTools() throws {
        let tool = try item("added", "function_call", ["id": "i", "call_id": "c", "name": "f"])
        XCTAssertEqual(try decode([tool]), ["start:tool:c|i:f"])
        XCTAssertEqual(try decode([tool, "data: [DONE]", completed()]), ["start:tool:c|i:f"])
        XCTAssertEqual(try decode([tool, completed(), completed(), "data: [DONE]"]), ["start:tool:c|i:f", "done:toolUse", "done:toolUse"])
    }
    func testCompletedStopPriorityAndFallbackDetails() throws {
        for tools in [false, true] {
            for (response, expected) in [([String: Any](), "endTurn"),
                (["status": "incomplete", "incomplete_details": ["reason": "content_filter"]], "refusal"),
                (["status": "incomplete", "stop_reason": "", "incomplete_details": ["reason": "content_filter"]], "maxTokens"),
                (["status": "incomplete"], "maxTokens"), (["status": "failed"], "endTurn")] {
                var lines: [String] = []
                if tools { lines.append(try item("added", "function_call", ["id": "i", "call_id": "c", "name": "f"])) }
                lines.append(try completed(response))
                XCTAssertEqual(try decode(lines).last, "done:\(tools ? "toolUse" : expected)")
            }
        }
    }
    func testUsageDefaultCacheNegativeAndOverflowCases() throws {
        for (total, cached, expected) in [(10, 3, 7), (1, 8, 1), (10, -1, 11), (Int.min, 1, Int.min), (Int.max, -1, Int.max)] {
            let usage: [String: Any] = ["input_tokens": total, "output_tokens": 2,
                                       "input_tokens_details": ["cached_tokens": cached, "cache_creation_input_tokens": 99]]
            XCTAssertEqual(try decode([completed(["usage": usage])]), ["usage:\(expected):2:nil:\(cached)", "done:endTurn"])
        }
        XCTAssertEqual(try decode([completed(["usage": [:]])]), ["usage:0:0:nil:nil", "done:endTurn"])
    }
    func testFailureClassificationAndDefaults() throws {
        for (code, transient) in [("server_error", true), ("rate_limit_exceeded", true), ("context_too_large", false), ("other", false)] {
            XCTAssertThrowsError(try decode([responsesLine("response.failed", ["response": ["error": ["code": code, "message": "bad"]]])])) { error in
                guard let error = error as? LLMError else { return XCTFail("Wrong error") }
                XCTAssertEqual(error.isRetryable, transient)
                switch error {
                case .transientError(let message), .providerError(let message): XCTAssertEqual(message, "[\(code)] bad")
                default: XCTFail("Wrong classification")
                }
            }
        }
        XCTAssertThrowsError(try decode([responsesLine("response.failed")])) { error in
            guard case LLMError.providerError(let message) = error else { return XCTFail("Wrong error") }
            XCTAssertEqual(message, "[unknown] response.failed with no error detail")
        }
    }
    func testIncompleteIsAnErrorIncludingContentFilterAndTokenLimitAdvice() throws {
        for reason in ["content_filter", "max_output_tokens", "other"] {
            XCTAssertThrowsError(try decode([responsesLine("response.incomplete", ["response": ["incomplete_details": ["reason": reason]]])])) { error in
                guard case LLMError.providerError(let message) = error else { return XCTFail("Wrong error") }
                XCTAssertEqual(message, "Response ended incomplete (reason: \(reason))" + (reason == "max_output_tokens"
                    ? " — output hit max_output_tokens; raise the model's Max Output Tokens or shorten the request." : ""))
            }
        }
    }
    func testFramingUnknownTypesMalformedDataAndTopLevelErrorAreIgnored() throws {
        XCTAssertEqual(try decode([":ping", "event: message", "data: broken", "data: []", #"data:{"error":{"message":"ignored"}}"#,
                                  #"data:{"type":"unknown"}"#, "DATA: [DONE]", "data: [DONE] "]), [])
        XCTAssertEqual(try decode([#"data:{"type":"response.completed"}"#]), ["done:endTurn"])
    }
    func testDiagnosticOrderingAndCompletedReceiptMetadata() throws {
        var decoder = OpenAIResponsesStreamDecoder(thinkingEnabled: false, modelID: "model", providerKind: "family")
        var observed: [String] = []
        try decoder.consume(try responsesLine("response.reasoning_text.delta", ["item_id": "r", "delta": "summary"]), emit: { _ in })
        let response: [String: Any] = ["status": "incomplete", "stop_reason": "content_filter", "service_tier": "priority",
            "output": [["type": "reasoning", "id": "r", "encrypted_content": "cipher"]],
            "usage": ["input_tokens": 4, "output_tokens_details": ["reasoning_tokens": 9]]]
        try decoder.consume(try completed(response), emit: { observed.append(responsesEventText($0)) }, report: {
            switch $0 {
            case .completed(let status, let stop, let tier, let hasTools, let items, let tokens):
                XCTAssertEqual(status, "incomplete"); XCTAssertEqual(stop, "content_filter"); XCTAssertEqual(tier, "priority")
                XCTAssertFalse(hasTools); XCTAssertEqual(items, 1); XCTAssertEqual(tokens, 9); observed.append("receipt")
            case .refusal: observed.append("refusal")
            default: XCTFail("Unexpected diagnostic")
            }
        })
        XCTAssertEqual(observed, ["receipt", "reasoning:summary", #"echo:family:model:[{"encrypted":"cipher","id":"r","summary":[]}]"#,
                                  "usage:4:0:nil:nil", "refusal", "done:refusal"])
    }
    func testMalformedReplayEntriesAreDroppedWithoutDroppingValidItems() throws {
        let output: [[String: Any]] = [["type": "reasoning", "id": "bad", "summary": [1, ["text": "not-a-dictionary-array"]]],
                                      ["type": "reasoning", "id": "good", "summary": [["text": "kept"]]]]
        XCTAssertEqual(try decode([completed(["output": output])]), [#"echo:family:model:[{"encrypted":null,"id":"good","summary":["kept"]}]"#, "done:endTurn"])
    }
}
