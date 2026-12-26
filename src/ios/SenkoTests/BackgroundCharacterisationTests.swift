import XCTest
import UIKit
@testable import Senko

/// The background-task funnel (completion notification text, unread badge,
/// grant bookkeeping), the background tool-status line, stopping a command,
/// takeover resumption and clearing the chat, compared against transcripts
/// recorded before the view-model PR 7a rewrite.
@MainActor
final class BackgroundCharacterisationTests: XCTestCase {
    private var h: AgentLoopHarness!
    private var posted: [String] = []
    private var savedNotifier: ((String, String, String, Bool, Bool) -> Void)!
    private var savedActive: String?
    private var savedFinisher: ((String, String, Bool) async -> Void)!
    /// How many runs' ends have got past their Live Activity step (the step before the notification).
    private var finisherRuns = 0

    override func setUp() async throws {
        savedNotifier = AIChatViewModel.completionNotifier
        savedFinisher = AIChatViewModel.liveActivityFinisher
        let finisher = AIChatViewModel.liveActivityFinisher
        AIChatViewModel.liveActivityFinisher = { [weak self] sid, summary, othersRunning in
            await finisher(sid, summary, othersRunning)
            await MainActor.run { self?.finisherRuns += 1 }
        }
        savedActive = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = "someone-else"
        AIChatViewModel.completionNotifier = { [weak self] title, summary, _, isError, wasBackground in
            MainActor.assumeIsolated {
                self?.posted.append("posted title=\(title.debugDescription) summary=\(summary.debugDescription) error=\(isError) bg=\(wasBackground)")
            }
        }
    }

    override func tearDown() async throws {
        AIChatViewModel.completionNotifier = savedNotifier
        AIChatViewModel.liveActivityFinisher = savedFinisher
        AIChatViewModel.activeSessionId = savedActive
        if let h {
            h.vm.endBackgroundProcessing()
            SessionBadgeStore.shared.remove(.unread, for: h.sid)
            await h.stop()
        }
        h = nil
    }

    private func start(title: String? = "Loop test") async {
        h = AgentLoopHarness()
        await h.start(title: title)
    }

    private func user(_ text: String) -> AgentMessage { AgentMessage(role: .user, parts: [.text(text)]) }
    private func reply(_ parts: AgentContentPart...) -> AgentMessage { AgentMessage(role: .assistant, parts: parts) }
    private func use(_ id: String) -> AgentContentPart { .toolUse(id: id, name: "char_probe", input: ["q": 1]) }

    private var unread: Bool { SessionBadgeStore.shared.badgeStates[h.sid]?.contains(.unread) ?? false }

    /// Begins and ends a background run over `history`, returning what it left behind.
    private func finish(_ history: [AgentMessage], firstMessage: String = "first message", error: String? = nil,
                        suppress: Bool = false, begin: Bool = true) async -> String {
        let vm = h.vm!
        vm.messages = [ChatMessage(role: .user, content: firstMessage)]
        if let error {
            let failed = ChatMessage(role: .assistant, content: "")
            failed.error = error
            vm.messages.append(failed)
        }
        vm.agentHistory = history
        vm.suppressGeneralCompletionNotification = suppress
        SessionBadgeStore.shared.remove(.unread, for: h.sid)
        posted = []
        if begin { vm.beginBackgroundProcessing() }
        let began = vm.backgroundTaskID != .invalid
        let live = AIChatViewModel.liveBackgroundTaskCount
        let ran = finisherRuns
        vm.endBackgroundProcessing()
        let liveAfter = AIChatViewModel.liveBackgroundTaskCount
        // A run that posts is waited for; one that can't (no grant, so no end task; or suppressed, once its end
        // task is past the Live Activity step) is given the store read the end task makes, then a settle.
        let quiet = !began || suppress
        _ = await h.waitUntil(timeout: 2) { !self.posted.isEmpty || (quiet && (!began || self.finisherRuns > ran)) }
        _ = await ChatStore.shared.getSession(h.sid)
        if posted.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
        var out = posted.isEmpty ? "not posted" : posted.joined(separator: " | ")
        out += " began=\(began) ended=\(vm.backgroundTaskID == .invalid) liveDelta=\(liveAfter - live)"
        out += " unread=\(unread) baseline=\(vm.lastBadgedAssistantTurnCount) suppress=\(vm.suppressGeneralCompletionNotification)"
        out += " timer=\(vm.backgroundStatusTimer != nil)"
        return out
    }

    func testCompletionNotificationText() async {
        await start()
        let bridge = RawMessage.internalBridgeText
        let cases: [(String, [AgentMessage])] = [
            ("markdown", [user("q"), reply(.text("**Bold** answer with `code`"))]),
            ("tools then text", [user("q"), reply(.text("Calling"), use("a")), user("r"), reply(.text("Final words"), use("b"))]),
            ("pure before tools", [user("q"), reply(.text("Pure one")), user("q2"), reply(.text("Later"), use("c"))]),
            ("pure empty", [user("q"), reply(.text("Has text"), use("d")), reply(.text(""))]),
            ("bridge only", [user("q"), reply(.text(bridge))]),
            ("bridge then text", [user("q"), reply(.text("Real answer")), reply(.text("  \(bridge)\n"))]),
            ("old bridge", [user("q"), reply(.text(RawMessage.internalBridgeTexts[1]))]),
            ("nothing", [user("q")]),
            ("tool only", [user("q"), reply(use("e"))]),
            ("long", [user("q"), reply(.text(String(repeating: "abcde ", count: 60)))]),
            ("multi text", [user("q"), reply(.text("Line one"), .text("Line two"))]),
        ]
        var lines: [String] = []
        for (name, history) in cases { lines.append("\(name): \(await finish(history))") }
        lines.append("error: \(await finish([user("q"), reply(.text("Oops"))], error: "boom"))")
        lines.append("suppressed: \(await finish([user("q"), reply(.text("Quiet"))], suppress: true))")
        lines.append("after suppressed: \(await finish([user("q"), reply(.text("Loud")), reply(.text("Again"))]))")
        lines.append("no grant: \(await finish([user("q"), reply(.text("x")), reply(.text("y")), reply(.text("z"))], begin: false))")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.notificationGolden, "golden notification")
    }

    func testFallbackTitleFromTheFirstMessage() async {
        await start(title: nil)
        let long = String(repeating: "word ", count: 20)
        let first = await finish([user("q"), reply(.text("Answer"))], firstMessage: long)
        h.vm.messages = []
        h.vm.agentHistory = [user("q"), reply(.text("A")), reply(.text("B"))]
        posted = []
        h.vm.beginBackgroundProcessing()
        h.vm.endBackgroundProcessing()
        _ = await h.waitUntil(timeout: 2) { !self.posted.isEmpty }
        XCTAssertEqual("\(first)\n\(posted)", Self.fallbackTitleGolden, "golden fallbackTitle")
    }

    func testUnreadBadgeFollowsNewCompletions() async {
        await start()
        let vm = h.vm!
        var lines: [String] = []
        func end(_ label: String) {
            SessionBadgeStore.shared.remove(.unread, for: h.sid)
            vm.endBackgroundProcessing()
            lines.append("\(label): unread=\(unread) baseline=\(vm.lastBadgedAssistantTurnCount)")
        }
        vm.agentHistory = []
        end("empty")
        vm.agentHistory = [user("q"), reply(.text("one"))]
        end("one turn")
        end("again")
        AIChatViewModel.activeSessionId = h.sid
        vm.agentHistory += [user("q"), reply(.text("two"))]
        end("watching")
        AIChatViewModel.activeSessionId = "someone-else"
        end("after watching")
        vm.agentHistory += [reply(.text("three"))]
        end("grew")
        vm.sessionId = nil
        vm.agentHistory += [reply(.text("four"))]
        end("no session")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.badgeGolden, "golden badge")
    }

    func testBackgroundToolStatusLine() async {
        await start()
        let vm = h.vm!
        func block(_ kind: AssistantBlockKind, _ content: String = "", status: ToolBlockStatus? = nil, summary: String? = nil) -> AssistantBlock {
            let b = AssistantBlock(kind: kind, content: content, toolStatus: status)
            b.toolSummary = summary
            return b
        }
        func line(_ label: String, _ blocks: [AssistantBlock]?, pid: Int32 = 0) -> String {
            vm.messages = [ChatMessage(role: .user, content: "q")]
            if let blocks { vm.messages.append(ChatMessage(role: .assistant, content: "", blocks: blocks)) }
            vm.runningCommandPid = pid
            SessionActivityTracker.shared.currentToolStatus = ""
            let summary = vm.backgroundToolStatusSummary()
            let info = SessionActivityTracker.shared.sessionToolInfo[h.sid]
            return "\(label): \(summary) | current=\(SessionActivityTracker.shared.currentToolStatus.debugDescription)"
                + " info=\(info.map { "\($0.toolName)/\($0.toolStatus)" } ?? "nil")"
        }
        let longOutput = (1...30).map { "line \($0)" }.joined(separator: "\n")
        let lines = [
            line("user last", nil),
            line("no blocks", []),
            line("text only", [block(.text, "hello"), block(.text, "streaming words")]),
            line("shell running", [block(.text, "x"), block(.shellTool(command: "ls -la /root"), longOutput, status: .running, summary: "List the root")], pid: 42),
            line("read success", [block(.fileReadTool(path: "/root/a.txt"), "abc", status: .success)]),
            line("write streaming", [block(.fileWriteTool(path: "/root/b.txt"), status: .streaming(bytes: 512))]),
            line("edit failed", [block(.fileEditTool(path: "/root/c.txt"), status: .failed(message: String(repeating: "e", count: 80)))]),
            line("browser cancelled", [block(.browserTool(action: "navigate"), status: .cancelled)]),
            line("image pending", [block(.readImageTool(path: "/root/i.png"))]),
            line("memory", [block(.memoryTool(action: "save"), status: .success, summary: String(repeating: "m", count: 60))]),
            line("thinking", [block(.thinking, "hmm")]),
            line("info", [block(.info, "note")]),
        ]
        vm.runningCommandPid = 0
        XCTAssertEqual(lines.joined(separator: "\n"), Self.statusGolden, "golden status")
    }

    func testStopCommandTakeoverAndClear() async {
        await start()
        let vm = h.vm!
        var lines: [String] = []
        vm.commandCancelledByUser = false
        vm.commandStartTime = Date()
        vm.stopCurrentCommand()
        lines.append("idle stop: cancelled=\(vm.commandCancelledByUser) started=\(vm.commandStartTime != nil)")
        vm.toolDelayWaitCount = 1
        vm.stopCurrentCommand()
        lines.append("delay stop: cancelled=\(vm.commandCancelledByUser) started=\(vm.commandStartTime != nil) pid=\(vm.runningCommandPid)")
        vm.toolDelayWaitCount = 0
        vm.commandCancelledByUser = false
        vm.runningCommandPid = 99_999
        vm.commandStartTime = Date()
        vm.stopCurrentCommand()
        lines.append("pid stop: cancelled=\(vm.commandCancelledByUser) started=\(vm.commandStartTime != nil) pid=\(vm.runningCommandPid)")

        vm.browserTakeoverActive = true
        vm.resumeFromBrowserTakeover()
        lines.append("takeover: active=\(vm.browserTakeoverActive)")
        vm.browserTakeoverActive = false
        await vm.waitIfBrowserTakeover()
        lines.append("no takeover wait: history=\(vm.agentHistory.count)")

        vm.backgroundSuspended = true
        await vm.waitIfBackgroundSuspended()
        lines.append("suspended while active: suspended=\(vm.backgroundSuspended) task=\(vm.backgroundTaskID != .invalid) timer=\(vm.backgroundStatusTimer != nil)")
        vm.endBackgroundProcessing()

        h.provider.script(.reply(AgentScript.text("Answer.") + [AgentScript.endTurn]))
        vm.kernelStatus = .booted
        vm.inputText = "hello"
        vm.send()
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing }
        vm.toolSnapshots = [ToolSnapshotItem(id: "t", toolName: "char_probe", snapshot: ToolSnapshot(type: .text, text: "x", mediaRef: nil, duration: nil), mediaResolver: { _ in URL(fileURLWithPath: "/") })]
        vm.errorMessage = "e"
        vm.historicalMessageIds = [UUID()]
        let before = await h.rows().count
        vm.clearChat()
        _ = await h.waitUntil(timeout: 5) { true }
        try? await Task.sleep(nanoseconds: 500_000_000)
        let after = await h.rows().count
        lines.append("clear: rows \(before)->\(after) messages=\(vm.messages.count) history=\(vm.agentHistory.count) snapshots=\(vm.toolSnapshots.count) error=\(vm.errorMessage ?? "nil") marker=\(vm.cachedLatestMarker == nil) historical=\(vm.historicalMessageIds.count)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.controlsGolden, "golden controls")
    }

    // MARK: Goldens

    static let notificationGolden = """
        markdown: posted title="Loop test" summary="Bold answer with code" error=false bg=false began=true ended=true liveDelta=-1 unread=true baseline=1 suppress=false timer=false
        tools then text: posted title="Loop test" summary="Final words" error=false bg=false began=true ended=true liveDelta=-1 unread=true baseline=2 suppress=false timer=false
        pure before tools: posted title="Loop test" summary="Pure one" error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        pure empty: posted title="Loop test" summary="Has text" error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        bridge only: posted title="Loop test" summary="Task interrupted by a new message. Open the session to continue." error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        bridge then text: posted title="Loop test" summary="Real answer" error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        old bridge: posted title="Loop test" summary="Task interrupted by a new message. Open the session to continue." error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        nothing: posted title="Loop test" summary="Task completed." error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        tool only: posted title="Loop test" summary="Task completed." error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        long: posted title="Loop test" summary="abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde abcde ab" error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        multi text: posted title="Loop test" summary="Line one Line two" error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        error: posted title="Loop test" summary="Oops" error=true bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        suppressed: not posted began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        after suppressed: posted title="Loop test" summary="Again" error=false bg=false began=true ended=true liveDelta=-1 unread=false baseline=2 suppress=false timer=false
        no grant: not posted began=false ended=true liveDelta=0 unread=true baseline=3 suppress=false timer=false
        """
    static let fallbackTitleGolden = """
        posted title="word word word word word word word word word word word word " summary="Answer" error=false bg=false began=true ended=true liveDelta=-1 unread=true baseline=1 suppress=false timer=false
        ["posted title=\\"Agent Task\\" summary=\\"B\\" error=false bg=false"]
        """
    static let badgeGolden = """
        empty: unread=true baseline=0
        one turn: unread=true baseline=1
        again: unread=false baseline=1
        watching: unread=false baseline=2
        after watching: unread=false baseline=2
        grew: unread=true baseline=3
        no session: unread=false baseline=3
        """
    static let statusGolden = """
        user last: no active tool | current="" info=nil
        no blocks: streaming text (0 chars) | current="" info=nil
        text only: streaming text (15 chars) | current="" info=nil
        shell running: tool=shell status=running elapsed=? pids=[42] desc="List the root" output="...↵line 21↵line 22↵line 23↵line 24↵line 25↵line 26↵line 27↵line 28↵line 29↵line 30" | current="shell: running" info=shell/List the root
        read success: tool=file_read status=success elapsed=? desc="a.txt" output="...abc" | current="file_read: success" info=file_read/a.txt
        write streaming: tool=file_write status=streaming(512B) elapsed=? desc="b.txt" | current="file_write: streaming(512B)" info=file_write/b.txt
        edit failed: tool=file_edit status=failed(eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee) elapsed=? desc="c.txt" | current="file_edit: failed(eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee)" info=file_edit/c.txt
        browser cancelled: tool=browser status=cancelled elapsed=? desc="navigate" | current="browser: cancelled" info=browser/navigate
        image pending: tool=read_image status=pending elapsed=? desc="i.png" | current="read_image: pending" info=read_image/i.png
        memory: tool=memory status=success elapsed=? desc="mmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmm" | current="memory: success" info=memory/mmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmmm
        thinking: tool=thinking status=pending elapsed=? desc="" output="...hmm" | current="thinking: pending" info=thinking/
        info: tool=info status=pending elapsed=? desc="" output="...note" | current="info: pending" info=info/
        """
    static let controlsGolden = """
        idle stop: cancelled=false started=true
        delay stop: cancelled=true started=false pid=0
        pid stop: cancelled=true started=false pid=0
        takeover: active=false
        no takeover wait: history=0
        suspended while active: suspended=false task=true timer=true
        clear: rows 2->0 messages=0 history=0 snapshots=0 error=nil marker=true historical=0
        """
}
