import XCTest
@testable import Senko

/// Unit tests for the pure pieces behind loadSession: the transcript build,
/// divider placement, snapshot restore, resume and reload checks. No store:
/// rows are built in memory with explicit sort orders.
@MainActor
final class SessionTranscriptLoaderTests: XCTestCase {
    private typealias R = SessionRows
    private let sid = "s"
    private let resolver: (MediaRef) -> URL = { URL(fileURLWithPath: "/media").appendingPathComponent($0.relativePath) }

    /// Rows with sort orders 0, 1, 2… in the given order.
    private func numbered(_ rows: [RawMessage]) -> [RawMessage] {
        rows.enumerated().map { index, row in
            var copy = row
            copy.sortOrder = index
            return copy
        }
    }

    private func build(_ rows: [RawMessage], marker: CompactMarker? = nil, thinking: Bool = false) -> SessionTranscript {
        SessionTranscriptLoader.build(rows: rows, marker: marker, mediaResolver: resolver, showThinking: thinking)
    }

    private func shape(_ transcript: SessionTranscript) -> [String] {
        transcript.messages.map { m in
            if m.role == .compactDivider { return "|\(m.content)|" }
            return (m.isCompactedHistory ? "~" : "") + m.content
        }
    }

    // MARK: Build

    func testBuildFoldsARunAndStampsRowIds() {
        let rows = numbered([
            R.user(sid, "q", id: "u"),
            R.row(sid, .assistant, [.text("a"), R.call("shell_execute", #"{"command":"ls"}"#, id: "t1")], id: "a1"),
            R.row(sid, .user, [R.result("out", id: "t1")], id: "r1"),
            R.assistant(sid, "done", id: "a2"),
        ])
        let t = build(rows)
        XCTAssertEqual(t.messages.count, 2)
        XCTAssertEqual(t.messages[1].sourceSortOrder, 1)
        XCTAssertEqual(t.messages[1].lastSourceSortOrder, 3)
        XCTAssertEqual(t.messages[1].blocks.map(\.content), ["a", "out", "done"])
        XCTAssertEqual(t.history.map(\.dbMessageId), ["u", "a1", "r1", "a2"])
        XCTAssertEqual(t.assistantTurnCount, 2)
        XCTAssertNil(t.divider)
    }

    func testOrphanedCallsAreCancelledAcrossEveryBubble() {
        let rows = numbered([
            R.user(sid, "q1"),
            R.row(sid, .assistant, [R.call("file_read", #"{"path":"/a"}"#, id: "t1")]),
            R.user(sid, "q2"),
            R.row(sid, .assistant, [R.call("file_read", #"{"path":"/b"}"#, id: "t2")]),
        ])
        let t = build(rows)
        XCTAssertEqual(t.messages.flatMap(\.blocks).map(\.toolStatus), [.cancelled, .cancelled])
    }

    func testTokenTotalsIgnoreUserRows() {
        var user = R.user(sid, "q")
        user.tokenUsage = StoredTokenUsage(inputTokens: 1000, outputTokens: 1000, cacheCreationTokens: 0,
                                           cacheReadTokens: 0, latestContextTokens: nil)
        var a = R.assistant(sid, "a")
        a.tokenUsage = StoredTokenUsage(inputTokens: 3, outputTokens: 4, cacheCreationTokens: 5, cacheReadTokens: 6,
                                        latestContextTokens: nil)
        XCTAssertEqual(SessionTokenTotals(summing: [user, a, a]),
                       SessionTokenTotals(input: 6, output: 8, cacheRead: 12, cacheWrite: 10))
        XCTAssertEqual(SessionTokenTotals(summing: []), SessionTokenTotals())
    }

    func testThoughtSignaturesLaterCallWins() {
        let rows = [R.row(sid, .assistant, [R.call("x", id: "t", signature: "old")]),
                    R.row(sid, .assistant, [R.call("x", id: "t", signature: "new"), R.call("y", id: "u")])]
        let signatures = SessionTranscriptLoader.thoughtSignatures(in: rows)
        XCTAssertEqual(signatures.mapValues { $0.thoughtSignature }, ["t": "new"])
    }

    func testDividerIsInsertedAndHealedMarkerReturned() {
        let rows = numbered([
            R.user(sid, "u0", at: 10, id: "r0"), R.assistant(sid, "a1", at: 11, id: "r1"),
            R.user(sid, "u2", at: 12, id: "r2"), R.assistant(sid, "a3", at: 13, id: "r3"),
        ])
        let marker = ChatStoreFixtures.marker(sid, summary: "S", createdAt: 11.5, lastCompactedMessageId: "gone",
                                              version: 2)
        let t = build(rows, marker: marker)
        XCTAssertEqual(shape(t), ["~u0", "~a1", "|2 messages compacted|", "u2", "a3"])
        XCTAssertEqual(t.messages[2].compactSummary, "S")
        XCTAssertEqual(t.divider?.route, .anchorHealed)
        XCTAssertEqual(t.divider?.healedMarker?.lastCompactedMessageId, "r1")
        XCTAssertEqual(t.divider?.healedMarker?.firstKeptSortOrder, 4)
    }

    // MARK: Tool results

    func testPairingSkipsFinishedAndNonToolBlocks() {
        let bubble = ChatMessage(role: .assistant, content: "")
        let done = AssistantBlock(kind: .shellTool(command: "a"), content: "kept", toolStatus: .success, toolUseId: "t0")
        let text = AssistantBlock(kind: .text, content: "words")
        let waiting = AssistantBlock(kind: .memoryTool(action: "memory_get"), content: "Reading memory...",
                                     toolStatus: .streaming(bytes: 3), toolUseId: "t1")
        bubble.blocks = [done, text, waiting]
        let row = R.row(sid, .user, [R.result("memo", id: "t1", snapshot: R.textSnapshot("x", duration: 4))])
        ToolResultPairing.apply(row, to: bubble, mediaResolver: resolver)
        XCTAssertEqual(done.content, "kept")
        XCTAssertEqual(text.content, "words")
        XCTAssertEqual(waiting.content, "memo")
        XCTAssertEqual(waiting.toolStatus, .success)
        XCTAssertEqual(waiting.toolDuration, 4)
    }

    func testOnlyImageToolsTakeResultMedia() {
        let media = MediaRef(id: "m", relativePath: "p.png", mimeType: "image/png", originalFileName: nil)
        let shell = AssistantBlock(kind: .shellTool(command: "x"), content: "", toolStatus: .running, toolUseId: "a")
        let image = AssistantBlock(kind: .readImageTool(path: "/p"), content: "", toolStatus: .running, toolUseId: "b")
        let result = ToolResult(toolUseId: "a", output: "o", success: true, mediaRef: media, snapshot: nil,
                                pageURL: nil, status: nil)
        ToolResultPairing.fill(shell, with: result, mediaResolver: resolver)
        ToolResultPairing.fill(image, with: result, mediaResolver: resolver)
        XCTAssertNil(shell.imageFilePath)
        XCTAssertEqual(image.imageFilePath, "/media/p.png")
    }

    func testResultStatusUsesTheFirstLineOfOutput() {
        func status(_ output: String, success: Bool, _ stored: String?) -> ToolBlockStatus {
            ToolResultPairing.status(of: ToolResult(toolUseId: "t", output: output, success: success, mediaRef: nil,
                                                    snapshot: nil, pageURL: nil, status: stored))
        }
        XCTAssertEqual(status("a\nb", success: true, "failed"), .failed(message: "a"))
        XCTAssertEqual(status("", success: false, nil), .failed(message: ""))
        XCTAssertEqual(status("x", success: false, "success"), .success)
        XCTAssertEqual(status("x", success: true, "cancelled"), .cancelled)
        XCTAssertEqual(status("x", success: true, "unknown"), .success)
    }

    // MARK: Divider placement

    private func bubbles(_ rows: [RawMessage]) -> [ChatMessage] {
        build(rows).messages
    }

    func testLegacyBoundaryFallbackOrder() {
        let rows = numbered([R.user(sid, "a", id: "r0"), R.user(sid, "b", id: "r1"), R.user(sid, "c", id: "r2")])
        func boundary(_ marker: CompactMarker) -> String? {
            CompactDividerPlacement.legacyBoundaryRowId(of: marker, in: rows)
        }
        XCTAssertEqual(boundary(ChatStoreFixtures.marker(sid, createdAt: 0, boundaryMessageId: "r2", firstKeptMessageId: "r1")), "r1")
        XCTAssertEqual(boundary(ChatStoreFixtures.marker(sid, createdAt: 0, boundaryMessageId: "r2", firstKeptMessageId: "x")), "r0",
                       "a missing firstKept doesn't fall back to boundaryMessageId; it goes to sort order")
        XCTAssertEqual(boundary(ChatStoreFixtures.marker(sid, firstKeptSortOrder: 2, createdAt: 0)), "r2")
        XCTAssertNil(boundary(ChatStoreFixtures.marker(sid, firstKeptSortOrder: 1, createdAt: 0, lastCompactedMessageId: "r0")),
                     "compact-all markers skip the sort-order sentinel")
        XCTAssertNil(boundary(ChatStoreFixtures.marker(sid, firstKeptSortOrder: 9, createdAt: 0)))
    }

    func testPlacementRoutes() {
        let rows = numbered([
            R.user(sid, "u0", at: 10, id: "r0"),
            R.row(sid, .assistant, [R.call("x", id: "t")], at: 11, id: "r1"),
            R.row(sid, .user, [R.result("o", id: "t")], at: 12, id: "r2"),
            R.assistant(sid, "end", at: 13, id: "r3"),
            R.user(sid, "u4", at: 14, id: "r4"),
        ])
        let ui = bubbles(rows)
        let ids = Set(rows.map(\.id))
        func place(_ marker: CompactMarker) -> CompactDividerPlacement {
            CompactDividerPlacement.resolve(marker, rows: rows, bubbles: ui, historyRowIds: ids)
        }
        let anchor = place(ChatStoreFixtures.marker(sid, createdAt: 99, lastCompactedMessageId: "r2", version: 2))
        XCTAssertEqual([anchor.index, anchor.route.rawValue], [2, "v2(lcmId)"] as [AnyHashable])
        let compactAllMiss = place(ChatStoreFixtures.marker(sid, createdAt: 12.5, lastCompactedMessageId: "r2"))
        XCTAssertEqual(compactAllMiss.route, .compactAllHealed, "v1 compact-all matches first rows only, so r2 heals")
        XCTAssertEqual(compactAllMiss.index, 2)
        XCTAssertEqual(compactAllMiss.healedMarker?.lastCompactedMessageId, "r2")
        let boundary = place(ChatStoreFixtures.marker(sid, createdAt: 0, firstKeptMessageId: "r4"))
        XCTAssertEqual([boundary.index, boundary.route.rawValue], [2, "boundary"] as [AnyHashable])
        let folded = place(ChatStoreFixtures.marker(sid, createdAt: 0, firstKeptMessageId: "r3"))
        XCTAssertEqual(folded.route, .unresolved)
        XCTAssertEqual(folded.index, 0)
        let unhealable = place(ChatStoreFixtures.marker(sid, createdAt: 0, lastCompactedMessageId: "zz", version: 2))
        XCTAssertEqual(unhealable.route, .anchorUnresolved)
        XCTAssertNil(unhealable.healedMarker)
    }

    func testHealRequiresTheAnchorInHistory() {
        let rows = numbered([R.user(sid, "u0", at: 10, id: "r0"), R.user(sid, "u1", at: 11, id: "r1")])
        let marker = ChatStoreFixtures.marker(sid, createdAt: 20, lastCompactedMessageId: "gone", version: 2)
        let placement = CompactDividerPlacement.resolve(marker, rows: rows, bubbles: bubbles(rows), historyRowIds: ["r0"])
        XCTAssertEqual(placement.healedMarker?.lastCompactedMessageId, "r0")
        XCTAssertEqual(placement.index, 1)
    }

    func testInsertGreysEverythingAboveExceptInfoRows() {
        let info = ChatMessage(role: .systemInfo, content: "info")
        var list = [ChatMessage(role: .user, content: "a"), info, ChatMessage(role: .user, content: "b")]
        CompactDividerPlacement(index: 2, route: .boundary, healedMarker: nil).insert(summary: "sum", into: &list)
        XCTAssertEqual(list.map(\.content), ["a", "info", "2 messages compacted", "b"])
        XCTAssertEqual(list.map(\.isCompactedHistory), [true, false, false, false])
        XCTAssertEqual(list[2].compactSummary, "sum")
    }

    // MARK: Snapshots

    func testSnapshotRestoreUsesTheFirstCallForAnId() {
        let rows = [
            R.row(sid, .assistant, [R.call("shell_execute", id: "t"), R.call("file_write", #"{"content":"x"}"#, id: "t")]),
            R.row(sid, .user, [R.result("Wrote to /f", id: "t", snapshot: R.textSnapshot("Wrote to /f"))]),
        ]
        let items = ToolSnapshotRestorer.snapshots(in: rows, mediaResolver: resolver)
        XCTAssertEqual(items.map(\.toolName), ["shell_execute"])
        XCTAssertEqual(items.first?.snapshot.text, "Wrote to /f")
    }

    func testFileWriteRecoveryNeedsALegacyPrefixAndContent() {
        let call = ToolUse(toolUseId: "w", name: "file_write", input: #"{"content":"a\nb"}"#, description: nil,
                           thoughtSignature: nil)
        let legacy = ToolSnapshot(type: .text, text: "Wrote to /x", mediaRef: nil, duration: 3)
        XCTAssertEqual(ToolSnapshotRestorer.restored(legacy, call: call),
                       ToolSnapshot(type: .text, text: "a\nb", mediaRef: nil, duration: 3))
        let current = ToolSnapshot(type: .text, text: "a preview", mediaRef: nil, duration: nil)
        XCTAssertEqual(ToolSnapshotRestorer.restored(current, call: call), current)
        let empty = ToolUse(toolUseId: "w", name: "file_write", input: #"{"content":""}"#, description: nil,
                            thoughtSignature: nil)
        XCTAssertEqual(ToolSnapshotRestorer.restored(legacy, call: empty), legacy)
        let broken = ToolUse(toolUseId: "w", name: "file_write", input: "not json", description: nil, thoughtSignature: nil)
        XCTAssertNil(ToolSnapshotRestorer.writtenContent(of: broken))
        XCTAssertEqual(ToolSnapshotRestorer.restored(legacy, call: nil), legacy)
    }

    // MARK: Resume and reload

    func testInterruptedTail() {
        XCTAssertTrue(InterruptedTail.isInterrupted(AgentMessage(role: .user, parts: [.text("anything")])))
        XCTAssertTrue(InterruptedTail.isInterrupted(AgentMessage(role: .user, parts: [])))
        XCTAssertFalse(InterruptedTail.isInterrupted(AgentMessage(role: .assistant, parts: [.text("done")])))
        XCTAssertTrue(InterruptedTail.isInterrupted(AgentMessage(role: .assistant, parts: [
            .text("x"), .toolUse(id: "t", name: "n", input: [:]),
        ])))
    }

    func testReloadTriggersInPriorityOrder() {
        let rows = numbered([R.user(sid, "a", id: "1"), R.user(sid, "b", id: "2"), R.user(sid, "c", id: "3")])
        let hash = TranscriptReloadCheck.orderHash(of: rows)
        typealias B = TranscriptReloadCheck.Baseline
        func trigger(_ baseline: B, visible: Int = 3, _ list: [RawMessage]? = nil) -> TranscriptReloadCheck.Trigger? {
            TranscriptReloadCheck.trigger(rows: list ?? rows, baseline: baseline, visibleCount: visible)
        }
        XCTAssertNil(trigger(B(lastSortOrder: 2, count: 3, orderHash: hash)))
        XCTAssertNil(trigger(B(lastSortOrder: 2, count: 3, orderHash: 0)), "an unset hash never reads as a reorder")
        XCTAssertEqual(trigger(B(lastSortOrder: 1, count: 2, orderHash: hash)), .newRows)
        XCTAssertEqual(trigger(B(lastSortOrder: 2, count: 4, orderHash: 123)), .removed)
        XCTAssertEqual(trigger(B(lastSortOrder: 2, count: 3, orderHash: 123)), .reordered)
        XCTAssertEqual(trigger(B(lastSortOrder: 0, count: 3, orderHash: hash), visible: 1), .firstRowsArrived)
        XCTAssertNil(trigger(B(lastSortOrder: 0, count: 0, orderHash: 0), visible: 0, []))
    }

    func testBaselineAfterSkipNeverMovesBack() {
        let rows = numbered([R.user(sid, "a"), R.user(sid, "b")])
        let previous = TranscriptReloadCheck.Baseline(lastSortOrder: 9, count: 5, orderHash: 1)
        let skipped = TranscriptReloadCheck.baseline(after: rows, previous: previous, reloaded: false)
        XCTAssertEqual(skipped, .init(lastSortOrder: 9, count: 2, orderHash: TranscriptReloadCheck.orderHash(of: rows)))
        let reloaded = TranscriptReloadCheck.baseline(after: rows, previous: previous, reloaded: true)
        XCTAssertEqual(reloaded.lastSortOrder, 1)
    }

    func testViewModelOrderHashIsTheSharedOne() {
        let rows = numbered([R.user(sid, "a", id: "x")])
        XCTAssertEqual(AIChatViewModel.computeOrderHash(of: rows), TranscriptReloadCheck.orderHash(of: rows))
    }
}
