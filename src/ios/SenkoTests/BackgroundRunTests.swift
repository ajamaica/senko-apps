import XCTest
@testable import Senko

final class BackgroundRunTests: XCTestCase {
    func testRemainingTime() {
        XCTAssertEqual(ToolStatusLine.remaining(100_000), "unlimited")
        XCTAssertEqual(ToolStatusLine.remaining(12.345), "12.3s")
    }

    func testElapsedAndBrowserDetails() {
        let start = Date(timeIntervalSince1970: 1000)
        let block = AssistantBlock(kind: .browserTool(action: "navigate"), content: "", toolStatus: .running)
        block.toolStartTime = start
        let url = "https://example.com/" + String(repeating: "p", count: 80)
        XCTAssertEqual(ToolStatusLine.line(block, pids: [9, 3], browser: (url, true), now: start.addingTimeInterval(2.25)),
                       "tool=browser status=running elapsed=2.2s pids=[3,9] desc=\"navigate\" url=\(url.prefix(60)) loading=true")
        let shell = AssistantBlock(kind: .shellTool(command: "ls"), content: "", toolStatus: nil)
        XCTAssertEqual(ToolStatusLine.line(shell, pids: [], browser: ("https://x", true)),
                       "tool=shell status=pending elapsed=? desc=\"ls\"")
    }

    func testSummaryPrefersTheLastReplyWithoutTools() {
        let history = [
            AgentMessage(role: .assistant, parts: [.text("Done")]),
            AgentMessage(role: .assistant, parts: [.text("Checking"), .toolUse(id: "t", name: "x", input: [:])]),
        ]
        XCTAssertEqual(CompletionSummary.text(history), "Done")
        XCTAssertEqual(CompletionSummary.text(Array(history.suffix(1))), "Checking")
    }
}
