import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationStreamHelperTests: XCTestCase {
    func testCompatibilityHelpers() throws {
        let vm = AIChatViewModel()
        let inputs = ["", "null", "[]", "{}", "{", "{\"command\":3}",
            "{\"command\":\"echo ok\"}", "{\"command\":\"echo ok\",\"timeout\":12.5,\"delay\":1.25}",
            "{\"command\":\"echo ok\",\"timeout\":\"12\",\"delay\":\"2\"}",
            "{\"command\":\"echo ok\",\"timeout\":-1,\"delay\":-2}",
            "{\"command\":\"echo ok\",\"timeout\":true,\"delay\":false}"]
        let parsed: [[String: Any]] = inputs.map {
            let value = vm.parseToolInput(from: $0)
            return ["input": $0, "command": value.command, "timeout": value.timeout, "delay": value.delay]
        }
        let sizes = [0, 1, 1023, 1024, 1025, 999999, 1048576, 1073741824]
        let events: [AgentStreamEvent] = [.contentBlockStart(.text), .contentBlockStart(.toolUse(id: "a", name: "x")),
            .textDelta("private text"), .toolInputDelta(name: "x", accumulated: "{}"),
            .toolCallComplete(id: "a", name: "x", args: [:], metadata: nil), .thinkingDelta("private thought"),
            .reasoningContent("reason"), AgentScript.usage(1, 2), AgentScript.endTurn]
        let record: [String: Any] = ["parsed": parsed, "sizes": sizes.map { vm.formatBytes($0) },
            "events": events.map { AIChatViewModel.diagEventName($0) },
            "speech": AIChatViewModel.splitIntoSpeechSegments("Hello. Another sentence!" )]
        let bytes = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        print("STREAM_HELPERS_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("STREAM_HELPERS_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(parsed.count, inputs.count)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "335b35737ec41d29b32e62d7ba527062e5b97fee8d8c7818e9228a2e95a85229", "Frozen original stream helpers")
    }
}
