import AVFoundation
import Combine
import XCTest
@testable import Senko

/// Contract tests for `docs/cleanroom/ios/chat-view-model-holes.md`: the
/// regions of the chat view model and its helpers that were cut and refilled.
/// A test name carries its hole number, or `RF1` for the Stop situations of
/// review focus 1. Every turn runs on a scripted provider (no network, no
/// keys); rows go to the simulator's own store under ids the fixture removes.
@MainActor
final class ChatViewModelHolesTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var vm: AIChatViewModel { h.vm }
    private var bag: Set<AnyCancellable> = []
    private var savedMuted = false
    /// While true, a second of the retry countdown does not pass.
    private var retryCountdownHeld = false
    /// While true, the queue's wait after a Stop does not end.
    private var queueResumeHeld = false
    /// Set once the queue's task has reached its wait.
    private var queueResumeWaiting = false

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        savedMuted = VoiceOutputState.shared.isMuted
        h.provider.script(.reply(S.text("Answer one.") + [S.usage(10, 3), S.endTurn]))
        await send("first")
    }

    override func tearDown() async throws {
        bag.removeAll()
        vm.cancel()
        vm.releasePostStopSyncHold(reason: "test end")
        VoiceOutputState.shared.isMuted = savedMuted
        await h.stop()
        h = nil
    }

    // MARK: Support

    private func settle() async {
        let vm = h.vm!
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing }
        try? await Task.sleep(nanoseconds: 600_000_000)
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    private func send(_ text: String) async {
        vm.inputText = text
        vm.send()
        await settle()
    }

    /// Starts a send and waits (bounded) until `ready`; fails the test when it never is.
    private func startTurn(_ text: String, until ready: @escaping (AIChatViewModel) -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        let vm = h.vm!
        vm.inputText = text
        vm.send()
        let reached = await h.waitUntil(timeout: 20) { ready(vm) }
        XCTAssertTrue(reached, "the turn never reached the state this test stops in", file: file, line: line)
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    private func enqueue(_ text: String, attachments: [InputAttachment] = []) {
        vm.inputText = text
        vm.attachments = attachments
        vm.enqueuePrompt()
    }

    private func transcript() async -> String {
        let rows = await h.rows()
        let vm = h.vm!
        var out = "UI\n" + AgentTranscript.ui(vm)
        out += "\nHISTORY\n" + AgentTranscript.history(vm, rows: rows)
        out += "\nROWS\n" + AgentTranscript.rows(rows, entries: h.entries)
        out += "\nREQUESTS\n" + AgentTranscript.requests(h.provider)
        out += "\nSTATE processing=\(vm.isProcessing) canResume=\(vm.canResume) cancelled=\(vm.userDidCancel) committed=\(vm.committedBlockCount)/\(vm.prevCommittedBlockCount)"
        out += " retry=\(vm.autoRetryAttempt)/\(vm.autoRetryCountdown) queue=\(vm.promptQueue.map(\.text)) input=\(vm.inputText.debugDescription) error=\(vm.errorMessage ?? "nil")"
        for (i, entry) in h.entries.enumerated() { out = out.replacingOccurrences(of: entry.model.id, with: "<model\(i)>") }
        return out
    }

    private func check(_ name: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) async {
        let actual = await transcript()
        XCTAssertEqual(actual, expected, "golden \(name)", file: file, line: line)
    }

    /// No spinner is left: not processing, no retry row, no reply waiting for
    /// its first chunk and no tool block still streaming or running.
    private func assertNoSpinner(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(vm.isProcessing, "processing", file: file, line: line)
        XCTAssertFalse(vm.isSuspended, "suspended", file: file, line: line)
        XCTAssertEqual(vm.autoRetryAttempt, 0, "retry attempt", file: file, line: line)
        XCTAssertEqual(vm.autoRetryCountdown, 0, "retry countdown", file: file, line: line)
        for message in vm.messages {
            XCTAssertFalse(message.isAwaitingModelResponse, "a reply still waits for its first chunk", file: file, line: line)
            for block in message.blocks {
                switch block.toolStatus {
                case .streaming, .running: XCTFail("a tool block still spins: \(block.kind)", file: file, line: line)
                default: break
                }
            }
        }
    }

    /// The send after a Stop: answered, stored and idle again.
    private func assertNextSendWorks(file: StaticString = #filePath, line: UInt = #line) async {
        let before = h.provider.requests.count
        h.provider.script(.reply(S.text("After the stop.") + [S.usage(40, 5), S.endTurn]))
        await send("next")
        XCTAssertEqual(h.provider.requests.count, before + 1, "one request for the next send", file: file, line: line)
        XCTAssertEqual(h.provider.unplayedSteps, 0, file: file, line: line)
        XCTAssertEqual(vm.messages.last?.role, .assistant, file: file, line: line)
        XCTAssertEqual(vm.messages.last?.blocks.last?.content, "After the stop.", file: file, line: line)
        XCTAssertNil(vm.messages.last?.error, file: file, line: line)
        XCTAssertNil(vm.errorMessage, file: file, line: line)
        XCTAssertFalse(vm.canResume, file: file, line: line)
        assertNoSpinner(file: file, line: line)
        let rows = await h.rows()
        XCTAssertEqual(rows.last?.role, .assistant, file: file, line: line)
        guard case .text(let stored)? = rows.last?.parts.first else {
            return XCTFail("the next reply is stored as text", file: file, line: line)
        }
        XCTAssertEqual(stored, "After the stop.", file: file, line: line)
        XCTAssertEqual(rows.dropLast().last?.role, .user, file: file, line: line)
        XCTAssertEqual(vm.lastKnownDbOrderHash, AIChatViewModel.computeOrderHash(of: rows),
                       "the finished turn re-reads the stored order", file: file, line: line)
    }

    // MARK: RF1 — Stop while a reply is streaming

    func testRF1_StopWhileStreaming_KeepsThePartialReplyAndTheNextSendWorks() async {
        h.provider.script(.stall(S.text("Partial ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        let orderBefore = vm.lastKnownDbOrderHash
        vm.cancel()
        XCTAssertFalse(vm.isProcessing, "Stop frees the composer at once")
        XCTAssertNil(vm.currentTask, "nothing queued: no follow-up task")
        await settle()
        await check("stopStreaming", Self.stopStreamingGolden)
        assertNoSpinner()
        let stoppedRows = await h.rows()
        XCTAssertEqual(vm.lastKnownDbOrderHash, orderBefore, "a stopped turn skips the end-of-turn re-read")
        XCTAssertNotEqual(orderBefore, AIChatViewModel.computeOrderHash(of: stoppedRows), "which would have changed it")
        await assertNextSendWorks()
        await check("stopStreaming+next", Self.stopStreamingNextGolden)
    }

    // MARK: RF1 — Stop while a tool is running

    func testRF1_StopWhileAToolRuns_KeepsTheCancelledResultAndTheNextSendWorks() async {
        h.provider.script(.reply(S.text("Running it.")
            + S.tool("t1", "shell_execute", ["tool_title": "wait", "command": "true", "delay": 30]) + [S.usage(20, 4), S.toolUse]))
        await startTurn("second") { vm in
            vm.messages.last?.blocks.contains { $0.toolUseId == "t1" && $0.content.hasPrefix("⏳") } == true
        }
        let toolBlock = vm.messages.last?.blocks.first { $0.toolUseId == "t1" }
        XCTAssertEqual(toolBlock?.toolStatus, .running, "the tool is running when Stop is pressed")
        vm.cancel()
        XCTAssertFalse(vm.isProcessing)
        await settle()
        await check("stopTool", Self.stopToolGolden)
        assertNoSpinner()
        XCTAssertEqual(h.provider.requests.count, 2, "no request follows the stopped tool")
        await assertNextSendWorks()
        await check("stopTool+next", Self.stopToolNextGolden)
    }

    // MARK: RF1 — Stop during a retry wait

    func testRF1_StopDuringARetryWait_EndsTheCountdownAndTheNextSendWorks() async {
        // A second of the countdown lasts until Stop has been pressed and then no time at all; a cancelled turn
        // leaves it by throwing, as it leaves the real second.
        let savedSleep = AIChatViewModel.retrySleep
        defer { AIChatViewModel.retrySleep = savedSleep }
        retryCountdownHeld = true
        AIChatViewModel.retrySleep = { [weak self] _ in
            while true {
                let held = await MainActor.run { self?.retryCountdownHeld ?? false }
                if !held {
                    try Task.checkCancellation()
                    return
                }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        // The first failure is retried at once; the second starts the countdown (3 s).
        h.provider.script(.refuse(Senko.LLMError.transientError(message: "blip")),
                          .refuse(Senko.LLMError.transientError(message: "blip again")))
        await startTurn("second") { $0.autoRetryAttempt == 1 && $0.autoRetryCountdown > 0 }
        XCTAssertEqual(vm.autoRetryAttempt, 1, "Stop lands inside the first retry wait")
        XCTAssertTrue(vm.isProcessing)
        vm.cancel()
        XCTAssertEqual(vm.autoRetryAttempt, 0, "Stop clears the retry row at once")
        XCTAssertEqual(vm.autoRetryCountdown, 0)
        XCTAssertFalse(vm.isProcessing)
        // The countdown now runs out at once: were the retry still alive, its request would open inside this window.
        retryCountdownHeld = false
        try? await Task.sleep(nanoseconds: 600_000_000)
        await settle()
        XCTAssertEqual(h.provider.requests.count, 3, "the stopped retry never asks again")
        await check("stopRetryWait", Self.stopRetryWaitGolden)
        assertNoSpinner()
        await assertNextSendWorks()
        await check("stopRetryWait+next", Self.stopRetryWaitNextGolden)
    }

    // MARK: RF1 — Stop twice in a row

    func testRF1_StopTwiceInARow_IsTheSameAsOnce() async {
        h.provider.script(.stall(S.text("Partial ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        vm.cancel()
        vm.cancel()
        await settle()
        await check("stopTwice", Self.stopStreamingGolden)
        vm.cancel()
        await settle()
        // Fixed after the rewrite (known bug 10): a Stop with nothing running leaves no cancellation behind.
        await check("stopThrice", Self.stopStreamingGolden)
        assertNoSpinner()
        await assertNextSendWorks()
        await check("stopTwice+next", Self.stopStreamingNextGolden)
    }

    /// A second Stop while the queue's own turn streams: that turn is stopped the same way.
    func testRF1_StopAgainWhileTheQueuedTurnStreams() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued")
        h.provider.script(.stall(S.text("Queued ", "partial")))
        vm.cancel()
        let reached = await h.waitUntil(timeout: 20) { [vm] in
            vm.messages.count == 6 && vm.messages.last?.blocks.first?.content.isEmpty == false
        }
        XCTAssertTrue(reached, "the queued prompt's turn started after the first Stop")
        XCTAssertTrue(vm.isProcessing, "the queue's turn shows as running")
        try? await Task.sleep(nanoseconds: 300_000_000)
        vm.cancel()
        XCTAssertFalse(vm.isProcessing)
        await settle()
        await check("stopQueuedTurn", Self.stopQueuedTurnGolden)
        assertNoSpinner()
        await assertNextSendWorks()
    }

    // MARK: Fixed after the rewrite — Stop and Send racing (known bugs 16 to 18)

    /// Known bug 16: a second Stop inside the queue's 200 ms wait, after the queued prompt was withdrawn,
    /// leaves the chat idle; the waiting task does not mark it as running again.
    func testRF1_ASecondStopDuringTheQueueWaitLeavesNoSpinner() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued")
        let requests = h.provider.requests.count
        vm.cancel()
        XCTAssertNotNil(vm.currentTask, "precondition: the queue's task waits")
        let bubble = try? XCTUnwrap(vm.messages.first { $0.isQueued })
        if let bubble { vm.withdrawQueuedMessage(bubble.id) }
        XCTAssertTrue(vm.promptQueue.isEmpty, "precondition: the prompt was taken back")
        vm.cancel()
        await settle()
        assertNoSpinner()
        XCTAssertEqual(h.provider.requests.count, requests, "nothing was sent")
        await assertNextSendWorks()
    }

    /// Known bug 17: a Stop during a queued turn that the turn's own task drained ends that task there: no
    /// end-of-turn re-read and no completion runs after it.
    func testRF1_StopDuringADrainedTurnSkipsTheEndOfTheTurn() async {
        h.provider.onRequest = { [weak self] number in
            guard let self, number == 2 else { return }
            self.enqueue("queued")
        }
        // A failed turn hands its queued prompt to the drain of its own task (as in hole 10).
        h.provider.script(.breakOff(S.text("Par"), Senko.LLMError.providerError(message: "boom")),
                          .stall(S.text("Queued ", "partial")))
        vm.inputText = "second"
        vm.send()
        let provider = h.provider
        let reached = await h.waitUntil(timeout: 20) { [vm] in
            provider.requests.count == 3 && vm.messages.last?.blocks.contains { $0.content.hasPrefix("Queued") } == true
        }
        h.provider.onRequest = nil
        XCTAssertTrue(reached, "precondition: the queued prompt's turn streams")
        try? await Task.sleep(nanoseconds: 300_000_000)
        let orderBefore = vm.lastKnownDbOrderHash
        vm.cancel()
        await settle()
        assertNoSpinner()
        XCTAssertEqual(vm.lastKnownDbOrderHash, orderBefore, "a stopped turn skips the end-of-turn re-read")
        let rows = await h.rows()
        XCTAssertNotEqual(orderBefore, AIChatViewModel.computeOrderHash(of: rows), "which would have changed it")
        await assertNextSendWorks()
    }

    /// Known bug 18: Send inside the 200 ms after a Stop with a prompt queued joins the queue: one turn answers
    /// both prompts in order, and the chat shows as running until it ends.
    func testRF1_SendDuringTheQueueWaitJoinsTheQueue() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued")
        let requests = h.provider.requests.count
        h.provider.script(.reply(S.text("Both answered.") + [S.usage(30, 4), S.endTurn]))
        vm.cancel()
        vm.inputText = "sent during the wait"
        vm.send()
        XCTAssertEqual(vm.inputText, "", "the composer was taken")
        XCTAssertEqual(vm.promptQueue.map(\.text), ["queued", "sent during the wait"], "it waits behind the queued prompt")
        await settle()
        XCTAssertEqual(h.provider.requests.count, requests + 1, "one turn answers both")
        let texts = vm.messages.suffix(3).map { $0.role == .user ? $0.content : ($0.blocks.last?.content ?? "") }
        XCTAssertEqual(texts, ["queued", "sent during the wait", "Both answered."])
        XCTAssertFalse(vm.messages.contains { $0.isQueued })
        // Fix round 1: stored as two user messages in order, as their bubbles show, then the one reply.
        let rows = await h.rows()
        let stored = rows.suffix(3).map { row -> String in
            guard case .text(let text)? = row.parts.last else { return "\(row.role)" }
            return "\(row.role) \(text)"
        }
        XCTAssertEqual(stored, ["user queued", "user sent during the wait", "assistant Both answered."])
        assertNoSpinner()
        await assertNextSendWorks()
    }

    /// Fix round 1 (review I1): an edit sent during the wait replaces the message and everything after it, the
    /// queued prompts too: the newest goes back to the composer, the others go with their bubbles, and nothing
    /// hidden is stored or answered.
    func testRF1_AnEditSentDuringTheQueueWaitDropsTheQueue() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued one")
        enqueue("queued two")
        let requests = h.provider.requests.count
        h.provider.script(.reply(S.text("Edited answered.") + [S.usage(30, 4), S.endTurn]))
        vm.cancel()
        // Starting an edit is refused during the wait (fix round 2); an edit already open when the wait began is
        // what reaches this path, so the test opens it as the composer would.
        vm.editingMessageIndex = 0
        vm.inputText = "first, edited"
        vm.send()
        await settle()
        XCTAssertEqual(h.provider.requests.count, requests + 1, "one turn, for the edit only")
        XCTAssertTrue(vm.promptQueue.isEmpty)
        XCTAssertFalse(vm.messages.contains { $0.content.hasPrefix("queued") }, "no queued bubble is left")
        XCTAssertEqual(vm.inputText, "queued two", "the newest queued prompt is back in the composer")
        XCTAssertEqual(vm.messages.map { $0.role == .user ? $0.content : ($0.blocks.last?.content ?? "") },
                       ["first, edited", "Edited answered."])
        let rows = await h.rows()
        XCTAssertFalse(rows.contains { row in row.parts.contains { if case .text(let t) = $0 { return t.hasPrefix("queued") } else { return false } } },
                       "nothing queued was stored")
        assertNoSpinner()
        vm.inputText = ""
    }

    /// Fix round 2 (review N4): deleting, starting an edit and compacting are refused during the wait, so a queued
    /// prompt is never answered without its bubble; the queue's turn then runs as planned.
    func testRF1_DeleteEditAndCompactAreRefusedDuringTheQueueWait() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued")
        h.provider.script(.reply(S.text("Queued answered.") + [S.usage(30, 4), S.endTurn]))
        vm.cancel()
        let count = vm.messages.count
        let first = vm.messages.first { $0.role == .user }!
        vm.deleteFromMessage(first.id)
        vm.editMessage(first.id)
        vm.compactAll()
        XCTAssertEqual(vm.messages.filter { $0.role != .systemInfo }.count, count, "nothing was deleted")
        XCTAssertNil(vm.editingMessageIndex, "no edit was opened")
        XCTAssertFalse(vm.isCompacting)
        await settle()
        XCTAssertEqual(vm.messages.last?.blocks.last?.content, "Queued answered.")
        XCTAssertTrue(vm.messages.contains { $0.role == .user && $0.content == "queued" && !$0.isQueued })
        assertNoSpinner()
    }

    /// Fix round 2 (review N5): an edit sent during the wait that stops at the near-capacity question and is
    /// cancelled puts the queued prompt it set aside back in the queue, with its source note, and the queue runs.
    func testRF1_CancellingTheCompactQuestionAfterAnEditDuringTheWaitKeepsTheQueuedPrompt() async {
        h.provider.script(.reply(S.text("Queued answered.") + [S.usage(30, 4), S.endTurn]))
        vm.heldQueuedPrompt = QueuedPrompt(text: "queued", attachments: [], sourceNote: "From a made-up shortcut.")
        vm.pendingSendText = "first, edited"
        vm.showCompactBeforeSendPrompt = true
        vm.cancelCompactBeforeSend()
        XCTAssertEqual(vm.inputText, "first, edited", "the edit is back in the composer, as any cancelled send")
        XCTAssertEqual(vm.promptQueue.map(\.text), ["queued"], "the set-aside prompt is queued again")
        XCTAssertEqual(vm.promptQueue.first?.sourceNote, "From a made-up shortcut.")
        XCTAssertTrue(vm.messages.contains { $0.isQueued && $0.content == "queued" }, "with its bubble")
        XCTAssertNil(vm.heldQueuedPrompt)
        await settle()
        XCTAssertEqual(vm.messages.last?.blocks.last?.content, "Queued answered.")
        assertNoSpinner()
        vm.inputText = ""
    }

    /// Fix round 1 (review I2): Resume and Retry during the wait are refused, so the chat never runs two turns.
    func testRF1_ResumeOrRetryDuringTheQueueWaitStartsNoSecondTurn() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued")
        let requests = h.provider.requests.count
        h.provider.script(.reply(S.text("Queued answered.") + [S.usage(30, 4), S.endTurn]))
        vm.cancel()
        vm.canResume = true
        vm.resume()
        vm.retry()
        XCTAssertFalse(vm.isProcessing, "refused while the queue waits")
        await settle()
        XCTAssertEqual(h.provider.requests.count, requests + 1, "only the queue's turn ran")
        XCTAssertEqual(vm.messages.last?.blocks.last?.content, "Queued answered.")
        assertNoSpinner()
        await assertNextSendWorks()
    }

    // MARK: Hole 1 — the mention menu closes

    func testH1_DismissingTheMentionMenuResetsItsState() {
        vm.showMentionMenu = true
        vm.mentionSelectedIndex = 3
        vm.mentionFilter = "rea"
        vm.mentionAnchor = 7
        vm.inputText = "see @rea"
        vm.dismissMentionMenu()
        XCTAssertFalse(vm.showMentionMenu)
        XCTAssertEqual(vm.mentionSelectedIndex, -1)
        XCTAssertEqual(vm.mentionFilter, "")
        XCTAssertEqual(vm.mentionAnchor, -1)
        XCTAssertEqual(vm.inputText, "see @rea", "the composer text is not touched")

        vm.mentionSelectedIndex = 2
        vm.mentionFilter = "x"
        vm.mentionAnchor = 1
        vm.dismissMentionMenu()
        XCTAssertFalse(vm.showMentionMenu)
        XCTAssertEqual(vm.mentionSelectedIndex, -1, "a closed menu is reset all the same")
        XCTAssertEqual(vm.mentionFilter, "")
        XCTAssertEqual(vm.mentionAnchor, -1)
    }

    // MARK: Hole 3 — the read-replies switch

    func testH3_TheReadRepliesSwitchPublishesAndTurningItOffStopsSpeech() {
        var publishes = 0
        vm.objectWillChange.sink { publishes += 1 }.store(in: &bag)
        XCTAssertFalse(VoiceOutputState.shared.isEnabled, "the harness starts with read-replies off")

        VoiceOutputState.shared.isEnabled = true
        XCTAssertEqual(publishes, 1, "a change publishes once, synchronously")
        VoiceOutputState.shared.isEnabled = true
        XCTAssertEqual(publishes, 1, "the same value again does not publish")

        vm.isReadingAloud = true
        vm.speechPaused = true
        let afterFlags = publishes
        VoiceOutputState.shared.isEnabled = false
        XCTAssertFalse(vm.isReadingAloud, "turning it off stops this chat's speech")
        XCTAssertFalse(vm.speechPaused)
        XCTAssertGreaterThan(publishes, afterFlags)
    }

    // MARK: Hole 4 — skill files changed during the turn

    func testH4_TheEndOfATurnRunsAnOwedSkillRescan() async {
        let notifier = SkillFilesystemNotifier.shared
        h.provider.script(.stall(S.text("Busy")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        notifier.markDirty()
        XCTAssertTrue(notifier.rescanOwed, "owed while the turn runs")
        vm.cancel()
        XCTAssertFalse(notifier.rescanOwed, "taken as the turn stops, before Stop returns")
        await settle()
    }

    // MARK: Holes 5 and 6 — the sync hold after a turn

    func testH5_BeginningTheHoldSetsADeadlineATimerAndTheSendHold() {
        vm.releasePostStopSyncHold(reason: "test start")
        let before = Date()
        vm.beginPostStopSyncHold()
        let until = try? XCTUnwrap(vm.postStopSyncHoldUntil)
        XCTAssertEqual(until?.timeIntervalSince(before) ?? 0, 60, accuracy: 2)
        XCTAssertTrue(vm.isSyncHeld)
        let timer = vm.postStopSyncHoldTimer
        XCTAssertEqual(timer?.isValid, true)
        XCTAssertEqual(timer?.timeInterval, 0, "the timer does not repeat")
        XCTAssertEqual(timer?.fireDate.timeIntervalSince(before) ?? 0, 60, accuracy: 2)
        XCTAssertEqual(SyncCore.shared.sendHoldUntil?.timeIntervalSince(before) ?? 0, 60, accuracy: 2,
                       "outgoing sync is held for the same time")

        vm.beginPostStopSyncHold()
        XCTAssertEqual(timer?.isValid, false, "a second hold replaces the first timer")
        XCTAssertEqual(vm.postStopSyncHoldTimer?.isValid, true)
        XCTAssertFalse(vm.postStopSyncHoldTimer === timer)
    }

    func testH5_TheTimerReleasesTheHold() async {
        vm.beginPostStopSyncHold()
        vm.pendingSyncReloadOnIdle = false
        let timer = vm.postStopSyncHoldTimer
        XCTAssertNotNil(timer)
        timer?.fire()
        let released = await h.waitUntil(timeout: 5) { [vm] in vm.postStopSyncHoldUntil == nil }
        XCTAssertTrue(released, "the timer's action releases the hold on the main actor")
        XCTAssertNil(vm.postStopSyncHoldTimer)
        XCTAssertNil(SyncCore.shared.sendHoldUntil)
    }

    func testH6_ReleasingEndsTheHoldAndRunsAHeldReload() async {
        vm.beginPostStopSyncHold()
        let timer = vm.postStopSyncHoldTimer
        vm.pendingSyncReloadOnIdle = true
        XCTAssertFalse(vm.isProcessing)
        vm.releasePostStopSyncHold(reason: "test")
        XCTAssertNil(vm.postStopSyncHoldUntil)
        XCTAssertNil(vm.postStopSyncHoldTimer)
        XCTAssertEqual(timer?.isValid, false)
        XCTAssertFalse(vm.isSyncHeld)
        XCTAssertNil(SyncCore.shared.sendHoldUntil, "outgoing sync is released")
        XCTAssertFalse(vm.pendingSyncReloadOnIdle, "the held reload is taken at once")
    }

    func testH6_ReleasingWithoutAHoldDoesNothing() {
        vm.releasePostStopSyncHold(reason: "clear")
        SyncCore.shared.holdSends(for: 30)
        vm.pendingSyncReloadOnIdle = true
        vm.releasePostStopSyncHold(reason: "test")
        XCTAssertNotNil(SyncCore.shared.sendHoldUntil, "someone else's send hold is left alone")
        XCTAssertTrue(vm.pendingSyncReloadOnIdle, "no reload without a hold to release")
        SyncCore.shared.releaseSendHold()
        vm.pendingSyncReloadOnIdle = false
    }

    func testH6_AHeldReloadWaitsWhileATurnRuns() async {
        h.provider.script(.stall(S.text("Busy")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        vm.beginPostStopSyncHold()
        vm.pendingSyncReloadOnIdle = true
        vm.releasePostStopSyncHold(reason: "test")
        XCTAssertNil(vm.postStopSyncHoldUntil)
        XCTAssertTrue(vm.pendingSyncReloadOnIdle, "the reload stays held while the turn runs")
        vm.pendingSyncReloadOnIdle = false
        vm.cancel()
        await settle()
    }

    // MARK: Holes 7 and 8 — queueing and withdrawing a prompt

    func testH7_EnqueueShowsADashedBubbleAndClearsTheComposer() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cvm-\(UUID().uuidString).txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        h.provider.script(.stall(S.text("Busy")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        var scrolls = 0
        vm.scrollToBottomSignal.sink { scrolls += 1 }.store(in: &bag)
        let countBefore = vm.messages.count

        let attachment = InputAttachment(fileName: "a.txt", cacheURL: file, kind: .document)
        enqueue("  queued text \n", attachments: [attachment])
        XCTAssertEqual(vm.promptQueue.count, 1)
        let prompt = try XCTUnwrap(vm.promptQueue.first)
        XCTAssertEqual(prompt.text, "queued text", "the text is trimmed")
        XCTAssertEqual(prompt.attachments.map(\.id), [attachment.id])
        XCTAssertNil(prompt.sourceNote)
        XCTAssertEqual(vm.messages.count, countBefore + 1)
        let bubble = try XCTUnwrap(vm.messages.last)
        XCTAssertEqual(bubble.role, .user)
        XCTAssertEqual(bubble.content, "queued text")
        XCTAssertTrue(bubble.isQueued)
        XCTAssertEqual(bubble.queuedPromptId, prompt.id)
        XCTAssertEqual(bubble.inputAttachments.map(\.id), [attachment.id])
        XCTAssertEqual(vm.inputText, "")
        XCTAssertTrue(vm.attachments.isEmpty)
        XCTAssertEqual(scrolls, 1, "the list is asked to scroll down once")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the file stays until the prompt runs")

        enqueue("   ", attachments: [])
        XCTAssertEqual(vm.promptQueue.count, 1, "nothing to queue")
        enqueue("", attachments: [attachment])
        XCTAssertEqual(vm.promptQueue.count, 2, "files alone are enough")
        XCTAssertEqual(vm.promptQueue.last?.text, "")
        XCTAssertEqual(vm.messages.last?.isQueued, true)

        vm.promptQueue.removeAll()
        vm.messages.removeAll { $0.isQueued }
        vm.cancel()
        await settle()
        enqueue("idle")
        XCTAssertTrue(vm.promptQueue.isEmpty, "queueing needs a running turn")
        XCTAssertEqual(vm.inputText, "idle", "the composer keeps its text")
        vm.inputText = ""
    }

    func testH8_WithdrawTakesTheBubbleAndItsPromptBack() async throws {
        h.provider.script(.stall(S.text("Busy")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("one")
        enqueue("two")
        let first = try XCTUnwrap(vm.messages.first { $0.content == "one" })
        let plain = try XCTUnwrap(vm.messages.first { $0.content == "second" })
        let countBefore = vm.messages.count

        vm.withdrawQueuedMessage(plain.id)
        vm.withdrawQueuedMessage(UUID())
        XCTAssertEqual(vm.messages.count, countBefore, "only a queued bubble can be withdrawn")
        XCTAssertEqual(vm.promptQueue.map(\.text), ["one", "two"])

        vm.withdrawQueuedMessage(first.id)
        XCTAssertEqual(vm.promptQueue.map(\.text), ["two"])
        XCTAssertFalse(vm.messages.contains { $0.id == first.id })
        XCTAssertEqual(vm.messages.count, countBefore - 1)
        XCTAssertEqual(vm.inputText, "", "the withdrawn text is not put back in the composer")

        vm.promptQueue.removeAll()
        vm.messages.removeAll { $0.isQueued }
        vm.cancel()
        await settle()
    }

    // MARK: Hole 9 — a cancelled task leaves the queue alone

    func testH9_ADrainInACancelledTaskLeavesTheQueue() async {
        let prompt = QueuedPrompt(text: "waiting", attachments: [])
        let bubble = ChatMessage(role: .user, content: "waiting", isQueued: true)
        bubble.queuedPromptId = prompt.id
        vm.messages.append(bubble)
        vm.promptQueue = [prompt]
        let requests = h.provider.requests.count
        let vm = h.vm!
        let task = Task { @MainActor () -> Bool in
            while !Task.isCancelled { await Task.yield() }
            await vm.drainQueuedPrompts()
            return Task.isCancelled
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        let wasCancelled = await task.value
        XCTAssertTrue(wasCancelled, "the drain ran in a cancelled task")
        XCTAssertEqual(vm.promptQueue.map(\.text), ["waiting"], "the queue is left for the next task")
        XCTAssertTrue(bubble.isQueued)
        XCTAssertEqual(h.provider.requests.count, requests, "no request was made")
        XCTAssertFalse(vm.isDrainingQueue)
        let rows = await h.rows()
        XCTAssertEqual(rows.count, 2, "nothing was stored")
        vm.promptQueue.removeAll()
        vm.messages.removeAll { $0.isQueued }
    }

    // MARK: Hole 10 — the end of a turn

    func testH10_AFailedTurnStillAnswersQueuedPromptsBeforeItGoesIdle() async {
        var processingAtQueuedRequest: Bool?
        var orderAtQueuedRequest = -1
        let orderBefore = vm.lastKnownDbOrderHash
        h.provider.onRequest = { [weak self] number in
            guard let self else { return }
            if number == 2 { self.enqueue("queued") }
            if number == 3 {
                processingAtQueuedRequest = self.vm.isProcessing
                orderAtQueuedRequest = self.vm.lastKnownDbOrderHash
            }
        }
        h.provider.script(.breakOff(S.text("Par"), Senko.LLMError.providerError(message: "boom")),
                          .reply(S.text("Queued answered.") + [S.usage(30, 4), S.endTurn]))
        await send("second")
        h.provider.onRequest = nil
        XCTAssertEqual(h.provider.requests.count, 3, "the queued prompt got its own request")
        XCTAssertEqual(processingAtQueuedRequest, true, "the turn stays running through the queue")
        XCTAssertEqual(orderAtQueuedRequest, orderBefore, "the stored order is re-read only after the queue")
        await check("failThenQueue", Self.failThenQueueGolden)
        let rows = await h.rows()
        XCTAssertEqual(vm.lastKnownDbCount, rows.count)
        XCTAssertEqual(vm.lastKnownDbSortOrder, rows.last?.sortOrder)
        XCTAssertEqual(vm.lastKnownDbOrderHash, AIChatViewModel.computeOrderHash(of: rows))
        XCTAssertNotEqual(vm.lastKnownDbOrderHash, orderBefore)
        assertNoSpinner()
    }

    // MARK: Hole 11 — what Send changes at once

    func testH11_SendShowsTheTurnAsRunningAtOnce() async {
        var scrolls = 0
        vm.scrollToBottomSignal.sink { scrolls += 1 }.store(in: &bag)
        vm.errorMessage = "old banner"
        h.provider.script(.reply(S.text("Second answer.") + [S.endTurn]))
        vm.inputText = "second"
        vm.send()
        XCTAssertTrue(vm.isProcessing, "running before the task has started")
        XCTAssertNil(vm.errorMessage, "the banner is cleared")
        XCTAssertGreaterThanOrEqual(scrolls, 1, "the list is asked to scroll down")
        XCTAssertEqual(vm.messages.last?.role, .user)
        XCTAssertEqual(vm.messages.last?.content, "second")
        XCTAssertEqual(vm.inputText, "")
        XCTAssertNotNil(vm.currentTask)
        await settle()
        XCTAssertEqual(vm.messages.last?.blocks.last?.content, "Second answer.")
    }

    // MARK: Hole 13 — the queue after a Stop

    func testH13_AfterStopTheQueueRunsInAFreshTaskAfter200ms() async {
        h.provider.script(.stall(S.text("Long ", "answer")))
        await startTurn("second") { $0.messages.last?.blocks.first?.content.isEmpty == false }
        enqueue("queued")
        var openedAt: Date?
        var stateAtRequest = ""
        h.provider.onRequest = { [weak self] number in
            guard let self, number == 3 else { return }
            openedAt = Date()
            stateAtRequest = "processing=\(self.vm.isProcessing) canResume=\(self.vm.canResume) cancelled=\(self.vm.userDidCancel) draining=\(self.vm.isDrainingQueue)"
        }
        h.provider.script(.reply(S.text("Queued answered.") + [S.usage(30, 4), S.endTurn]))
        let stoppedAt = Date()
        vm.cancel()
        XCTAssertFalse(vm.isProcessing, "idle between the Stop and the queue's start")
        XCTAssertNotNil(vm.currentTask, "the queue has a task of its own")
        XCTAssertEqual(vm.promptQueue.map(\.text), ["queued"], "the prompt is still queued when Stop returns")
        await settle()
        h.provider.onRequest = nil
        let opened = try? XCTUnwrap(openedAt, "the queued prompt was sent")
        XCTAssertGreaterThanOrEqual(opened?.timeIntervalSince(stoppedAt) ?? 0, 0.19, "the stopped turn gets 200 ms first")
        XCTAssertEqual(stateAtRequest, "processing=true canResume=false cancelled=false draining=true")
        await check("queueAfterStop", Self.queueAfterStopGolden)
        let rows = await h.rows()
        XCTAssertEqual(vm.lastKnownDbCount, rows.count, "the stored order is re-read after the queue")
        XCTAssertEqual(vm.lastKnownDbSortOrder, rows.last?.sortOrder)
        XCTAssertEqual(vm.lastKnownDbOrderHash, AIChatViewModel.computeOrderHash(of: rows))
        assertNoSpinner()
    }

    // MARK: Hole 14 — a failure with no reply to show it on

    func testH14_AFailureWithoutAReplyGetsACarrierAndIsStored() async {
        let countBefore = vm.messages.count
        vm.reportTurnFailure("It broke.")
        XCTAssertEqual(vm.errorMessage, "It broke.", "the banner shows it")
        XCTAssertEqual(vm.messages.count, countBefore + 1)
        let carrier = vm.messages.last
        XCTAssertEqual(carrier?.role, .assistant)
        XCTAssertEqual(carrier?.content, "")
        XCTAssertEqual(carrier?.blocks.count, 0)
        XCTAssertEqual(carrier?.error, "It broke.")
        let h = self.h!
        var stored: [RawMessage] = []
        for _ in 0..<100 {
            stored = await h.rows()
            if stored.contains(where: { $0.errorInfo == "It broke." }) { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(stored.filter { $0.errorInfo == "It broke." }.count, 1, "the error is stored on one row")
        await check("carrier", Self.carrierGolden)
    }

    // MARK: Hole 15 — streamed text into a block

    func testH15_StreamedTextFillsItsBlock() {
        let empty = AssistantBlock(kind: .text, content: "")
        let tool = AssistantBlock(kind: .shellTool(command: "ls"), content: "out")
        let reply = ChatMessage(role: .assistant, content: "", blocks: [tool, empty])
        vm.messages.append(reply)
        let msgIdx = vm.messages.count - 1
        var filled: [(UUID, UUID)] = []
        vm.blockContentFilledSignal.sink { filled.append(($0.messageId, $0.blockId)) }.store(in: &bag)

        func stream(_ text: String, parsed: MarkdownContent? = nil, final: Bool = false) {
            vm.setStreamingTextBlockContent(msgIdx: msgIdx, blockIdx: 1, text: text, parsedMarkdown: parsed,
                                            cacheAttributedString: final, requestScroll: false)
        }

        stream("")
        XCTAssertEqual(empty.content, "")
        XCTAssertNotNil(empty.cachedMarkdown, "markdown is parsed when none was handed in")
        XCTAssertTrue(filled.isEmpty, "empty text does not count as filled")

        stream("Hel")
        XCTAssertEqual(empty.content, "Hel")
        XCTAssertEqual(filled.count, 1, "going from empty to text is announced once")
        XCTAssertEqual(filled.first?.0, reply.id)
        XCTAssertEqual(filled.first?.1, empty.id)
        XCTAssertNil(empty.cachedAttributedString, "nothing is rendered before the final text")
        let firstParse = empty.cachedMarkdown

        stream("Hello")
        XCTAssertEqual(empty.content, "Hello")
        XCTAssertEqual(filled.count, 1, "later text is not announced")
        XCTAssertTrue(empty.cachedMarkdown == firstParse, "an earlier parse is kept when none is handed in")

        let parsed = MarkdownContent(prepareMarkdownForRender("Hello **there**"))
        stream("Hello **there**", parsed: parsed)
        XCTAssertTrue(empty.cachedMarkdown == parsed, "a parse handed in replaces the kept one")
        XCTAssertNil(empty.cachedAttributedString)

        stream("Hello **there**", parsed: parsed, final: true)
        XCTAssertNotNil(empty.cachedAttributedString, "the final text is rendered")
        XCTAssertEqual(tool.content, "out")
    }

    // MARK: Holes 16 and 17 — suspending and resuming list updates

    func testH16_H17_ResumeAppliesHeldTextThenTellsTheListThenPublishes() {
        let block = AssistantBlock(kind: .text, content: "")
        let reply = ChatMessage(role: .assistant, content: "", blocks: [block])
        vm.messages.append(reply)
        let msgIdx = vm.messages.count - 1
        var events: [String] = []
        vm.retrySnapshotReloadSignal.sink { events.append("snapshot") }.store(in: &bag)
        vm.blockContentFilledSignal.sink { _ in events.append("filled") }.store(in: &bag)
        vm.objectWillChange.sink { events.append("publish") }.store(in: &bag)
        vm.onStreamingUIUpdatesResumed = { [vm] in
            events.append("hook(text=\(block.content),suspended=\(vm.streamingUIUpdatesSuspended))")
        }
        defer { vm.onStreamingUIUpdatesResumed = nil }

        vm.setStreamingUIUpdatesSuspended(true)
        XCTAssertTrue(vm.streamingUIUpdatesSuspended)
        XCTAssertEqual(events, [], "suspending publishes nothing")
        vm.setStreamingUIUpdatesSuspended(true)
        XCTAssertEqual(events, [], "suspending twice is one suspension")

        vm.setStreamingTextBlockContent(msgIdx: msgIdx, blockIdx: 0, text: "held", parsedMarkdown: nil,
                                        cacheAttributedString: false, requestScroll: true)
        XCTAssertEqual(block.content, "", "text waits while suspended")
        vm.needsSnapshotReloadOnResume = true

        vm.setStreamingUIUpdatesSuspended(false)
        XCTAssertFalse(vm.streamingUIUpdatesSuspended)
        XCTAssertFalse(vm.needsSnapshotReloadOnResume)
        XCTAssertEqual(block.content, "held")
        XCTAssertEqual(events, ["filled", "hook(text=held,suspended=false)", "snapshot", "publish"])

        events = []
        vm.setStreamingUIUpdatesSuspended(false)
        XCTAssertEqual(events, [], "resuming when not suspended does nothing")

        vm.setStreamingUIUpdatesSuspended(true)
        vm.setStreamingUIUpdatesSuspended(false)
        XCTAssertEqual(events, ["hook(text=held,suspended=false)", "publish"], "no redraw without one held back")
    }

    func testH17_ASessionSwitchResumesTheSameWay() {
        var events: [String] = []
        vm.retrySnapshotReloadSignal.sink { events.append("snapshot") }.store(in: &bag)
        vm.onStreamingUIUpdatesResumed = { events.append("hook") }
        defer { vm.onStreamingUIUpdatesResumed = nil }
        vm.setSuspendedForTransition(true)
        XCTAssertTrue(vm.streamingUIUpdatesSuspended)
        vm.needsSnapshotReloadOnResume = true
        vm.setSuspendedForTransition(false)
        XCTAssertFalse(vm.streamingUIUpdatesSuspended)
        XCTAssertEqual(events, ["hook", "snapshot"])
        XCTAssertFalse(vm.needsSnapshotReloadOnResume)
    }

    // MARK: Hole 18 — the name of an image saved out of a request

    func testH18_SpillFileNameIsTheDigestAndAnExtensionByType() {
        let data = Data("abc".utf8)
        let digest = "a9993e364706816aba3e25717850c26c9cd0d89d"
        let table: [(String, String)] = [
            ("image/jpeg", "jpg"), ("image/jpg", "jpg"), ("image/png", "png"), ("image/gif", "gif"),
            ("image/webp", "webp"), ("image/heic", "heic"), ("image/heif", "heic"),
            ("IMAGE/PNG", "png"), ("Image/Heif", "heic"),
            ("image/tiff", "bin"), ("image/bmp", "bin"), ("", "bin"), ("png", "bin"),
            (" image/png", "bin"), ("image/png; q=1", "bin"), ("application/pdf", "bin"),
        ]
        for (mime, ext) in table {
            XCTAssertEqual(RequestImageBudget.spillFileName(data, mimeType: mime), "\(digest).\(ext)", mime)
        }
        XCTAssertEqual(RequestImageBudget.spillFileName(Data(), mimeType: "image/png"),
                       "da39a3ee5e6b4b0d3255bfef95601890afd80709.png")
    }

    // MARK: Holes 19 and 20 — reading a reply aloud

    /// A chat that plays its replies elsewhere: the controller changes its
    /// flags but never reaches an audio engine.
    private final class SilentHost: ReplySpeechHost {
        var sessionId: String? = "cvm-silent"
        var usesExternalSpeechPlayback = true
        var speakEnabled = false
        var isReadingAloud = false
        var speechPaused = false
        var speechSpeed: Float = 1
        func toggleSpeechPause() {}
        func stopSpeech() {}
        func nextSpeechSpeed() {}
        func disableSpeech(resetSpeed: Bool) {}
    }

    func testH19_ReadFromStartNeedsReplyText() {
        let savedEnabled = VoiceOutputPreferences.isEnabled
        defer { VoiceOutputPreferences.isEnabled = savedEnabled }
        let host = SilentHost()
        let speech = ReplySpeechController(host: host)

        let nothing: [[AssistantBlock]] = [
            [],
            [AssistantBlock(kind: .shellTool(command: "ls"), content: "tool output")],
            [AssistantBlock(kind: .thinking, content: "thoughts"), AssistantBlock(kind: .info, content: "note")],
            [AssistantBlock(kind: .text, content: "  \n "), AssistantBlock(kind: .text, content: "")],
        ]
        for blocks in nothing {
            host.isReadingAloud = false
            speech.readFromStart(ChatMessage(role: .assistant, content: "ignored", blocks: blocks))
            XCTAssertFalse(host.speakEnabled, "nothing to read: read-replies is not switched on")
            XCTAssertFalse(host.isReadingAloud)
        }

        VoiceOutputState.shared.isMuted = true
        let reply = ChatMessage(role: .assistant, content: "", blocks: [
            AssistantBlock(kind: .shellTool(command: "ls"), content: "tool output"),
            AssistantBlock(kind: .text, content: "Read me."),
        ])
        speech.readFromStart(reply)
        XCTAssertTrue(host.speakEnabled, "asking to read switches read-replies on")
        XCTAssertTrue(VoiceOutputPreferences.isEnabled)
        XCTAssertTrue(host.isReadingAloud)
        XCTAssertFalse(VoiceOutputState.shared.isMuted, "and lifts a temporary mute")
    }

    func testH20_AnExplicitReadLiftsTheMuteOnly() {
        let host = SilentHost()
        let speech = ReplySpeechController(host: host)
        let enabled = VoiceOutputState.shared.isEnabled
        VoiceOutputState.shared.isMuted = true
        speech.speakNow("")
        XCTAssertFalse(VoiceOutputState.shared.isMuted, "the mute is lifted even with nothing to say")
        XCTAssertEqual(VoiceOutputState.shared.isEnabled, enabled, "the read-replies switch is left alone")
        XCTAssertFalse(host.speakEnabled)
        XCTAssertFalse(host.isReadingAloud)

        speech.speakNow("")
        XCTAssertFalse(VoiceOutputState.shared.isMuted, "not muted stays not muted")
    }

    // MARK: Hole 21 — a compact marker arriving from another device

    func testH21_ARemoteMarkerReplacesTheLocalOneOnlyWhenNewer() async {
        let fx = ChatStoreFixture()
        let store = fx.store
        let session = await store.createSession(modelId: "m")
        typealias F = ChatStoreFixtures
        await store.mergeRemoteCompactMarker(F.marker(session.id, id: "k", summary: "local", firstKeptSortOrder: 4,
                                                      compactedCount: 3, createdAt: 10, lastCompactedMessageId: "a"))
        await store.mergeRemoteCompactMarker(F.marker(session.id, id: "k", summary: "equal", createdAt: 10))
        var got = await store.getCompactMarker(id: "k")
        XCTAssertEqual(got?.summary, "local", "an equally old remote copy is skipped")
        await store.mergeRemoteCompactMarker(F.marker(session.id, id: "k", summary: "older", createdAt: 9))
        got = await store.getCompactMarker(id: "k")
        XCTAssertEqual(got?.summary, "local", "an older remote copy is skipped")
        XCTAssertEqual(got?.compactedCount, 3)

        await store.mergeRemoteCompactMarker(F.marker(session.id, id: "k", summary: "newer", firstKeptSortOrder: 9,
                                                      compactedCount: 7, createdAt: 11, uiBoundarySortOrder: 8,
                                                      lastCompactedMessageId: "b", version: 2))
        got = await store.getCompactMarker(id: "k")
        XCTAssertEqual(got?.summary, "newer", "a newer remote copy replaces every field")
        XCTAssertEqual(got?.firstKeptSortOrder, 9)
        XCTAssertEqual(got?.compactedCount, 7)
        XCTAssertEqual(got?.createdAt.timeIntervalSince1970, 11)
        XCTAssertEqual(got?.uiBoundarySortOrder, 8)
        XCTAssertEqual(got?.lastCompactedMessageId, "b")
        XCTAssertEqual(got?.version, 2)
        let all = await store.compactMarkers(sessionId: session.id)
        XCTAssertEqual(all.count, 1, "replaced, not duplicated")
        await fx.tearDown()
    }

    // MARK: Hole 22 — no tool block spins after a run

    /// Leaves its blocks in a state a finished tool never has, and answers.
    private final class SloppyExecutor: ToolCallExecuting {
        let vm: AIChatViewModel
        init(vm: AIChatViewModel) { self.vm = vm }
        func execute(_ calls: [TurnStreamResult.ToolEntry], msgIdx: Int,
                     tools: [AgentToolDefinition]) async -> ToolBatchResult {
            var batch = ToolBatchResult()
            for (n, call) in calls.enumerated() {
                let block = vm.messages[msgIdx].blocks[call.blockIdx]
                block.toolStatus = n == 0 ? .running : (n == 1 ? .streaming(bytes: 5) : .success)
                batch.parts.append(.toolResult(id: call.id, name: call.name, content: "ok \(call.id)", isError: false))
            }
            return batch
        }
    }

    func testH22_BlocksLeftSpinningAreCancelledWhenTheRunEnds() async {
        vm.toolCallExecutorOverride = SloppyExecutor(vm: vm)
        h.provider.script(
            .reply(S.text("Three calls.") + S.tool("n1", "one", [:]) + S.tool("n2", "two", [:]) + S.tool("n3", "three", [:]) + [S.toolUse]),
            .reply(S.text("Done.") + [S.endTurn])
        )
        await send("second")
        vm.toolCallExecutorOverride = nil
        let blocks = vm.messages.last?.blocks ?? []
        XCTAssertEqual(blocks.first { $0.toolUseId == "n1" }?.toolStatus, .cancelled, "a block left running is closed")
        XCTAssertEqual(blocks.first { $0.toolUseId == "n2" }?.toolStatus, .cancelled, "a block left streaming is closed")
        XCTAssertEqual(blocks.first { $0.toolUseId == "n3" }?.toolStatus, .success, "a finished block keeps its status")
        XCTAssertEqual(blocks.last?.content, "Done.")
        XCTAssertNil(vm.messages.last?.error)
        assertNoSpinner()
        let rows = await h.rows()
        guard case .toolResult(let first)? = rows.first(where: { $0.role == .user && $0.parts.contains { if case .toolResult = $0 { return true } else { return false } } })?.parts.first else {
            return XCTFail("the tool results are stored")
        }
        XCTAssertEqual(first.output, "ok n1", "the stored result is not rewritten by the safety net")
    }

    // MARK: Review of the fill — rules the first tests left open

    /// Hole 3: the value at subscription time is dropped, but it is not the
    /// baseline for "unchanged": the first assignment afterwards arrives even
    /// when it sets the value the switch already had.
    func testH3_TheFirstAssignmentAfterSubscribingArrivesEvenWhenUnchanged() {
        let fresh = AIChatViewModel()
        let current = VoiceOutputState.shared.isEnabled
        XCTAssertFalse(current, "the harness starts with read-replies off")
        fresh.isReadingAloud = true
        VoiceOutputState.shared.isEnabled = current
        XCTAssertFalse(fresh.isReadingAloud, "off assigned over off, first time: delivered, so this chat's speech stops")
        fresh.isReadingAloud = true
        VoiceOutputState.shared.isEnabled = current
        XCTAssertTrue(fresh.isReadingAloud, "the same value a second time is not delivered")
        fresh.isReadingAloud = false
    }

    /// Hole 6: the reload a release starts is named `syncHoldReleased(<reason>)`,
    /// and the timer of hole 5 releases with the reason `timer-60s`.
    func testH5_H6_TheHeldReloadIsNamedAfterTheRelease() async {
        var reasons: [String] = []
        AIChatViewModel.reloadRequested = { reasons.append($0) }
        defer { AIChatViewModel.reloadRequested = nil }
        vm.beginPostStopSyncHold()
        vm.pendingSyncReloadOnIdle = true
        vm.releasePostStopSyncHold(reason: "test")
        var seen = await h.waitUntil(timeout: 5) { !reasons.isEmpty }
        XCTAssertTrue(seen, "the held reload ran")
        XCTAssertEqual(reasons, ["syncHoldReleased(test)"])

        reasons = []
        vm.beginPostStopSyncHold()
        vm.pendingSyncReloadOnIdle = true
        vm.postStopSyncHoldTimer?.fire()
        seen = await h.waitUntil(timeout: 5) { !reasons.isEmpty }
        XCTAssertTrue(seen, "the timer's release ran the held reload")
        XCTAssertEqual(reasons, ["syncHoldReleased(timer-60s)"])
    }

    /// Hole 13: once the queue's task has started it holds the chat, so a
    /// chat let go of during the 200 ms still gets its queue run.
    func testH13_TheQueueResumeKeepsTheChatAliveThroughItsWait() async {
        // The wait lasts until this test ends it, so both looks at the chat fall inside it however slowly they come.
        let savedSleep = AIChatViewModel.queueResumeSleep
        defer {
            AIChatViewModel.queueResumeSleep = savedSleep
            queueResumeHeld = false
        }
        queueResumeHeld = true
        queueResumeWaiting = false
        AIChatViewModel.queueResumeSleep = { [weak self] _ in
            await MainActor.run {
                guard let self else { return }
                self.queueResumeWaiting = true
            }
            while true {
                let stillHeld = await MainActor.run { self?.queueResumeHeld ?? false }
                if !stillHeld { return }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        var chat: AIChatViewModel? = AIChatViewModel()
        chat?.kernelStatus = .booted
        chat?.promptQueue = [QueuedPrompt(text: "waiting", attachments: [])]
        chat?.cancel()
        let task = chat?.currentTask
        XCTAssertNotNil(task, "Stop started the queue's task")
        chat?.promptQueue.removeAll()
        // The task has not run yet (this test holds the main actor until here): wait until it is in its wait.
        let waiting = await h.waitUntil(timeout: 10) { queueResumeWaiting }
        XCTAssertTrue(waiting, "the queue's task reached its wait")
        weak var held = chat
        chat = nil
        XCTAssertNotNil(held, "a task that has started keeps the chat alive while it waits")
        try? await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertNotNil(held, "and still does later in the 200 ms")
        queueResumeHeld = false
        await task?.value
        try? await Task.sleep(nanoseconds: 100_000_000)
        SyncCore.shared.releaseSendHold()
    }

    // MARK: Goldens (recorded on the code before the cut)

    static let stopStreamingGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Partial answer"
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Partial answer"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Partial answer"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\/system-reminder>"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=true cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let stopStreamingNextGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Partial answer"
        [4] user content="next"
        [5] assistant usage=40/5/0/0/40
            text "After the stop."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Partial answer"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        [4] user [text("next")] db=row4
        [5] assistant [text("After the stop.")] db=row5
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Partial answer"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\/system-reminder>"}]
        row4 user [{"type":"text","value":"next"}]
        row5 assistant [{"type":"text","value":"After the stop."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,text+reminder} user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let stopToolGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=20/4/0/0/20
            text "Running it."
            shellTool(command: "true") "⏳ Waiting 30s before executing..." status=cancelled id=t1 summary="wait" args={"command":"true","delay":30,"tool_title":"wait"} <dur>
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Running it."), use(t1,shell_execute,{"command":"true","delay":30,"tool_title":"wait"})] db=row3
        [4] user [result(t1,error,"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.</system-reminder>")] db=row4
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Running it."},{"type":"toolUse","value":{"description":"wait","input":"{\"command\":\"true\",\"delay\":30,\"tool_title\":\"wait\"}","name":"shell_execute","toolUseId":"t1"}}]
        row4 user [{"type":"toolResult","value":{"output":"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.<\/system-reminder>","snapshot":{"duration":-1,"text":"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.<\/system-reminder>","type":"text"},"status":"cancelled","success":false,"toolUseId":"t1"}}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        STATE processing=false canResume=true cancelled=false committed=2/2 retry=0/0 queue=[] input="" error=nil
        """#
    static let stopToolNextGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant usage=20/4/0/0/20
            text "Running it."
            shellTool(command: "true") "⏳ Waiting 30s before executing..." status=cancelled id=t1 summary="wait" args={"command":"true","delay":30,"tool_title":"wait"} <dur>
        [4] user content="next"
        [5] assistant usage=40/5/0/0/40
            text "After the stop."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Running it."), use(t1,shell_execute,{"command":"true","delay":30,"tool_title":"wait"})] db=row3
        [4] user [result(t1,error,"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.</system-reminder>")] db=row4
        [5] user [text("next")] db=row5
        [6] assistant [text("After the stop.")] db=row6
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Running it."},{"type":"toolUse","value":{"description":"wait","input":"{\"command\":\"true\",\"delay\":30,\"tool_title\":\"wait\"}","name":"shell_execute","toolUseId":"t1"}}]
        row4 user [{"type":"toolResult","value":{"output":"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.<\/system-reminder>","snapshot":{"duration":-1,"text":"⏳ Waiting 30s before executing...\n<system-reminder>The user cancelled this operation. The returned result may be incomplete.<\/system-reminder>","type":"text"},"status":"cancelled","success":false,"toolUseId":"t1"}}]
        row5 user [{"type":"text","value":"next"}]
        row6 assistant [{"type":"text","value":"After the stop."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,use:t1} user{result:t1!+reminder} user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let stopRetryWaitGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text}
        STATE processing=false canResume=false cancelled=false committed=0/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let stopRetryWaitNextGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] user content="next"
        [4] assistant usage=40/5/0/0/40
            text "After the stop."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] user [text("next")] db=row3
        [4] assistant [text("After the stop.")] db=row4
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 user [{"type":"text","value":"next"}]
        row4 assistant [{"type":"text","value":"After the stop."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":40,"latestContextTokens":40,"outputTokens":5} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text}
        req3: user{text} assistant{text} user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let stopQueuedTurnGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Long answer"
        [4] user content="queued"
        [5] assistant
            text "Queued partial"
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Long answer"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        [4] user [text("queued")] db=row4
        [5] assistant [text("Queued partial"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row5
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Long answer"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\/system-reminder>"}]
        row4 user [{"type":"text","value":"queued"}]
        row5 assistant [{"type":"text","value":"Queued partial"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\/system-reminder>"}]
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,text+reminder} user{text}
        STATE processing=false canResume=true cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let failThenQueueGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant error="Provider error: boom" interrupts=1
            text "Par"
        [4] user content="queued"
        [5] assistant usage=30/4/0/0/30
            text "Queued answered."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] user [text("queued")] db=row3
        [4] assistant [text("Queued answered.")] db=row4
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} error="Provider error: boom" model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 user [{"type":"text","value":"queued"}]
        row4 assistant [{"type":"text","value":"Queued answered."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":30,"latestContextTokens":30,"outputTokens":4} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let queueAfterStopGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] user content="second"
        [3] assistant
            text "Long answer"
        [4] user content="queued"
        [5] assistant usage=30/4/0/0/30
            text "Queued answered."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        [2] user [text("second")] db=row2
        [3] assistant [text("Long answer"), text("<system-reminder>The user stopped this response. Content may be incomplete.</system-reminder>")] db=row3
        [4] user [text("queued")] db=row4
        [5] assistant [text("Queued answered.")] db=row5
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} model=entry0
        row2 user [{"type":"text","value":"second"}]
        row3 assistant [{"type":"text","value":"Long answer"},{"type":"text","value":"<system-reminder>The user stopped this response. Content may be incomplete.<\/system-reminder>"}]
        row4 user [{"type":"text","value":"queued"}]
        row5 assistant [{"type":"text","value":"Queued answered."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":30,"latestContextTokens":30,"outputTokens":4} model=entry0
        REQUESTS
        req0: user{text}
        req1: user{text} assistant{text} user{text}
        req2: user{text} assistant{text} user{text} assistant{text,text+reminder} user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=nil
        """#
    static let carrierGolden = #"""
        UI
        [0] user content="first"
        [1] assistant usage=10/3/0/0/10
            text "Answer one."
        [2] assistant error="It broke."
        HISTORY
        [0] user [text("first")] db=row0
        [1] assistant [text("Answer one.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"first"}]
        row1 assistant [{"type":"text","value":"Answer one."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":3} error="It broke." model=entry0
        REQUESTS
        req0: user{text}
        STATE processing=false canResume=false cancelled=false committed=1/0 retry=0/0 queue=[] input="" error=It broke.
        """#
}
