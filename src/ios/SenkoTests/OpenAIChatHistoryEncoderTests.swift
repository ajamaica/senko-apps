import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class OpenAIChatHistoryEncoderTests: XCTestCase {
    private func encoder(vision: Bool = true, include: Bool = false, placeholder: Bool = false,
                         forbid: Bool = false) -> OpenAIChatHistoryEncoder {
        .init(supportsImages: vision, includeReasoning: include, injectReasoningPlaceholder: placeholder,
              forbidReasoningField: forbid, encryptedReasoningMarker: "\u{FEFF}", maximumIDLength: 40)
    }
    private func message(_ parts: [AgentContentPart], role: AgentMessage.Role = .assistant,
                         reasoning: String? = nil) -> AgentMessage {
        .init(role: role, parts: parts, reasoningContent: reasoning)
    }
    private func tool(_ id: String = "c", input: [String: Any] = [:]) -> AgentContentPart {
        .toolUse(id: id, name: "run", input: input)
    }
    private func reply(_ id: String = "c", image: Data? = nil, mime: String? = nil) -> AgentContentPart {
        .toolResult(id: id, name: "ignored", content: "result", isError: true, imageData: image,
                    imageMimeType: mime, pageURL: "ignored", imageLinuxPath: "/ignored")
    }
    private func encode(_ messages: [AgentMessage], vision: Bool = true) -> [[String: Any]] {
        encoder(vision: vision).encode(messages) { "placeholder:\($0 ?? "nil")" }
    }
    private func equal(_ actual: [[String: Any]], _ expected: [[String: Any]],
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(NSArray(array: actual), NSArray(array: expected), file: file, line: line)
    }
    private func image(_ url: String) -> [String: Any] { ["type": "image_url", "image_url": ["url": url]] }
    private func calls(_ item: [String: Any]) -> [[String: Any]] { item["tool_calls"] as? [[String: Any]] ?? [] }

    func testEmptyHistoryAndEmptyRoleBehavior() {
        equal(encode([]), [])
        equal(encode([message([]), message([], role: .user)]), [["role": "user"]])
    }

    func testEmptyAssistantTextIsDroppedButEmptyUserTextSurvives() {
        equal(encode([message([.text(""), .text("")], reasoning: "thought"),
                      message([.text("")], role: .user)]), [["role": "user", "content": ""]])
    }

    func testSingleTextCollapsesAndMultipleTextPartsStayStructured() {
        equal(encode([message([.text("one")]), message([.text(""), .text("two")], role: .user)]), [
            ["role": "assistant", "content": "one"],
            ["role": "user", "content": [["type": "text", "text": ""], ["type": "text", "text": "two"]]],
        ])
    }

    func testWhitespaceAssistantTextRemainsEchoable() {
        equal(encode([message([.text(" \n")])]), [["role": "assistant", "content": " \n"]])
    }

    func testToolResultsDominateAllOtherPartsForBothRoles() {
        for role in [AgentMessage.Role.user, .assistant] {
            let input = message([.text("discard"), tool(input: ["bad": Double.nan]),
                                 .imageData(data: Data([9]), mimeType: "image/png"), reply()], role: role, reasoning: "discard")
            equal(encode([input]), [["role": "tool", "tool_call_id": "c", "content": "result"]])
        }
    }

    func testToolResultsAndImagesKeepTheirOrder() {
        equal(encode([message([reply("a", image: Data([1, 2])), .text("discard"),
                              reply("b", image: Data([3]), mime: "image/png")])]), [
            ["role": "tool", "tool_call_id": "a", "content": "result"],
            ["role": "user", "content": [image("data:image/jpeg;base64,AQI=")]],
            ["role": "tool", "tool_call_id": "b", "content": "result"],
            ["role": "user", "content": [image("data:image/png;base64,Aw==")]],
        ])
    }

    func testVisionDisabledToolImagesAreOmittedWithoutPlaceholderCalls() {
        let output = encoder(vision: false).encode([message([reply(image: Data([1]))])]) { _ in
            XCTFail("Tool images must not request placeholders"); return ""
        }
        equal(output, [["role": "tool", "tool_call_id": "c", "content": "result"]])
    }

    func testEmptyToolImageDataAndMimeArePreserved() {
        equal(encode([message([reply(image: Data(), mime: "")])]), [
            ["role": "tool", "tool_call_id": "c", "content": "result"],
            ["role": "user", "content": [image("data:;base64,")]],
        ])
    }

    func testNilToolImageDoesNotEmitSyntheticUser() {
        XCTAssertEqual(encode([message([reply(image: nil, mime: "image/png")])]).count, 1)
    }

    func testToolCallsJoinAllTextAndSuppressImages() {
        let output = encoder(vision: false).encode([message([
            .text(""), .text("one"), tool("a"), .imageData(data: Data(), mimeType: "image/png"), .text("two"), tool("b"),
        ])]) { _ in XCTFail("Tool call images are suppressed"); return "" }
        XCTAssertEqual(output[0]["content"] as? String, "onetwo")
        XCTAssertEqual(calls(output[0]).compactMap { $0["id"] as? String }, ["a", "b"])
    }

    func testToolOnlyContentIsOmittedButPresentEmptyTextIsKept() {
        let output = encode([message([tool()]), message([tool(), .text("")])])
        XCTAssertNil(output[0]["content"])
        XCTAssertEqual(output[1]["content"] as? String, "")
    }

    func testUserToolCallsPreserveUserRoleWithoutReasoning() {
        let output = encoder(include: true, placeholder: true).encode([message([tool()], role: .user, reasoning: "ignore")]) { _ in "" }
        XCTAssertEqual(output[0]["role"] as? String, "user")
        XCTAssertNil(output[0]["reasoning_content"])
        XCTAssertEqual(calls(output[0]).count, 1)
    }

    func testReasoningCapturePlaceholderAndVetoMatrix() {
        for role in [AgentMessage.Role.user, .assistant] {
            for include in [false, true] {
                for placeholder in [false, true] {
                    for forbid in [false, true] {
                        for captured in [nil, "", "captured", "\u{FEFF}encrypted"] as [String?] {
                            let output = encoder(include: include, placeholder: placeholder, forbid: forbid)
                                .encode([message([.text("visible")], role: role, reasoning: captured)]) { _ in "" }
                            let expected: String?
                            if role == .user || forbid { expected = nil }
                            else if let captured { expected = captured.hasPrefix("\u{FEFF}") ? "" : captured }
                            else { expected = include && placeholder ? "" : nil }
                            XCTAssertEqual(output[0]["reasoning_content"] as? String, expected)
                        }
                    }
                }
            }
        }
    }

    func testMarkerOnlyAtBeginningSuppressesCapturedReasoning() {
        let output = encode([message([.text("visible")], reasoning: "prefix\u{FEFF}suffix")])
        XCTAssertEqual(output[0]["reasoning_content"] as? String, "prefix\u{FEFF}suffix")
    }

    func testImagePartsPreserveOrderAndUseChatImageSchema() {
        equal(encode([message([.text("before"), .imageData(data: Data([0, 255]), mimeType: "image/png"), .text("after")])]), [
            ["role": "assistant", "content": [["type": "text", "text": "before"],
                 image("data:image/png;base64,AP8="), ["type": "text", "text": "after"]]],
        ])
    }

    func testSingleImageRemainsArrayAndMakesAssistantEchoable() {
        equal(encode([message([.imageData(data: Data(), mimeType: "")])]), [
            ["role": "assistant", "content": [image("data:;base64,")]],
        ])
    }

    func testSingleNonvisionImageCollapsesToActualPlaceholderText() {
        equal(encode([message([.imageData(data: Data(), mimeType: "image/png", linuxPath: "/photo")])], vision: false),
              [["role": "assistant", "content": "placeholder:/photo"]])
    }

    func testPlaceholderCallbackIsLazyAndReceivesPathsInOrder() {
        var paths: [String?] = []
        let output = encoder(vision: false).encode([
            message([.imageData(data: Data(), mimeType: "", linuxPath: "/suppressed"), tool()]),
            message([.imageData(data: Data(), mimeType: "", linuxPath: nil),
                     .text("between"), .imageData(data: Data(), mimeType: "", linuxPath: "")]),
        ]) { path in paths.append(path); return "live-\(paths.count)" }
        XCTAssertEqual(paths, [nil, ""])
        XCTAssertEqual((output[1]["content"] as? [[String: String]])?.compactMap { $0["text"] }, ["live-1", "between", "live-2"])
    }

    func testImageSupportDoesNotCallPlaceholder() {
        _ = encoder().encode([message([.imageData(data: Data(), mimeType: "", linuxPath: "/image")])]) { _ in
            XCTFail("Vision image should remain an image"); return ""
        }
    }

    func testCallAndResultIdsCapWholeDualStringByGrapheme() {
        let id = String(repeating: "👩🏽‍💻", count: 25) + "|fc_" + String(repeating: "e\u{301}", count: 30)
        let output = encode([message([tool(id)]), message([reply(id)])])
        let callID = calls(output[0])[0]["id"] as! String
        XCTAssertEqual(Array(callID.utf8), Array(String(id.prefix(40)).utf8))
        XCTAssertEqual(callID.count, 40)
        XCTAssertTrue(callID.contains("|fc_"))
        XCTAssertEqual(output[1]["tool_call_id"] as? String, callID)
    }

    func testEmptyAndDuplicateIdsAreLeftForFinalRepair() {
        let output = encode([message([tool(""), tool("")]), message([reply("")])])
        XCTAssertEqual(calls(output[0]).compactMap { $0["id"] as? String }, ["", ""])
        XCTAssertEqual(output[1]["tool_call_id"] as? String, "")
    }

    func testNestedArgumentsRemainJsonStrings() throws {
        let input: [String: Any] = ["nested": ["a": [1, NSNull(), "é"]], "flag": true, "n": 0.25]
        let output = encode([message([tool(input: input)])])
        let function = try XCTUnwrap(calls(output[0])[0]["function"] as? [String: Any])
        let arguments = try XCTUnwrap(function["arguments"] as? String)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any])
        XCTAssertEqual(NSDictionary(dictionary: decoded), NSDictionary(dictionary: input))
    }

    func testInvalidJsonValuesSafelyUseEmptyObjectFallback() {
        for bad in [Double.nan, Double.infinity, -Double.infinity, Date(timeIntervalSince1970: 0), Data([1])] as [Any] {
            for input in [["bad": bad], ["nested": ["values": [bad]]]] as [[String: Any]] {
                let output = encode([message([tool(input: input)])])
                XCTAssertEqual((calls(output[0])[0]["function"] as? [String: Any])?["arguments"] as? String, "{}")
            }
        }
    }

    func testDisplayMetadataAndNativeReplayDoNotChangeChatWire() {
        var original = message([tool(), .text("visible")])
        let expected = encode([original])
        original.isInterrupted = true
        original.dbMessageId = "db"
        original.reasoningEcho = ReasoningEcho(providerKind: "openai-responses", modelId: "model",
            items: [.openaiReasoning(id: "r", encryptedContent: "secret", summary: ["summary"])])
        equal(encode([original]), expected)
    }
}
