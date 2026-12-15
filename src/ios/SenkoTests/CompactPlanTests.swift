import XCTest
@testable import Senko

/// The compaction plan rules (view-model PR 6a).
@MainActor
final class CompactPlanTests: XCTestCase {
    private func entry(_ role: AgentMessage.Role, _ id: String?) -> AgentMessage {
        var message = AgentMessage(role: role, parts: [.text("x")])
        message.dbMessageId = id
        return message
    }

    private func marker(version: Int, lcm: String?, firstKept: String?, boundary: String? = nil) -> CompactMarker {
        CompactMarker(id: "m", sessionId: "s", summary: "", firstKeptSortOrder: 0, compactedCount: 0, createdAt: Date(),
                      uiBoundarySortOrder: 0, boundaryMessageId: boundary, firstKeptMessageId: firstKept,
                      lastCompactedMessageId: lcm, version: version)
    }

    func testStartAfterThePreviousMarker() {
        let history = [entry(.user, "a"), entry(.assistant, "b"), entry(.user, "c"), entry(.assistant, nil)]
        XCTAssertEqual(CompactPlan.start(after: nil, history: history, endExclusive: 4), .from(0, previous: nil))
        XCTAssertEqual(CompactPlan.start(after: marker(version: 2, lcm: "b", firstKept: nil), history: history, endExclusive: 4),
                       .from(2, previous: (1, "b")))
        XCTAssertEqual(CompactPlan.start(after: marker(version: 1, lcm: nil, firstKept: "b"), history: history, endExclusive: 4),
                       .from(1, previous: (1, "b")))
        XCTAssertEqual(CompactPlan.start(after: marker(version: 1, lcm: nil, firstKept: nil, boundary: "c"), history: history, endExclusive: 4),
                       .from(2, previous: (2, "c")))
        XCTAssertEqual(CompactPlan.start(after: marker(version: 2, lcm: nil, firstKept: "c"), history: history, endExclusive: 4),
                       .from(2, previous: (2, "c")), "a v2 marker without its anchor reads as v1")
        XCTAssertEqual(CompactPlan.start(after: marker(version: 2, lcm: "c", firstKept: nil), history: history, endExclusive: 3),
                       .alreadyCovered(previousIndex: 2, previousId: "c", proposed: 3))
        XCTAssertEqual(CompactPlan.start(after: marker(version: 2, lcm: "gone", firstKept: nil), history: history, endExclusive: 4),
                       .from(0, previous: nil))
    }

    func testAnchorWalksBackToAStoredEntry() {
        let history = [entry(.user, "a"), entry(.assistant, "b"), entry(.user, "unstored"), entry(.assistant, nil)]
        XCTAssertEqual(CompactPlan.anchor(in: history, before: 4, stored: ["a", "b"])?.index, 1)
        XCTAssertEqual(CompactPlan.anchor(in: history, before: 1, stored: ["a", "b"])?.id, "a")
        XCTAssertNil(CompactPlan.anchor(in: history, before: 4, stored: []))
    }

    /// "Compact Above" on a message sent since the chat was opened (no stored
    /// sort order) folds up to that message, not the whole history.
    func testLiveBoundaryFollowsTheChosenBubble() {
        func tools(_ id: String) -> [AgentMessage] {
            [AgentMessage(role: .assistant, parts: [.toolUse(id: id, name: "shell", input: [:])]),
             AgentMessage(role: .user, parts: [.toolResult(id: id, name: "shell", content: "ok", isError: false)])]
        }
        // 0 user, 1–2 tool round, 3 reply, 4 user, 5 reply, 6 reminder (no bubble), 7 user.
        let history = [entry(.user, "u1")] + tools("t1") + [entry(.assistant, "a1"), entry(.user, "u2"), entry(.assistant, "a2"),
            AgentMessage(role: .user, parts: [.text("<system-reminder>go on</system-reminder>")]), entry(.user, "u3")]
        let messages = [ChatMessage(role: .user, content: "1"), ChatMessage(role: .assistant, content: "r1"),
                        ChatMessage(role: .systemInfo, content: "note"),
                        ChatMessage(role: .user, content: "2"), ChatMessage(role: .assistant, content: "r2"),
                        ChatMessage(role: .user, content: "3"), ChatMessage(role: .user, content: "q", isQueued: true)]
        func boundary(_ index: Int) -> Int? {
            CompactPlan.liveBoundary(chosenIndex: index, messages: messages, history: history, isBubble: AIChatViewModel.isUserBubbleEntry)
        }
        XCTAssertEqual(boundary(0), 0, "a user message is its own entry")
        XCTAssertEqual(boundary(1), 3, "a reply runs to the entry before the next bubble")
        XCTAssertEqual(boundary(3), 4)
        XCTAssertEqual(boundary(4), 6, "entries that are not bubbles stay with the reply before them")
        XCTAssertEqual(boundary(5), 7)
        XCTAssertNil(boundary(9))
        // More bubbles on screen than entries (queued prompts answered as one): no answer.
        XCTAssertNil(CompactPlan.liveBoundary(chosenIndex: 5, messages: messages, history: Array(history[..<4]),
                                              isBubble: AIChatViewModel.isUserBubbleEntry))
        // The last reply runs to the end of the history.
        let ending = Array(messages[..<5])
        XCTAssertEqual(CompactPlan.liveBoundary(chosenIndex: 4, messages: ending, history: Array(history[..<6]),
                                                isBubble: AIChatViewModel.isUserBubbleEntry), 5)
    }

    func testDividerAndCounts() {
        let a = ChatMessage(role: .user, content: "a"); a.sourceSortOrder = 5
        let b = ChatMessage(role: .assistant, content: "b")
        let queued = ChatMessage(role: .user, content: "q", isQueued: true)
        let messages = [a, b, queued]
        XCTAssertEqual(CompactPlan.dividerIndex(anchorSortOrder: 5, messages: messages, chosen: b.id), 1)
        XCTAssertEqual(CompactPlan.dividerIndex(anchorSortOrder: 9, messages: messages, chosen: b.id), 2)
        XCTAssertEqual(CompactPlan.dividerIndex(anchorSortOrder: nil, messages: messages, chosen: UUID()), 3)
        XCTAssertTrue(CompactPlan.counts(queued))
        XCTAssertFalse(CompactPlan.counts(queued, queuedToo: false))
        XCTAssertFalse(CompactPlan.counts(ChatMessage(role: .compactDivider, content: "")))
    }

    func testSummaryTranscriptAndBudget() {
        let history = [
            AgentMessage(role: .user, parts: [.text(""), .text("hi"), .imageData(data: Data(), mimeType: "image/png")]),
            AgentMessage(role: .assistant, parts: [
                .toolUse(id: "1", name: "shell", input: ["command": "ls", "directory": "/d"]),
                .toolUse(id: "2", name: "list", input: ["directory": "/d", "content": "c"]),
                .toolUse(id: "3", name: "write", input: ["content": String(repeating: "w", count: 300)]),
                .toolUse(id: "4", name: "none", input: [:]),
            ]),
            AgentMessage(role: .user, parts: [.toolResult(id: "1", name: "shell", content: String(repeating: "r", count: 600), isError: true)]),
        ]
        let lines = SummaryTranscript.text(history).components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "[User] hi")
        XCTAssertEqual(lines[1], "[User] [Image attached]")
        XCTAssertEqual(lines[2], "[Tool] shell: ls")
        XCTAssertEqual(lines[3], "[Tool] list: /d")
        XCTAssertEqual(lines[4], "[Tool] write: " + String(repeating: "w", count: 200))
        XCTAssertEqual(lines[5], "[Tool] none: ")
        XCTAssertEqual(lines[6], "[Result ERROR] shell: " + String(repeating: "r", count: 500))
        // A mid-run compaction gives the newest results at length: whole up to 3,000 characters, head and tail beyond.
        let long = String(repeating: "a", count: 2_000) + String(repeating: "b", count: 4_000) + String(repeating: "c", count: 1_000)
        let run = history + [
            AgentMessage(role: .user, parts: [.toolResult(id: "5", name: "docs", content: String(repeating: "d", count: 2_500), isError: false)]),
            AgentMessage(role: .user, parts: [.toolResult(id: "6", name: "docs", content: long, isError: false)]),
        ]
        let detailed = SummaryTranscript.text(run, detailedRecentResults: 2).components(separatedBy: "\n")
        XCTAssertEqual(detailed[6], "[Result ERROR] shell: " + String(repeating: "r", count: 500), "older results keep the short preview")
        XCTAssertEqual(detailed[7], "[Result] docs: " + String(repeating: "d", count: 2_500))
        XCTAssertEqual(detailed[8], "[Result] docs: " + String(repeating: "a", count: 2_000))
        XCTAssertEqual(detailed[9], "[… 4000 characters left out …]")
        XCTAssertEqual(detailed[10], String(repeating: "c", count: 1_000))
        XCTAssertEqual(SummaryTranscript.text(run).components(separatedBy: "\n")[8], "[Result] docs: " + String(repeating: "a", count: 500))
        XCTAssertEqual(SummaryTranscript.merging(previous: nil, into: "t"), "t")
        XCTAssertEqual(SummaryTranscript.merging(previous: "p", into: "t"), "Previous context summary:\np\n\nNew conversation to merge:\nt")
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 0, transcriptCharacters: 10), 4096)
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 200_000, transcriptCharacters: 10), 8192)
        // Small-window summaries reserve one eighth of the window, with a 512-token floor.
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 5_000, transcriptCharacters: 4_000), 625)
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 1_000, transcriptCharacters: 4_000), 512)
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 200_000, transcriptCharacters: 10, modelCap: 4096), 4096)
        // Each level of a split halves the cap, so the joined halves stay near one call's worth.
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 200_000, transcriptCharacters: 10, depth: 1), 4096)
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 200_000, transcriptCharacters: 10, depth: 2), 2048)
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 200_000, transcriptCharacters: 10, depth: 5), 1024)
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 200_000, transcriptCharacters: 10, modelCap: 512, depth: 2), 512)
        XCTAssertEqual(CompactionPrompt.maxOutputTokens(window: 0, transcriptCharacters: 10, depth: 1), 4096)
    }
}
