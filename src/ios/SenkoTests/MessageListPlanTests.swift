import XCTest
@testable import Senko

/// Unit tests for `MessageListPlan` (rows, growing messages, spans, keys,
/// footer prominence, first-block edges, the up-button walk).
@MainActor
final class MessageListPlanTests: XCTestCase {
    private typealias P = MessageListPlan

    func testVisibleMessagesDropsOnlyTheBridgeAndKeepsIdentityOtherwise() {
        let u = MLFixture.user("hi")
        let a = MLFixture.assistant([MLFixture.text("hello")])
        let plain = [u, a]
        XCTAssertTrue(P.visibleMessages(plain).elementsEqual(plain, by: ===))
        let bridge = ChatMessage(role: .assistant, content: RawMessage.internalBridgeTexts[0])
        XCTAssertTrue(P.visibleMessages([u, bridge, a]).elementsEqual([u, a], by: ===))
    }

    func testRowsAndFooters() {
        let u0 = MLFixture.user("a")
        let errored = MLFixture.assistant([MLFixture.text("x")])
        errored.error = "boom"
        let quiet = MLFixture.assistant([MLFixture.text("y"), MLFixture.shell("ls")])
        let retried = MLFixture.assistant([])
        retried.streamInterruptCount = 1
        let usage = MLFixture.assistant([MLFixture.text("z")])
        let latest = MLFixture.assistant([MLFixture.text("w")])
        let divider = ChatMessage(role: .compactDivider, content: "")
        let tail = MLFixture.user("tail")
        let messages = [u0, errored, quiet, retried, usage, latest, divider, tail]
        let rows = P.items(for: messages, orphanedTailUser: tail.id) { $0 == usage.id }
        let n = MLNames()
        n.register(messages)
        XCTAssertEqual(rows.map(n.item).joined(separator: " "),
                       "W(m0) H(m1) B(m1,b0) F(m1) H(m2) B(m2,b1) B(m2,b2) H(m3) F(m3) H(m4) B(m4,b3) F(m4) "
                       + "H(m5) B(m5,b4) F(m5) W(m6) W(m7) F(m7)")
        XCTAssertEqual(P.orphanedTailUser(in: messages, canResume: true, isProcessing: false), tail.id)
        XCTAssertNil(P.orphanedTailUser(in: messages, canResume: true, isProcessing: true))
        XCTAssertNil(P.orphanedTailUser(in: messages, canResume: false, isProcessing: false))
        XCTAssertNil(P.orphanedTailUser(in: [u0, latest], canResume: true, isProcessing: false))
    }

    func testGrowingMessagesAndSpans() {
        let early = MLFixture.assistant([MLFixture.shell("make", .running)])
        let done = MLFixture.assistant([MLFixture.shell("ls", .success)])
        let streaming = MLFixture.assistant([MLFixture.shell("cat", .streaming(bytes: 3))])
        let last = MLFixture.assistant([MLFixture.text("now")])
        let messages = [MLFixture.user("q"), early, done, streaming, last]
        XCTAssertEqual(P.growingMessages(in: messages, isProcessing: false), [])
        XCTAssertEqual(P.growingMessages(in: messages, isProcessing: true), [early.id, streaming.id, last.id])
        // A trailing user message is not growing; an earlier live tool still is.
        XCTAssertEqual(P.growingMessages(in: messages + [MLFixture.user("more")], isProcessing: true),
                       [early.id, streaming.id])
        let rows = P.items(for: messages, orphanedTailUser: nil) { _ in false }
        XCTAssertEqual(P.streamingSpans(in: rows, growing: [last.id, early.id]), [1..<3, 7..<10])
        XCTAssertEqual(P.streamingSpans(in: rows, growing: [UUID()]), [])
    }

    func testHeightKeys() {
        let u = MLFixture.user("hello")
        u.attachments = [AttachmentMeta(path: "/var/senko/a.png", size: 1, modified: .distantPast)]
        let a = MLFixture.assistant([MLFixture.text("four")])
        let t = MessageListTranscript([u, a])
        XCTAssertEqual(P.heightKey(for: .wholeMessage(u.id), in: t), "w:\(u.id.uuidString):5:1")
        XCTAssertEqual(P.heightKey(for: .assistantHeader(a.id), in: t), "h:\(a.id.uuidString)")
        XCTAssertEqual(P.heightKey(for: .assistantFooter(a.id), in: t), "f:\(a.id.uuidString)")
        let b = a.blocks[0].id
        XCTAssertEqual(P.heightKey(for: .assistantBlock(a.id, b), in: t), "b:\(a.id.uuidString):\(b.uuidString):4")
        let missing = UUID()
        XCTAssertEqual(P.heightKey(for: .wholeMessage(missing), in: t), "w:\(missing.uuidString):0:0")
    }

    func testFooterProminence() {
        let a = MLFixture.assistant([])
        XCTAssertTrue(P.footerIsProminent(a, isLastMessage: true, canResume: false, isProcessing: true))   // typing
        XCTAssertFalse(P.footerIsProminent(a, isLastMessage: false, canResume: false, isProcessing: true))
        XCTAssertTrue(P.footerIsProminent(a, isLastMessage: true, canResume: true, isProcessing: false))   // resume
        XCTAssertFalse(P.footerIsProminent(a, isLastMessage: true, canResume: false, isProcessing: false))
        a.blocks = [MLFixture.text("x")]
        XCTAssertFalse(P.footerIsProminent(a, isLastMessage: true, canResume: false, isProcessing: true))
        a.error = "e"
        XCTAssertTrue(P.footerIsProminent(a, isLastMessage: false, canResume: false, isProcessing: false))
        XCTAssertFalse(P.footerIsProminent(nil, isLastMessage: true, canResume: false, isProcessing: true))
    }

    func testFirstBlockArrivalsAndInsertions() {
        let a = MLFixture.assistant([])
        let b = MLFixture.assistant([MLFixture.text("x")])
        var counts: [UUID: Int] = [:]
        XCTAssertEqual(P.firstBlockArrivals(in: [a, b], counts: &counts), [])
        a.blocks = [MLFixture.shell("ls")]
        b.blocks.append(MLFixture.text("y"))
        XCTAssertEqual(P.firstBlockArrivals(in: [a, b], counts: &counts), [a.id])
        XCTAssertEqual(P.firstBlockArrivals(in: [b], counts: &counts), [])
        XCTAssertEqual(Array(counts.keys), [b.id])

        let m = UUID(), x = UUID(), y = UUID()
        let old: [MessageListItem] = [.assistantHeader(m), .assistantFooter(m)]
        let new: [MessageListItem] = [.assistantHeader(m), .assistantBlock(m, x), .assistantBlock(m, y), .assistantFooter(m)]
        XCTAssertEqual(P.inserted(from: old, to: new), [.assistantBlock(m, x), .assistantBlock(m, y)])
        XCTAssertEqual(P.messagesGainingBlocks(P.inserted(from: old, to: new)), [m])
    }

    func testUpButtonWalk() {
        let u0 = MLFixture.user("0"), a0 = MLFixture.assistant([])
        let u1 = MLFixture.user("1"), a1 = MLFixture.assistant([])
        let messages = [u0, a0, u1, a1]
        let users = [u0.id, u1.id]
        XCTAssertEqual(P.turnAnchor(topMessage: a1.id, messages: messages, userIds: users), u1.id)
        XCTAssertEqual(P.turnAnchor(topMessage: a0.id, messages: messages, userIds: users), u0.id)
        XCTAssertEqual(P.turnAnchor(topMessage: nil, messages: messages, userIds: users), u0.id)
        XCTAssertNil(P.turnAnchor(topMessage: a0.id, messages: [a0], userIds: []))
        XCTAssertEqual(P.upButtonTarget(anchor: u1.id, lastJumped: nil, userIds: users), u1.id)
        XCTAssertEqual(P.upButtonTarget(anchor: u1.id, lastJumped: u1.id, userIds: users), u0.id)
        XCTAssertEqual(P.upButtonTarget(anchor: u0.id, lastJumped: u0.id, userIds: users), u0.id)
    }

    func testItemHelpers() {
        let m = UUID(), b = UUID(), other = UUID()
        XCTAssertEqual(MessageListItem.assistantBlock(m, b).messageId, m)
        XCTAssertTrue(MessageListItem.assistantFooter(m).continuesTurn(of: m))
        XCTAssertFalse(MessageListItem.assistantHeader(m).continuesTurn(of: m))
        XCTAssertFalse(MessageListItem.assistantBlock(m, b).continuesTurn(of: other))
        XCTAssertEqual("\(MessageListItem.wholeMessage(m))", "wholeMessage(\(m))")
        XCTAssertEqual(P.toolLogName(.browserTool(action: "x")), "browser_use")
        XCTAssertEqual(P.toolLogName(.text), "unknown")
    }
}
