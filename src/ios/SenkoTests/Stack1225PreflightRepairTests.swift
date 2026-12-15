import XCTest

@testable import Senko

/// A `file_write` call cut off mid-string whose content also holds a raw line
/// break. The frozen admission corpus has each condition alone, never together.
@MainActor
final class Stack1225PreflightRepairTests: XCTestCase {
    private let fileWrite = AgentToolDefinition(
        name: "file_write", description: "Write a file",
        parameters: [
            "path": AgentToolParam(type: .string, description: "Destination"),
            "content": AgentToolParam(type: .string, description: "File body"),
        ], required: ["path", "content"])

    func testTruncatedFileWriteTailWithRawNewlineIsRecovered() {
        let tail = "{\"path\":\"/notes/todo.md\",\"content\":\"first line\nsecond li"
        XCTAssertNil(ToolArgumentsJSON.object(tail), "the tail alone must not parse; otherwise this is not a truncation")

        let outcome = AIChatViewModel.repairToolArgs(
            name: "file_write", args: [:], rawTail: tail, tools: [fileWrite])

        XCTAssertEqual(Set(outcome.args.keys), ["path", "content"])
        XCTAssertEqual(outcome.args["path"] as? String, "/notes/todo.md")
        XCTAssertEqual(outcome.args["content"] as? String, "first line\nsecond li")
        XCTAssertEqual(outcome.repairs, ["truncation+\"}"])
        XCTAssertNil(
            AIChatViewModel.preflightValidateToolCall(name: "file_write", args: outcome.args, tools: [fileWrite]),
            "the recovered call must pass admission")
    }

    func testSeveralRawControlCharactersSurviveTheTruncationRepair() {
        let tail = "{\"path\":\"/a.css\",\"content\":\"a {\n\tcolor: red;\r\n}\n\nb {"
        let outcome = AIChatViewModel.repairToolArgs(
            name: "file_write", args: [:], rawTail: tail, tools: [fileWrite])

        XCTAssertEqual(outcome.args["path"] as? String, "/a.css")
        XCTAssertEqual(outcome.args["content"] as? String, "a {\n\tcolor: red;\r\n}\n\nb {")
        XCTAssertEqual(outcome.repairs, ["truncation+\"}"])
    }

    func testAlreadyParsedArgumentsAreNotReplacedByTheTail() {
        let tail = "{\"path\":\"/other\",\"content\":\"ignored\nli"
        let outcome = AIChatViewModel.repairToolArgs(
            name: "file_write", args: ["path": "/kept", "content": "kept"], rawTail: tail, tools: [fileWrite])

        XCTAssertEqual(outcome.args["path"] as? String, "/kept")
        XCTAssertEqual(outcome.args["content"] as? String, "kept")
        XCTAssertEqual(outcome.repairs, [])
    }
}
