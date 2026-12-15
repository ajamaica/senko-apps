import XCTest
@testable import Senko

/// The history-cut and composer text rules (view-model PR 4a).
@MainActor
final class HistoryCutsTests: XCTestCase {
    private func user(_ text: String) -> AgentMessage { AgentMessage(role: .user, parts: [.text(text)]) }
    private func reply(_ text: String) -> AgentMessage { AgentMessage(role: .assistant, parts: [.text(text)]) }
    private let isBubble = AIChatViewModel.isUserBubbleEntry

    func testCutsLandOnBubbles() {
        let result = AgentMessage(role: .user, parts: [.toolResult(id: "t", name: "x", content: "ok", isError: false)])
        let call = AgentMessage(role: .assistant, parts: [.text("a"), .toolUse(id: "t", name: "x", input: [:])])
        let reminder = user("<system-reminder>r</system-reminder>")
        let history = [user("one"), call, result, reply("done"), reminder, user("two"), reply("b")]
        XCTAssertEqual(HistoryCut.throughBubble(1, in: history, isBubble: isBubble), 0)
        XCTAssertEqual(HistoryCut.throughBubble(2, in: history, isBubble: isBubble), 5)
        XCTAssertNil(HistoryCut.throughBubble(3, in: history, isBubble: isBubble))
        XCTAssertEqual(HistoryCut.beforeBubble(1, in: history, isBubble: isBubble), -1)
        XCTAssertEqual(HistoryCut.beforeBubble(2, in: history, isBubble: isBubble), 4)
        XCTAssertNil(HistoryCut.beforeBubble(3, in: history, isBubble: isBubble))
        XCTAssertEqual(HistoryCut.toolUse("t", in: history)?.entry, 1)
        XCTAssertEqual(HistoryCut.toolUse("t", in: history)?.part, 1)
        XCTAssertNil(HistoryCut.toolUse("missing", in: history))
    }

    func testComposerText() {
        XCTAssertEqual(ComposerText.editable("hi\n<user-attached-files>\n<f/>\n</user-attached-files>\nthere"), "hi\n\nthere")
        XCTAssertEqual(ComposerText.editable("  untouched  "), "  untouched  ")
        XCTAssertEqual(ComposerText.editable("keep <user-attached-files> rest"), "keep")
        XCTAssertNil(ComposerText.appending("   ", to: "draft"))
        XCTAssertEqual(ComposerText.appending(" q ", to: " "), "q ")
        XCTAssertEqual(ComposerText.appending("q", to: "draft"), "draft q ")
        XCTAssertEqual(ComposerText.appending("q", to: "draft\n"), "draft\nq ")
        XCTAssertEqual(ComposerText.attachmentKind(forExtension: "HEIC"), .image)
        XCTAssertEqual(ComposerText.attachmentKind(forExtension: "m4v"), .video)
        XCTAssertEqual(ComposerText.attachmentKind(forExtension: "pdf"), .document)
    }

    func testOrphanedToolResultsAreDropped() {
        var kept = AgentMessage(role: .user, parts: [.toolResult(id: "a", name: "x", content: "1", isError: false),
                                                     .toolResult(id: "gone", name: "x", content: "2", isError: false)])
        kept.dbMessageId = "row"
        let history = [
            AgentMessage(role: .assistant, parts: [.toolUse(id: "a", name: "x", input: [:])]),
            kept,
            AgentMessage(role: .user, parts: [.toolResult(id: "gone2", name: "x", content: "3", isError: false)]),
            user("typed"),
        ]
        let cleaned = OrphanedToolResults.dropped(from: history)
        XCTAssertEqual(cleaned.count, 3)
        XCTAssertEqual(cleaned[1].parts.count, 1)
        XCTAssertNil(cleaned[1].dbMessageId, "a rebuilt entry starts without its row id, as before")
        XCTAssertEqual(OrphanedToolResults.dropped(from: [user("a"), reply("b")]).count, 2)
    }
}
