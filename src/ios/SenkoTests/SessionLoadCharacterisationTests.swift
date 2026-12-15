import XCTest
@testable import Senko

/// Characterisation of `AIChatViewModel.loadSession()` / `reloadMessagesFromDB`
/// end to end: rows in the shared ChatStore → the transcript, agent history,
/// snapshots and resume state the view model ends up with.
///
/// Written against the pre-split code and kept unchanged across the
/// SessionTranscriptLoader rewrite, so they pin observable behaviour,
/// including the odd parts (noted as "Pinned").
@MainActor
final class SessionLoadCharacterisationTests: XCTestCase {
    private typealias R = SessionRows
    private var fx: SharedSessionFixture!

    override func setUp() async throws {
        fx = SharedSessionFixture()
    }

    override func tearDown() async throws {
        await fx.cleanUp()
        fx = nil
    }

    private func loaded(_ sid: String, configure: (AIChatViewModel) -> Void = { _ in }) async -> AIChatViewModel {
        let vm = AIChatViewModel()
        vm.sessionId = sid
        configure(vm)
        await vm.loadSession()
        return vm
    }

    private func roles(_ vm: AIChatViewModel) -> [String] {
        vm.messages.map { m in
            switch m.role {
            case .user: return "user"
            case .assistant: return "assistant"
            case .compactDivider: return "divider"
            case .systemInfo: return "info"
            }
        }
    }

    private func blockSummary(_ message: ChatMessage) -> [String] {
        message.blocks.map { block in
            let kind: String
            switch block.kind {
            case .text: kind = "text"
            case .thinking: kind = "thinking"
            case .shellTool(let c): kind = "shell(\(c))"
            case .fileReadTool(let p): kind = "read(\(p))"
            case .fileWriteTool(let p): kind = "write(\(p))"
            case .fileEditTool(let p): kind = "edit(\(p))"
            case .browserTool(let a): kind = "browser(\(a))"
            case .readImageTool(let p): kind = "image(\(p))"
            case .memoryTool(let a): kind = "memory(\(a))"
            case .info: kind = "info"
            }
            let status = block.toolStatus.map { " [\($0.label)]" } ?? ""
            return "\(kind):\(block.content)\(status)"
        }
    }

    // MARK: Plain turns

    func testPlainTurnsBuildOneBubblePerRowAndHistoryWithDbIds() async {
        let sid = await fx.makeSession()
        var a1 = R.assistant(sid, "hello", at: 2)
        a1.tokenUsage = StoredTokenUsage(inputTokens: 10, outputTokens: 5, cacheCreationTokens: 1, cacheReadTokens: 2,
                                         latestContextTokens: 13)
        var a2 = R.assistant(sid, "ok", at: 4)
        a2.tokenUsage = StoredTokenUsage(inputTokens: 1, outputTokens: 1, cacheCreationTokens: 0, cacheReadTokens: 0,
                                         latestContextTokens: nil)
        await fx.append([R.user(sid, "hi", at: 1), a1, R.user(sid, "again", at: 3), a2])
        let stored = await fx.stored(sid)

        let vm = await loaded(sid)

        XCTAssertEqual(roles(vm), ["user", "assistant", "user", "assistant"])
        XCTAssertEqual(vm.messages.map(\.content), ["hi", "hello", "again", "ok"])
        XCTAssertEqual(vm.messages.map(\.sourceSortOrder), stored.map(\.sortOrder))
        XCTAssertEqual(vm.messages.map(\.lastSourceSortOrder), stored.map(\.sortOrder))
        XCTAssertEqual(vm.agentHistory.map(\.dbMessageId), stored.map(\.id))
        XCTAssertEqual(vm.agentHistory.map(\.role.rawValue), ["user", "assistant", "user", "assistant"])
        XCTAssertEqual(vm.messages[1].usage?.latestContextTokens, 13)
        XCTAssertEqual(vm.messages[3].usage?.latestContextTokens, 0)
        XCTAssertEqual(vm.sessionInputTokens, 11)
        XCTAssertEqual(vm.sessionOutputTokens, 6)
        XCTAssertEqual(vm.sessionCacheReadTokens, 2)
        XCTAssertEqual(vm.sessionCacheWriteTokens, 1)
        XCTAssertEqual(vm.lastBadgedAssistantTurnCount, 2)
        XCTAssertEqual(vm.historicalMessageIds, Set(vm.messages.map(\.id)))
        XCTAssertEqual(vm.lastKnownDbSortOrder, stored.last?.sortOrder)
        XCTAssertEqual(vm.lastKnownDbCount, 4)
        XCTAssertTrue(vm.toolSnapshots.isEmpty)
        XCTAssertTrue(vm.pendingThoughtSignatures.isEmpty)
        XCTAssertNil(vm.cachedLatestMarker)
        XCTAssertFalse(vm.canResume)
        XCTAssertFalse(vm.isLoadingSession)
        XCTAssertTrue(vm.hasCompletedInitialLoad)
        XCTAssertEqual(vm.cachedSessionModelId, fx.modelId)
        XCTAssertEqual(AIChatViewModel.activeSessionId, sid)
    }

    func testTokenTotalsSumEveryAssistantRowEvenWhenFoldedIntoOneBubble() async {
        let sid = await fx.makeSession()
        var a1 = R.row(sid, .assistant, [.text("step"), R.call("shell_execute", #"{"command":"ls"}"#, id: "t1")], at: 2)
        a1.tokenUsage = StoredTokenUsage(inputTokens: 100, outputTokens: 10, cacheCreationTokens: 3, cacheReadTokens: 40,
                                         latestContextTokens: nil)
        var a2 = R.assistant(sid, "done", at: 4)
        a2.tokenUsage = StoredTokenUsage(inputTokens: 120, outputTokens: 20, cacheCreationTokens: 0, cacheReadTokens: 50,
                                         latestContextTokens: nil)
        await fx.append([R.user(sid, "q", at: 1), a1, R.row(sid, .user, [R.result("out", id: "t1")], at: 3), a2])

        let vm = await loaded(sid)

        XCTAssertEqual(vm.messages.count, 2)
        XCTAssertEqual(vm.messages[1].usage?.inputTokens, 120, "the bubble keeps the LAST iteration's usage")
        XCTAssertEqual(vm.sessionInputTokens, 220)
        XCTAssertEqual(vm.sessionOutputTokens, 30)
        XCTAssertEqual(vm.sessionCacheReadTokens, 90)
        XCTAssertEqual(vm.sessionCacheWriteTokens, 3)
    }

    func testBlankUserRowIsDroppedFromTranscriptButKeptInHistory() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "  \n ", at: 1), R.assistant(sid, "reply", at: 2)])
        let vm = await loaded(sid)
        XCTAssertEqual(roles(vm), ["assistant"])
        XCTAssertEqual(vm.agentHistory.count, 2)
    }

    func testBridgeRowIsHistoryOnlyAndDoesNotBreakTheFold() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [R.call("shell_execute", #"{"command":"pwd"}"#, id: "t1")], at: 2),
            R.row(sid, .user, [R.result("/root", id: "t1")], at: 3),
            R.assistant(sid, RawMessage.internalBridgeText, at: 4),
            R.user(sid, "new question", at: 5),
            R.assistant(sid, "answer", at: 6),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(roles(vm), ["user", "assistant", "user", "assistant"])
        XCTAssertEqual(blockSummary(vm.messages[1]), ["shell(pwd):/root [success]"])
        XCTAssertEqual(vm.agentHistory.count, 6)
        XCTAssertEqual(vm.lastBadgedAssistantTurnCount, 3, "the bridge counts as an assistant turn")
    }

    func testEmptySessionZeroesTotalsAndLeavesTranscriptAlone() async {
        let sid = await fx.makeSession()
        let vm = AIChatViewModel()
        vm.sessionId = sid
        let stale = ChatMessage(role: .user, content: "from another session")
        vm.messages = [stale]
        vm.agentHistory = [AgentMessage(role: .user, parts: [.text("old")])]
        vm.sessionInputTokens = 9
        vm.sessionCacheWriteTokens = 9
        vm.lastKnownDbSortOrder = 7
        await vm.loadSession()
        // Pinned: an empty session returns before the transcript is rebuilt.
        XCTAssertEqual(vm.messages.map(\.content), ["from another session"])
        XCTAssertEqual(vm.agentHistory.count, 1)
        XCTAssertEqual(vm.sessionInputTokens, 0)
        XCTAssertEqual(vm.sessionCacheWriteTokens, 0)
        XCTAssertEqual(vm.lastKnownDbSortOrder, 0)
        XCTAssertEqual(vm.lastKnownDbCount, 0)
        XCTAssertTrue(vm.hasCompletedInitialLoad)
    }

    // MARK: Agent loops and tool results

    func testAgentLoopFoldsIntoOneBubbleWithResultsApplied() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [.text("looking"), R.call("shell_execute", #"{"command":"ls"}"#, id: "t1")], at: 2),
            R.row(sid, .user, [R.result("a.txt", id: "t1", snapshot: R.textSnapshot("a.txt", duration: 1.5))], at: 3),
            R.row(sid, .assistant, [R.call("file_read", #"{"path":"/a.txt"}"#, id: "t2")], at: 4),
            R.row(sid, .user, [R.result("contents", id: "t2")], at: 5),
            R.assistant(sid, "done", at: 6),
        ])
        let stored = await fx.stored(sid)
        let vm = await loaded(sid)

        XCTAssertEqual(roles(vm), ["user", "assistant"])
        let bubble = vm.messages[1]
        XCTAssertEqual(blockSummary(bubble), [
            "text:looking", "shell(ls):a.txt [success]", "read(/a.txt):contents [success]", "text:done",
        ])
        XCTAssertEqual(bubble.blocks[1].toolDuration, 1.5)
        XCTAssertNil(bubble.blocks[2].toolDuration)
        XCTAssertEqual(bubble.sourceSortOrder, stored[1].sortOrder)
        XCTAssertEqual(bubble.lastSourceSortOrder, stored[5].sortOrder)
        XCTAssertEqual(bubble.content, "looking", "content is the first row's text only")
        XCTAssertEqual(vm.agentHistory.count, 6)
        XCTAssertFalse(vm.canResume)
    }

    func testToolCallWithoutResultIsCancelledAndTheTailIsResumable() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [.text("will read"), R.call("file_read", #"{"path":"/x"}"#, id: "t1")], at: 2),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(blockSummary(vm.messages[1]), ["text:will read", "read(/x):Reading /x... [cancelled]"])
        XCTAssertTrue(vm.canResume)
        XCTAssertEqual(vm.committedBlockCount, 2)
    }

    func testResultStatusesMapToBlockStatusesWithTheFirstOutputLine() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [
                R.call("shell_execute", #"{"command":"a"}"#, id: "t1"),
                R.call("shell_execute", #"{"command":"b"}"#, id: "t2"),
                R.call("shell_execute", #"{"command":"c"}"#, id: "t3"),
                R.call("shell_execute", #"{"command":"d"}"#, id: "t4"),
                R.call("shell_execute", #"{"command":"e"}"#, id: "t5"),
            ], at: 2),
            R.row(sid, .user, [
                R.result("boom\nstack", id: "t1", success: false, status: "failed"),
                R.result("stopped", id: "t2", success: false, status: "cancelled"),
                R.result("legacy bad\nmore", id: "t3", success: false, status: nil),
                R.result("legacy ok", id: "t4", success: true, status: nil),
                R.result("odd", id: "t5", success: false, status: "weird"),
            ], at: 3),
            R.assistant(sid, "end", at: 4),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(blockSummary(vm.messages[1]), [
            "shell(a):boom\nstack [failed(boom)]",
            "shell(b):stopped [cancelled]",
            "shell(c):legacy bad\nmore [failed(legacy bad)]",
            "shell(d):legacy ok [success]",
            "shell(e):odd [failed(odd)]",
            "text:end",
        ])
    }

    /// Pinned: results are applied to the still-running tool blocks in
    /// order, not by tool-use id, so out-of-order parallel results land on
    /// the wrong blocks after a reload.
    func testParallelResultsArePairedByPositionNotById() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [
                R.call("shell_execute", #"{"command":"first"}"#, id: "t1"),
                R.call("shell_execute", #"{"command":"second"}"#, id: "t2"),
            ], at: 2),
            R.row(sid, .user, [R.result("out-2", id: "t2"), R.result("out-1", id: "t1")], at: 3),
            R.assistant(sid, "end", at: 4),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(blockSummary(vm.messages[1]), [
            "shell(first):out-2 [success]", "shell(second):out-1 [success]", "text:end",
        ])
    }

    func testMissingResultInTheMiddleShiftsLaterResultsAndCancelsTheRest() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [
                R.call("shell_execute", #"{"command":"a"}"#, id: "t1"),
                R.call("shell_execute", #"{"command":"b"}"#, id: "t2"),
                R.call("shell_execute", #"{"command":"c"}"#, id: "t3"),
            ], at: 2),
            R.row(sid, .user, [R.result("A", id: "t1"), R.result("C", id: "t3")], at: 3),
            R.assistant(sid, "end", at: 4),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(blockSummary(vm.messages[1]), [
            "shell(a):A [success]", "shell(b):C [success]", "shell(c):$ c [cancelled]", "text:end",
        ])
    }

    func testResultRowBeforeAnyAssistantIsIgnoredByTheTranscript() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.row(sid, .user, [R.result("orphan", id: "t9")], at: 1),
            R.user(sid, "q", at: 2),
            R.assistant(sid, "a", at: 3),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(roles(vm), ["user", "assistant"])
        XCTAssertEqual(vm.agentHistory.count, 3)
    }

    func testBrowserResultMediaSetsTheImagePathOnLaterRowsOnly() async {
        let sid = await fx.makeSession()
        let shot = MediaRef(id: "m1", relativePath: "\(sid)/browser/shot.png", mimeType: "image/png", originalFileName: nil)
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [R.call("browser_use", #"{"action":"screenshot"}"#, id: "t1")], at: 2),
            R.row(sid, .user, [R.result("taken", id: "t1", mediaRef: shot, pageURL: "https://example.com")], at: 3),
            R.assistant(sid, "end", at: 4),
        ])
        let vm = await loaded(sid)
        let block = vm.messages[1].blocks[0]
        XCTAssertEqual(block.toolStatus, .success)
        XCTAssertEqual(block.content, "taken")
        XCTAssertTrue(block.imageFilePath?.hasSuffix("\(sid)/browser/shot.png") ?? false)
        XCTAssertNil(block.browserURL, "the cross-row pass doesn't copy pageURL")
    }

    func testResultInTheSameRowAsItsCallIsAppliedByTheMapper() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [R.call("shell_execute", #"{"command":"x"}"#, id: "t1"),
                                    R.result("inline", id: "t1", success: false, status: "failed")], at: 2),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(blockSummary(vm.messages[1]), ["shell(x):inline [failed()]"])
        XCTAssertTrue(vm.canResume, "an assistant tail holding a tool call looks interrupted")
    }

    // MARK: Thinking, signatures, media, interrupts, errors

    func testReasoningShowsAsThinkingOnlyWhenTheSessionHasThinkingOn() async {
        let sid = await fx.makeSession()
        var a = R.assistant(sid, "answer", at: 2)
        a.reasoningContent = "pondering"
        await fx.append([R.user(sid, "q", at: 1), a])

        let off = await loaded(sid)
        XCTAssertEqual(blockSummary(off.messages[1]), ["text:answer"])
        XCTAssertEqual(off.agentHistory[1].reasoningContent, "pondering")

        var cfg = SessionInferenceConfig()
        cfg.thinkingLevel = .medium
        ProviderConfigStore.shared.setInferenceConfig(cfg, for: sid)
        let on = await loaded(sid)
        XCTAssertEqual(blockSummary(on.messages[1]), ["thinking:pondering", "text:answer"])
    }

    func testThoughtSignaturesAreRestoredFromEveryToolCall() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [R.call("shell_execute", id: "t1", signature: "sig-1"),
                                    R.call("shell_execute", id: "t2")], at: 2),
            R.row(sid, .user, [R.result("1", id: "t1"), R.result("2", id: "t2")], at: 3),
            R.row(sid, .assistant, [R.call("shell_execute", id: "t3", signature: "sig-3")], at: 4),
            R.row(sid, .user, [R.result("3", id: "t3")], at: 5),
            R.assistant(sid, "end", at: 6),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(vm.pendingThoughtSignatures.count, 2)
        XCTAssertEqual(vm.pendingThoughtSignatures["t1"]?.thoughtSignature, "sig-1")
        XCTAssertEqual(vm.pendingThoughtSignatures["t3"]?.thoughtSignature, "sig-3")
    }

    func testThoughtSignaturesAreResetEvenWhenNoneArePersisted() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2)])
        let vm = await loaded(sid) { vm in
            vm.pendingThoughtSignatures = ["stale": ToolCallMetadata(thoughtSignature: "x")]
        }
        XCTAssertTrue(vm.pendingThoughtSignatures.isEmpty)
    }

    func testAssistantMediaBecomesAnImageBlockAndMissingFilesLeaveHistory() async {
        let sid = await fx.makeSession()
        let ref = MediaRef(id: "m2", relativePath: "\(sid)/attachments/missing.png", mimeType: "image/png",
                           originalFileName: "missing.png")
        await fx.append([R.user(sid, "q", at: 1), R.row(sid, .assistant, [.text("see"), .mediaRef(ref)], at: 2)])
        let vm = await loaded(sid)
        XCTAssertEqual(vm.messages[1].blocks.count, 2)
        XCTAssertTrue(vm.messages[1].blocks[1].imageFilePath?.hasSuffix("attachments/missing.png") ?? false)
        XCTAssertEqual(vm.agentHistory[1].parts.count, 1, "media without a file isn't replayed to the model")
    }

    func testStreamInterruptCountComesFromTheFirstRowOfAFold() async {
        let sid = await fx.makeSession()
        var a1 = R.row(sid, .assistant, [R.call("shell_execute", id: "t1")], at: 2)
        a1.streamInterruptCount = 2
        var a2 = R.assistant(sid, "end", at: 4)
        a2.streamInterruptCount = 5
        await fx.append([R.user(sid, "q", at: 1), a1, R.row(sid, .user, [R.result("r", id: "t1")], at: 3), a2])
        let vm = await loaded(sid)
        XCTAssertEqual(vm.messages[1].streamInterruptCount, 2)
    }

    func testPersistedErrorSurvivesOnlyWhenItSitsOnTheLastRowOfTheRun() async {
        let sid = await fx.makeSession()
        let staleErr = R.row(sid, .assistant, [R.call("shell_execute", id: "t1")], at: 2)
        let later = R.assistant(sid, "recovered", at: 4)
        let tailErr = R.assistant(sid, "partial", at: 6)
        await fx.append([R.user(sid, "q1", at: 1), staleErr, R.row(sid, .user, [R.result("r", id: "t1")], at: 3),
                         later, R.user(sid, "q2", at: 5), tailErr])
        await ChatStore.shared.updateMessageErrorInfo(messageId: staleErr.id, errorInfo: "stalled")
        await ChatStore.shared.updateMessageErrorInfo(messageId: tailErr.id, errorInfo: "network down")

        let vm = await loaded(sid)
        XCTAssertEqual(roles(vm), ["user", "assistant", "user", "assistant"])
        XCTAssertNil(vm.messages[1].error, "a later row in the same run clears a mid-run error")
        XCTAssertEqual(vm.messages[3].error, "network down")
    }

    func testErrorOnAContinuationRowIsCarriedOntoTheBubble() async {
        let sid = await fx.makeSession()
        let a1 = R.row(sid, .assistant, [R.call("shell_execute", id: "t1")], at: 2)
        let a2 = R.assistant(sid, "partial", at: 4)
        await fx.append([R.user(sid, "q", at: 1), a1, R.row(sid, .user, [R.result("r", id: "t1")], at: 3), a2])
        await ChatStore.shared.updateMessageErrorInfo(messageId: a2.id, errorInfo: "rate limited")
        let vm = await loaded(sid)
        XCTAssertEqual(vm.messages[1].error, "rate limited")
    }

    // MARK: Tool snapshots

    func testSnapshotsCarryToolNamesAndFileWritesRecoverTheirContent() async {
        let sid = await fx.makeSession()
        let longContent = (1...250).map { "line \($0)" }.joined(separator: "\n")
        let writeInput = String(data: try! JSONSerialization.data(withJSONObject: ["path": "/f.txt", "content": longContent]),
                                encoding: .utf8)!
        await fx.append([
            R.user(sid, "q", at: 1),
            R.row(sid, .assistant, [
                R.call("shell_execute", #"{"command":"ls"}"#, id: "s1"),
                R.call("file_write", writeInput, id: "w1"),
                R.call("file_write", #"{"path":"/g.txt"}"#, id: "w2"),
                R.call("file_write", #"{"path":"/h.txt","content":"fresh"}"#, id: "w3"),
            ], at: 2),
            R.row(sid, .user, [
                R.result("ls out", id: "s1", snapshot: R.textSnapshot("tail", duration: 0.5)),
                R.result("Wrote to /f.txt", id: "w1", snapshot: R.textSnapshot("Wrote to /f.txt", duration: 2)),
                R.result("Appended to /g.txt", id: "w2", snapshot: R.textSnapshot("Appended to /g.txt")),
                R.result("written", id: "w3", snapshot: R.textSnapshot("new-format preview")),
                R.result("no call", id: "x1", snapshot: R.textSnapshot("orphan")),
                R.result("plain", id: "s1"),
            ], at: 3),
            R.assistant(sid, "end", at: 4),
        ])
        let vm = await loaded(sid)
        XCTAssertEqual(vm.toolSnapshots.map(\.id), ["s1", "w1", "w2", "w3", "x1"])
        XCTAssertEqual(vm.toolSnapshots.map(\.toolName), ["shell_execute", "file_write", "file_write", "file_write", "tool"])
        XCTAssertEqual(vm.toolSnapshots[0].snapshot.text, "tail")
        let recovered = vm.toolSnapshots[1].snapshot
        XCTAssertEqual(recovered.text, (1...200).map { "line \($0)" }.joined(separator: "\n"))
        XCTAssertEqual(recovered.duration, 2)
        XCTAssertNil(recovered.mediaRef)
        XCTAssertEqual(vm.toolSnapshots[2].snapshot.text, "Appended to /g.txt", "nothing to recover without content")
        XCTAssertEqual(vm.toolSnapshots[3].snapshot.text, "new-format preview")
        XCTAssertEqual(vm.toolSnapshots[4].snapshot.text, "orphan")
    }

    // MARK: Compact markers

    /// Five turns: u0 a1 u2 a3 u4 a5, created at t = 10…15.
    private func seedSixRows(_ sid: String) async -> [RawMessage] {
        await fx.append([
            R.user(sid, "u0", at: 10), R.assistant(sid, "a1", at: 11),
            R.user(sid, "u2", at: 12), R.assistant(sid, "a3", at: 13),
            R.user(sid, "u4", at: 14), R.assistant(sid, "a5", at: 15),
        ])
        return await fx.stored(sid)
    }

    private func insert(_ marker: CompactMarker) async {
        await ChatStore.shared.insertCompactMarker(marker)
    }

    private func dividerShape(_ vm: AIChatViewModel) -> [String] {
        vm.messages.map { m in
            if m.role == .compactDivider { return "|\(m.content)|" }
            return m.isCompactedHistory ? "~\(m.content)" : m.content
        }
    }

    func testFirstKeptMessageIdPutsTheDividerBeforeThatRow() async {
        let sid = await fx.makeSession()
        let rows = await seedSixRows(sid)
        await insert(ChatStoreFixtures.marker(sid, summary: "S", firstKeptSortOrder: 99, createdAt: 20,
                                              boundaryMessageId: rows[4].id, firstKeptMessageId: rows[2].id,
                                              lastCompactedMessageId: rows[1].id))
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm), ["~u0", "~a1", "|2 messages compacted|", "u2", "a3", "u4", "a5"])
        XCTAssertEqual(vm.messages[2].compactSummary, "S")
        XCTAssertEqual(vm.cachedLatestMarker?.summary, "S")
        XCTAssertEqual(vm.agentHistory.count, 6, "history is never trimmed on load")
    }

    func testBoundaryMessageIdIsUsedWhenFirstKeptIsAbsent() async {
        let sid = await fx.makeSession()
        let rows = await seedSixRows(sid)
        await insert(ChatStoreFixtures.marker(sid, firstKeptSortOrder: 0, createdAt: 20, boundaryMessageId: rows[4].id))
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm), ["~u0", "~a1", "~u2", "~a3", "|4 messages compacted|", "u4", "a5"])
    }

    func testOrphanedFirstKeptFallsBackToTheLegacySortOrder() async {
        let sid = await fx.makeSession()
        let rows = await seedSixRows(sid)
        await insert(ChatStoreFixtures.marker(sid, firstKeptSortOrder: rows[3].sortOrder, createdAt: 20,
                                              firstKeptMessageId: "gone"))
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm), ["~u0", "~a1", "~u2", "|3 messages compacted|", "a3", "u4", "a5"])
    }

    func testUnresolvableLegacyMarkerPutsTheDividerOnTopWithNothingGrey() async {
        let sid = await fx.makeSession()
        _ = await seedSixRows(sid)
        await insert(ChatStoreFixtures.marker(sid, firstKeptSortOrder: 500, createdAt: 20, firstKeptMessageId: "gone"))
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm), ["|0 messages compacted|", "u0", "a1", "u2", "a3", "u4", "a5"])
    }

    /// Pinned: a boundary row that was folded into an earlier bubble (a
    /// tool-result row or an assistant continuation) is matched only against
    /// each bubble's FIRST sort order, so it misses and nothing is greyed.
    func testBoundaryOnAFoldedRowMissesAndGreysNothing() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 10),
            R.row(sid, .assistant, [R.call("shell_execute", id: "t1")], at: 11),
            R.row(sid, .user, [R.result("r", id: "t1")], at: 12),
            R.assistant(sid, "end", at: 13),
            R.user(sid, "next", at: 14),
        ])
        let rows = await fx.stored(sid)
        await insert(ChatStoreFixtures.marker(sid, createdAt: 20, firstKeptMessageId: rows[3].id))
        let vm = await loaded(sid)
        XCTAssertEqual(vm.messages.first?.role, .compactDivider)
        XCTAssertFalse(vm.messages.contains { $0.isCompactedHistory })
    }

    func testCompactAllMarkerPutsTheDividerAfterTheLastCompactedRow() async {
        let sid = await fx.makeSession()
        let rows = await seedSixRows(sid)
        await insert(ChatStoreFixtures.marker(sid, firstKeptSortOrder: rows[1].sortOrder, createdAt: 20,
                                              lastCompactedMessageId: rows[3].id))
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm), ["~u0", "~a1", "~u2", "~a3", "|4 messages compacted|", "u4", "a5"])
    }

    func testCompactAllWithOrphanedAnchorHealsByCreatedAtAndRewritesTheMarker() async {
        let sid = await fx.makeSession()
        let rows = await seedSixRows(sid)
        let marker = ChatStoreFixtures.marker(sid, summary: "S", compactedCount: 3, createdAt: 12.5,
                                              lastCompactedMessageId: "gone")
        await insert(marker)
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm), ["~u0", "~a1", "~u2", "|3 messages compacted|", "a3", "u4", "a5"])
        let healed = await ChatStore.shared.latestCompactMarker(sessionId: sid)
        XCTAssertEqual(healed?.id, marker.id)
        XCTAssertEqual(healed?.lastCompactedMessageId, rows[2].id)
        XCTAssertEqual(healed?.version, 2)
        XCTAssertEqual(healed?.firstKeptSortOrder, rows[5].sortOrder + 1)
        XCTAssertEqual(vm.cachedLatestMarker?.lastCompactedMessageId, rows[2].id)
        XCTAssertEqual(vm.cachedLatestMarker?.version, 2)
    }

    func testCompactAllThatCannotHealKeepsTheLastThreeUserTurnsActive() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "u0", at: 10), R.assistant(sid, "a1", at: 11),
            R.user(sid, "u2", at: 12), R.assistant(sid, "a3", at: 13),
            R.user(sid, "u4", at: 14), R.assistant(sid, "a5", at: 15),
            R.user(sid, "u6", at: 16), R.assistant(sid, "a7", at: 17),
        ])
        await insert(ChatStoreFixtures.marker(sid, createdAt: 1, lastCompactedMessageId: "gone"))
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm), ["~u0", "~a1", "|2 messages compacted|", "u2", "a3", "u4", "a5", "u6", "a7"])
        let stored = await ChatStore.shared.latestCompactMarker(sessionId: sid)
        XCTAssertEqual(stored?.version, 1, "no rewrite without an anchor")
    }

    func testVersionTwoMarkerMatchesAnAnchorInsideAFoldedBubble() async {
        let sid = await fx.makeSession()
        await fx.append([
            R.user(sid, "q", at: 10),
            R.row(sid, .assistant, [R.call("shell_execute", id: "t1")], at: 11),
            R.row(sid, .user, [R.result("r", id: "t1")], at: 12),
            R.assistant(sid, "end", at: 13),
            R.user(sid, "next", at: 14),
            R.assistant(sid, "fine", at: 15),
        ])
        let rows = await fx.stored(sid)
        await insert(ChatStoreFixtures.marker(sid, createdAt: 20, firstKeptMessageId: rows[0].id,
                                              lastCompactedMessageId: rows[3].id, version: 2))
        let vm = await loaded(sid)
        XCTAssertEqual(dividerShape(vm).map { $0.hasPrefix("~") ? "~" : $0 }, ["~", "~", "|2 messages compacted|", "next", "fine"])
    }

    func testVersionTwoOrphanHealsAndUnhealableGoesToTheTop() async {
        let sid = await fx.makeSession()
        let rows = await seedSixRows(sid)
        await insert(ChatStoreFixtures.marker(sid, createdAt: 13.5, lastCompactedMessageId: "gone", version: 2))
        let healedVM = await loaded(sid)
        XCTAssertEqual(dividerShape(healedVM), ["~u0", "~a1", "~u2", "~a3", "|4 messages compacted|", "u4", "a5"])
        let healed = await ChatStore.shared.latestCompactMarker(sessionId: sid)
        XCTAssertEqual(healed?.lastCompactedMessageId, rows[3].id)

        let sid2 = await fx.makeSession()
        _ = await seedSixRows(sid2)
        await insert(ChatStoreFixtures.marker(sid2, createdAt: 1, lastCompactedMessageId: nil, version: 2))
        let topVM = await loaded(sid2)
        XCTAssertEqual(dividerShape(topVM).first, "|0 messages compacted|")
        XCTAssertFalse(topVM.messages.contains { $0.isCompactedHistory })
    }

    // MARK: Resume eligibility

    func testResumeEligibilityFollowsTheHistoryTail() async {
        func canResume(_ rows: (String) -> [RawMessage]) async -> Bool {
            let sid = await fx.makeSession()
            await fx.append(rows(sid))
            return await loaded(sid).canResume
        }
        let finished = await canResume { [R.user($0, "q", at: 1), R.assistant($0, "a", at: 2)] }
        XCTAssertFalse(finished)
        let unanswered = await canResume { [R.user($0, "q", at: 1), R.assistant($0, "a", at: 2), R.user($0, "more", at: 3)] }
        XCTAssertTrue(unanswered)
        let stopped = await canResume {
            [R.user($0, "q", at: 1), R.user($0, "The user stopped the previous response. Continue.", at: 2)]
        }
        XCTAssertTrue(stopped)
        let resultsTail = await canResume { sid in
            [R.user(sid, "q", at: 1), R.row(sid, .assistant, [R.call("shell_execute", id: "t1")], at: 2),
             R.row(sid, .user, [R.result("r", id: "t1")], at: 3)]
        }
        XCTAssertTrue(resultsTail)
    }

    func testStaleCanResumeIsClearedWhenTheTailIsFinished() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2)])
        let vm = await loaded(sid) { $0.canResume = true }
        XCTAssertFalse(vm.canResume)
    }

    func testCommittedBlockCountIsOnlyTakenWhenCanResumeFlipsOn() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1),
                         R.row(sid, .assistant, [.text("x"), R.call("shell_execute", id: "t1")], at: 2)])
        let vm = await loaded(sid) { vm in
            vm.canResume = true
            vm.committedBlockCount = 42
        }
        XCTAssertTrue(vm.canResume)
        XCTAssertEqual(vm.committedBlockCount, 42, "already resumable: the count is left alone")
    }

    func testActiveSessionIsNotMarkedResumable() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.user(sid, "again", at: 2)])
        SessionActivityTracker.shared.setActive(sid, source: "test")
        defer { SessionActivityTracker.shared.setInactive(sid, source: "test") }
        let vm = await loaded(sid)
        XCTAssertFalse(vm.canResume)
    }

    // MARK: Load side effects

    func testLoadClearsTransientCompactPromptsAndReadsSessionFlags() async {
        let sid = await fx.makeSession(title: "Titled")
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2)])
        await ChatStore.shared.setMemoryEnabled(sessionId: sid, enabled: false)
        let vm = await loaded(sid) { vm in
            vm.skipCompactCheck = true
            vm.showCompactBeforeSendPrompt = true
            vm.pendingSendText = "draft"
            vm.memoryEnabled = true
        }
        XCTAssertFalse(vm.skipCompactCheck)
        XCTAssertFalse(vm.showCompactBeforeSendPrompt)
        XCTAssertNil(vm.pendingSendText)
        XCTAssertFalse(vm.memoryEnabled)
        XCTAssertEqual(vm.titleGenAttempts, 3)
    }

    func testUntitledSessionKeepsTitleAttempts() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2)])
        let vm = await loaded(sid) { $0.titleGenAttempts = 1 }
        XCTAssertEqual(vm.titleGenAttempts, 1)
    }

    // MARK: Reload from DB

    func testReloadPicksUpNewRowsAndSkipsWhenNothingChanged() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2)])
        let vm = await loaded(sid)
        let hashBefore = AIChatViewModel.computeOrderHash(of: await fx.stored(sid))

        await vm.reloadMessagesFromDB(reason: "test")
        XCTAssertEqual(vm.messages.count, 2)
        XCTAssertEqual(vm.lastKnownDbOrderHash, hashBefore)

        await fx.append([R.user(sid, "more", at: 3), R.assistant(sid, "b", at: 4)])
        await vm.reloadMessagesFromDB(reason: "test")
        XCTAssertEqual(vm.messages.map(\.content), ["q", "a", "more", "b"])
        XCTAssertEqual(vm.lastKnownDbCount, 4)
        let after = await fx.stored(sid)
        XCTAssertEqual(vm.lastKnownDbOrderHash, AIChatViewModel.computeOrderHash(of: after))
    }

    func testReloadWhileBusyIsDeferred() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2)])
        let vm = await loaded(sid)
        await fx.append([R.user(sid, "more", at: 3)])
        vm.isTruncatingForRetry = true
        await vm.reloadMessagesFromDB(reason: "test")
        XCTAssertTrue(vm.pendingSyncReloadOnIdle)
        XCTAssertEqual(vm.messages.count, 2)
        vm.isTruncatingForRetry = false
    }

    func testReloadDetectsRemovedRows() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2),
                         R.user(sid, "x", at: 3), R.assistant(sid, "y", at: 4)])
        let vm = await loaded(sid)
        await ChatStore.shared.deleteMessagesAfter(sessionId: sid, keepCount: 2)
        await vm.reloadMessagesFromDB(reason: "test")
        XCTAssertEqual(vm.messages.map(\.content), ["q", "a"])
        XCTAssertEqual(vm.lastKnownDbCount, 2)
    }

    /// Pinned: an unanswered user tail makes the session resumable without
    /// taking a committed block count (the last bubble isn't an assistant),
    /// so the earlier assistant bubble counts as "unpersisted" and every
    /// reload is deferred until the session stops being resumable.
    func testReloadIsDeferredWhileResumableWithAnUnansweredUserTail() async {
        let sid = await fx.makeSession()
        await fx.append([R.user(sid, "q", at: 1), R.assistant(sid, "a", at: 2), R.user(sid, "x", at: 3)])
        let vm = await loaded(sid)
        XCTAssertTrue(vm.canResume)
        XCTAssertEqual(vm.committedBlockCount, 0)
        await fx.append([R.assistant(sid, "late reply", at: 4)])
        await vm.reloadMessagesFromDB(reason: "test")
        XCTAssertTrue(vm.pendingSyncReloadOnIdle)
        XCTAssertEqual(vm.messages.count, 3)
    }

    func testReloadWithoutSessionIsANoOp() async {
        let vm = AIChatViewModel()
        vm.lastKnownDbCount = 3
        await vm.reloadMessagesFromDB(reason: "test")
        XCTAssertEqual(vm.lastKnownDbCount, 3)
        XCTAssertFalse(vm.pendingSyncReloadOnIdle)
    }

    func testOrderHashDependsOnIdsAndSortOrders() {
        var a = SessionRows.user("s", "x", id: "1")
        var b = SessionRows.user("s", "y", id: "2")
        a.sortOrder = 0
        b.sortOrder = 1
        let base = AIChatViewModel.computeOrderHash(of: [a, b])
        XCTAssertEqual(base, AIChatViewModel.computeOrderHash(of: [a, b]))
        XCTAssertNotEqual(base, AIChatViewModel.computeOrderHash(of: [b, a]))
        var c = b
        c.sortOrder = 5
        XCTAssertNotEqual(base, AIChatViewModel.computeOrderHash(of: [a, c]))
        let other = SessionRows.user("s", "different text", id: "2")
        var d = other
        d.sortOrder = 1
        XCTAssertEqual(base, AIChatViewModel.computeOrderHash(of: [a, d]), "content isn't hashed")
    }
}
