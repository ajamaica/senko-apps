import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class OpenAIResponsesHistoryEncoderTests: XCTestCase {
    private func encoder(vision: Bool = true, model: String = "model", provider: String = "openai-responses") -> OpenAIResponsesHistoryEncoder {
        .init(modelID: model, providerKind: provider, supportsImages: vision)
    }
    private func message(_ parts: [AgentContentPart], role: AgentMessage.Role = .assistant,
                         echo: ReasoningEcho? = nil) -> AgentMessage {
        .init(role: role, parts: parts, reasoningEcho: echo)
    }
    private func echo(_ items: [ReasoningEcho.Item], model: String = "model",
                      provider: String = "openai-responses") -> ReasoningEcho {
        .init(providerKind: provider, modelId: model, items: items)
    }
    private func equal(_ actual: [[String: Any]], _ expected: [[String: Any]],
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(NSArray(array: actual), NSArray(array: expected), file: file, line: line)
    }
    private func image(_ role: String, _ url: String) -> [String: Any] {
        ["role": role, "content": [["type": "input_image", "image_url": url]]]
    }
    private func tool(_ id: String, args: [String: Any] = [:]) -> AgentContentPart {
        .toolUse(id: id, name: "run", input: args)
    }

    func testEmptyHistoryAndEmptyMessagesProduceNoItems() {
        equal(encoder().encode([]), [])
        equal(encoder().encode([message([]), message([], role: .user)]), [])
    }

    func testTextPartsRemainSeparateIncludingEmptyTextAndRole() {
        equal(encoder().encode([message([.text(""), .text("one"), .text("two")], role: .user),
                                message([.text("reply")])]), [
            ["role": "user", "content": ""], ["role": "user", "content": "one"],
            ["role": "user", "content": "two"], ["role": "assistant", "content": "reply"],
        ])
    }

    func testReasoningAppearsBeforeAllPartsInOriginalOrder() {
        let replay = echo([.openaiReasoning(id: "r1", encryptedContent: "secret", summary: ["a", "", "b"]),
                           .openaiReasoning(id: "r2", encryptedContent: nil, summary: [])])
        let output = encoder().encode([message([.text("text"), tool("call|fc_item")], echo: replay)])
        equal(Array(output.prefix(3)), [
            ["type": "reasoning", "id": "r1", "encrypted_content": "secret",
             "summary": [["type": "summary_text", "text": "a"], ["type": "summary_text", "text": ""],
                         ["type": "summary_text", "text": "b"]]],
            ["type": "reasoning", "id": "r2", "summary": []],
            ["role": "assistant", "content": "text"],
        ])
        XCTAssertEqual(output[3]["type"] as? String, "function_call")
    }

    func testReplayCanExistWithoutContentParts() {
        let replay = echo([.openaiReasoning(id: "", encryptedContent: "", summary: [""])])
        equal(encoder().encode([message([], echo: replay)]), [
            ["type": "reasoning", "id": "", "summary": [["type": "summary_text", "text": ""]]],
        ])
    }

    func testNilAndEmptyEncryptionAreOmittedButWhitespaceSurvives() {
        let replay = echo([.openaiReasoning(id: "a", encryptedContent: nil, summary: []),
                           .openaiReasoning(id: "b", encryptedContent: "", summary: []),
                           .openaiReasoning(id: "c", encryptedContent: " ", summary: [])])
        let output = encoder().encode([message([], echo: replay)])
        XCTAssertNil(output[0]["encrypted_content"])
        XCTAssertNil(output[1]["encrypted_content"])
        XCTAssertEqual(output[2]["encrypted_content"] as? String, " ")
        XCTAssertTrue(output.allSatisfy { ($0["summary"] as? [[String: String]])?.isEmpty == true })
    }

    func testReplayRequiresAssistantAndMatchingModelAndProvider() {
        let item = ReasoningEcho.Item.openaiReasoning(id: "r", encryptedContent: "secret", summary: [])
        let histories = [
            message([.text("visible")], role: .user, echo: echo([item])),
            message([.text("visible")], echo: echo([item], model: "other")),
            message([.text("visible")], echo: echo([item], provider: "other")),
        ]
        let output = encoder().encode(histories)
        XCTAssertEqual(output.count, 3)
        XCTAssertTrue(output.allSatisfy { $0["type"] == nil && $0["content"] as? String == "visible" })
    }

    func testReplayUsesConfiguredProviderKindWithoutHardcodedFamily() {
        let replay = echo([.openaiReasoning(id: "r", encryptedContent: nil, summary: [])], model: "", provider: "custom")
        XCTAssertEqual(encoder(model: "", provider: "custom").encode([message([], echo: replay)]).count, 1)
        XCTAssertTrue(encoder().encode([message([], echo: replay)]).isEmpty)
    }

    func testCallAndResultShareFirstComponentOfDualId() {
        let output = encoder().encode([message([tool("call|fc_item|extra"),
            .toolResult(id: "call|different", name: "ignored", content: "done", isError: true)])])
        equal(output, [
            ["type": "function_call", "id": "fc_item|extra", "call_id": "call", "name": "run", "arguments": "{}"],
            ["type": "function_call_output", "call_id": "call", "output": "done"],
        ])
    }

    func testAbsentItemIdSynthesizesWithoutDiagnostic() {
        var diagnostics: [String] = []
        let output = encoder().encode([message([tool("call")])], reportInvalidItemID: { diagnostics.append($0) })
        XCTAssertEqual(output[0]["id"] as? String, "fc_syn_call")
        XCTAssertTrue(diagnostics.isEmpty)
    }

    func testInvalidPrefixAndEmptyCapturedIdProduceOrderedDiagnostics() {
        var diagnostics: [String] = []
        let output = encoder().encode([message(["", "fc", "FC_x", "fcx", "item"].map { tool("call|" + $0) })],
                                      reportInvalidItemID: { diagnostics.append($0) })
        XCTAssertEqual(diagnostics, ["", "fc", "FC_x", "fcx", "item"])
        XCTAssertTrue(output.allSatisfy { $0["id"] as? String == "fc_syn_call" })
    }

    func testLiteralFcPrefixIncludingBarePrefixIsReused() {
        var diagnostics: [String] = []
        let output = encoder().encode([message([tool("c|fc_"), tool("c|fc_x")])],
                                      reportInvalidItemID: { diagnostics.append($0) })
        XCTAssertEqual(output.compactMap { $0["id"] as? String }, ["fc_", "fc_x"])
        XCTAssertTrue(diagnostics.isEmpty)
    }

    func testEmptyAndLeadingTrailingPipeComponents() {
        var diagnostics: [String] = []
        let output = encoder().encode([message(["", "|", "|fc_x", "call|", "||"].map { tool($0) })],
                                      reportInvalidItemID: { diagnostics.append($0) })
        XCTAssertEqual(output.compactMap { $0["call_id"] as? String }, ["", "", "", "call", ""])
        XCTAssertEqual(output.compactMap { $0["id"] as? String }, ["fc_syn_", "fc_syn_", "fc_x", "fc_syn_call", "fc_syn_"])
        XCTAssertEqual(diagnostics, ["", "", "|"])
    }

    func testIdCapsAndSyntheticSuffixOperateOnGraphemes() {
        let raw = String(repeating: "👩🏽‍💻", count: 80)
        let captured = "fc_" + String(repeating: "é", count: 80)
        let output = encoder().encode([message([tool(raw), tool(raw + "|" + captured),
                        .toolResult(id: raw + "|ignored", name: "", content: "", isError: false)])])
        XCTAssertEqual(output[0]["call_id"] as? String, String(raw.prefix(64)))
        XCTAssertEqual(output[0]["id"] as? String, "fc_syn_" + String(raw.prefix(64).suffix(24)))
        XCTAssertEqual(output[1]["id"] as? String, String(captured.prefix(64)))
        XCTAssertEqual(output[2]["call_id"] as? String, String(raw.prefix(64)))
    }

    func testInvalidIdDiagnosticReceivesCappedValue() {
        let raw = String(repeating: "x", count: 80)
        var diagnostics: [String] = []
        _ = encoder().encode([message([tool("c|" + raw)])], reportInvalidItemID: { diagnostics.append($0) })
        XCTAssertEqual(diagnostics, [String(raw.prefix(64))])
    }

    func testNestedArgumentsRoundTripAsJsonString() throws {
        let arguments: [String: Any] = ["nested": ["flag": true, "array": [1, NSNull(), "é"]], "n": -9, "empty": []]
        let output = encoder().encode([message([tool("c", args: arguments)])])
        let encoded = try XCTUnwrap(output[0]["arguments"] as? String)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any])
        XCTAssertEqual(NSDictionary(dictionary: decoded), NSDictionary(dictionary: arguments))
    }

    func testInvalidJsonArgumentsFallBackToEmptyObject() {
        for invalid in [Double.nan, .infinity, -.infinity] {
            let output = encoder().encode([message([tool("c", args: ["bad": invalid])])])
            XCTAssertEqual(output[0]["arguments"] as? String, "{}")
        }
    }

    func testNestedInvalidFoundationValuesUseFallbackAndStillReportInvalidId() {
        for invalid in [Date(timeIntervalSince1970: 0), Data([1]), Double.nan] as [Any] {
            var diagnostics: [String] = []
            let output = encoder().encode([message([tool("c|invalid", args: ["nested": ["array": [invalid]]])])],
                                          reportInvalidItemID: { diagnostics.append($0) })
            XCTAssertEqual(output[0]["arguments"] as? String, "{}")
            XCTAssertEqual(output[0]["id"] as? String, "fc_syn_c")
            XCTAssertEqual(diagnostics, ["invalid"])
        }
    }

    func testDirectImagesUseMessageRoleMimeAndBytes() {
        let data = Data([0, 1, 255])
        equal(encoder().encode([message([.imageData(data: data, mimeType: "image/png")], role: .user),
                                message([.imageData(data: data, mimeType: "image/custom")])]), [
            image("user", "data:image/png;base64,AAH/"),
            image("assistant", "data:image/custom;base64,AAH/"),
        ])
    }

    func testToolImageFollowsOutputAsSyntheticUserMessage() {
        let part = AgentContentPart.toolResult(id: "c|fc_x", name: "ignored", content: "out", isError: true,
                                               imageData: Data([1, 2]), imageMimeType: nil,
                                               pageURL: "https://example.invalid", imageLinuxPath: "/tmp/ignored")
        equal(encoder().encode([message([part, .text("after")])]), [
            ["type": "function_call_output", "call_id": "c", "output": "out"],
            image("user", "data:image/jpeg;base64,AQI="), ["role": "assistant", "content": "after"],
        ])
    }

    func testVisionDisabledDropsImagesWithoutTextPlaceholders() {
        let parts: [AgentContentPart] = [.imageData(data: Data([1]), mimeType: "image/png", linuxPath: "/a"),
            .toolResult(id: "c", name: "", content: "out", isError: false, imageData: Data([2])),
            .text("text")]
        equal(encoder(vision: false).encode([message(parts)]), [
            ["type": "function_call_output", "call_id": "c", "output": "out"],
            ["role": "assistant", "content": "text"],
        ])
    }

    func testEmptyImageBytesAndExplicitEmptyMimeArePreserved() {
        let parts: [AgentContentPart] = [.imageData(data: Data(), mimeType: ""),
            .toolResult(id: "", name: "", content: "", isError: false, imageData: Data(), imageMimeType: "")]
        equal(encoder().encode([message(parts)]), [
            image("assistant", "data:;base64,"),
            ["type": "function_call_output", "call_id": "", "output": ""],
            image("user", "data:;base64,"),
        ])
    }

    func testNilToolImageDoesNotCreateSyntheticMessage() {
        let parts: [AgentContentPart] = [.toolResult(id: "c", name: "", content: "out", isError: false,
                                                   imageData: nil, imageMimeType: "image/png")]
        XCTAssertEqual(encoder().encode([message(parts)]).count, 1)
    }

    func testInterruptedAndDisplayOnlyFieldsDoNotChangeWireItems() {
        var original = message([.text("text"), tool("c"), .toolResult(id: "c", name: "", content: "out", isError: false)])
        let expected = encoder().encode([original])
        original.isInterrupted = true
        original.reasoningContent = "\u{FEFF}encrypted display summary"
        original.dbMessageId = "db-id"
        equal(encoder().encode([original]), expected)
    }

    func testUnicodeIdSpellingIsPreserved() {
        let id = "e\u{301}|fc_e\u{301}"
        let output = encoder().encode([message([tool(id)])])
        XCTAssertEqual(Array((output[0]["call_id"] as! String).utf8), Array("e\u{301}".utf8))
        XCTAssertEqual(Array((output[0]["id"] as! String).utf8), Array("fc_e\u{301}".utf8))
    }

    func testRepeatedEncodingDoesNotRetainPriorReplayOrVisionContext() {
        let replay = echo([.openaiReasoning(id: "r", encryptedContent: "secret", summary: [])])
        let input = [message([.imageData(data: Data(), mimeType: "image/png")], echo: replay)]
        for _ in 0..<20 {
            XCTAssertEqual(encoder().encode(input).count, 2)
            XCTAssertEqual(encoder(vision: false, model: "other").encode(input).count, 0)
        }
    }
}
