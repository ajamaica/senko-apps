import XCTest
import Combine
import UIKit
@testable import Senko

/// What a chat does as its loop starts and stops, as it is interrupted and
/// resumed, and on sync, app-lifecycle and font notifications, compared
/// against transcripts recorded before the view-model PR 7c-1 rewrite.
@MainActor
final class LifecycleCharacterisationTests: XCTestCase {
    private var h: AgentLoopHarness!
    /// What the chat did, in order.
    final class EventLog: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func add(_ entry: String) { lock.lock(); entries.append(entry); lock.unlock() }
        func take() -> [String] { lock.lock(); defer { entries = []; lock.unlock() }; return entries }
    }
    private let log = EventLog()
    private var bag: Set<AnyCancellable> = []
    private var observer: Any?
    private var savedActive: String?
    private var savedAutoCompact: Any?

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        savedActive = AIChatViewModel.activeSessionId
        savedAutoCompact = UserDefaults.standard.object(forKey: "autoCompactOnThreshold")
        AIChatViewModel.activeSessionId = h.sid
        let log = log
        AIChatViewModel.reloadRequested = { reason in log.add("reload(\(reason))") }
        h.vm.retrySnapshotReloadSignal.sink { log.add("snapshot") }.store(in: &bag)
        let sid = h.sid
        observer = NotificationCenter.default.addObserver(forName: .sessionAgentLoopDidEnd, object: nil, queue: .main) { note in
            if (note.object as? String) == sid { log.add("posted(loopDidEnd)") }
        }
    }

    override func tearDown() async throws {
        AIChatViewModel.reloadRequested = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        bag.removeAll()
        if let vm = h?.vm {
            vm.isProcessing = false
            vm.canResume = false
            vm.releasePostStopSyncHold(reason: "tearDown")
        }
        AIChatViewModel.activeSessionId = savedActive
        UserDefaults.standard.set(savedAutoCompact, forKey: "autoCompactOnThreshold")
        await h?.stop()
        h = nil
    }

    private func settle() async {
        try? await Task.sleep(nanoseconds: 250_000_000)
    }

    /// The action, then what it caused and where that left the chat.
    private func step(_ label: String, _ action: () -> Void) async -> String {
        _ = log.take()
        action()
        await settle()
        let events = log.take()
        let vm = h.vm!
        let badges = SessionBadgeStore.shared.badgeStates[h.sid] ?? []
        return "\(label): [\(events.joined(separator: ", "))] processing=\(vm.isProcessing) canResume=\(vm.canResume)"
            + " held=\(vm.isSyncHeld) pendingReload=\(vm.pendingSyncReloadOnIdle) needsSnapshot=\(vm.needsSnapshotReloadOnResume)"
            + " active=\(SessionActivityTracker.shared.activeSessions.contains(h.sid)) paused=\(badges.contains(.paused))"
    }

    private func post(_ name: Notification.Name, _ object: Any? = nil) {
        NotificationCenter.default.post(name: name, object: object)
    }

    func testTurnOnTheSessionOnScreen() async {
        let vm = h.vm!
        var lines: [String] = []
        lines.append(await step("start") { vm.isProcessing = true })
        lines.append(await step("sync while running") { self.post(.cloudSyncDidFetchChanges) })
        lines.append(await step("stop") { vm.isProcessing = false })
        lines.append(await step("sync while held") { self.post(.cloudSyncDidFetchChanges) })
        lines.append(await step("release") { vm.releasePostStopSyncHold(reason: "test") })
        lines.append(await step("release again") { vm.releasePostStopSyncHold(reason: "again") })
        lines.append(await step("sync while idle") { self.post(.cloudSyncDidFetchChanges) })
        lines.append(await step("start again") { vm.isProcessing = true })
        lines.append(await step("interrupted") { vm.canResume = true })
        lines.append(await step("stop interrupted") { vm.isProcessing = false })
        lines.append(await step("new turn ends hold") { vm.isProcessing = true })
        lines.append(await step("stop") { vm.isProcessing = false })
        lines.append(await step("pending set") { vm.pendingSyncReloadOnIdle = true })
        lines.append(await step("resumed during retry") { vm.isTruncatingForRetry = true; vm.canResume = false; vm.isTruncatingForRetry = false })
        lines.append(await step("interrupted again") { vm.canResume = true })
        lines.append(await step("resumed") { vm.canResume = false })
        lines.append(await step("redetected") { vm.isRedetectingInterruptedTail = true; vm.canResume = true; vm.isRedetectingInterruptedTail = false })
        lines.append(await step("same value") { vm.canResume = true })
        lines.append(await step("cleared") { vm.canResume = false })
        XCTAssertEqual(lines.joined(separator: "\n"), Self.onScreenGolden, "golden onScreen")
    }

    func testTurnWhileViewingAnotherSession() async {
        let vm = h.vm!
        AIChatViewModel.activeSessionId = "someone-else"
        var lines: [String] = []
        lines.append(await step("start") { vm.isProcessing = true })
        lines.append(await step("stop") { vm.isProcessing = false })
        lines.append(await step("sync elsewhere") { vm.releasePostStopSyncHold(reason: "x"); self.post(.cloudSyncDidFetchChanges) })
        lines.append(await step("became active elsewhere") { self.post(UIApplication.didBecomeActiveNotification) })
        AIChatViewModel.activeSessionId = h.sid
        lines.append(await step("became active here") { self.post(UIApplication.didBecomeActiveNotification) })
        lines.append(await step("became active, nothing pending") { self.post(UIApplication.didBecomeActiveNotification) })
        lines.append(await step("loop ended on another vm") { self.post(.sessionAgentLoopDidEnd, self.h.sid) })
        lines.append(await step("loop ended for another session") { self.post(.sessionAgentLoopDidEnd, "other-session") })
        lines.append(await step("loop ended while running") { vm.isProcessing = true; self.post(.sessionAgentLoopDidEnd, self.h.sid) })
        lines.append(await step("stop") { vm.isProcessing = false })
        AIChatViewModel.activeSessionId = "someone-else"
        lines.append(await step("loop ended, not on screen") { self.post(.sessionAgentLoopDidEnd, self.h.sid) })
        XCTAssertEqual(lines.joined(separator: "\n"), Self.elsewhereGolden, "golden elsewhere")
    }

    func testBackgroundForegroundAndFont() async {
        let vm = h.vm!
        let browser = AssistantBlock(kind: .browserTool(action: "navigate"), content: "", toolStatus: .running)
        browser.toolStartTime = Date().addingTimeInterval(-6 * 60)
        let fresh = AssistantBlock(kind: .browserTool(action: "click"), content: "", toolStatus: .running)
        fresh.toolStartTime = Date()
        let done = AssistantBlock(kind: .browserTool(action: "scroll"), content: "", toolStatus: .success)
        done.toolStartTime = Date().addingTimeInterval(-6 * 60)
        let shell = AssistantBlock(kind: .shellTool(command: "ls"), content: "", toolStatus: .running)
        shell.toolStartTime = Date().addingTimeInterval(-6 * 60)
        let text = AssistantBlock(kind: .text, content: "hi")
        text.cachedAttributedString = NSAttributedString(string: "hi")
        vm.messages = [ChatMessage(role: .user, content: "q"), ChatMessage(role: .assistant, content: "", blocks: [browser, fresh, done, shell, text])]
        func flags() -> String { [browser, fresh, done, shell].map { "\($0.wasBackgroundSuspended)" }.joined(separator: ",") }
        var lines: [String] = []
        lines.append(await step("foreground without background") { self.post(UIApplication.willEnterForegroundNotification) } + " flags=\(flags())")
        vm.isProcessing = true
        vm.isProcessing = false
        lines.append(await step("background") { self.post(UIApplication.didEnterBackgroundNotification) } + " flags=\(flags())")
        lines.append(await step("foreground") { self.post(UIApplication.willEnterForegroundNotification) } + " flags=\(flags()) keepAlive=\(BackgroundKeepAliveManager.shared.enhancedBackgroundEffective)")
        var changes = 0
        vm.objectWillChange.sink { changes += 1 }.store(in: &bag)
        lines.append(await step("font") { self.post(.fontSettingsMessageBaseChanged) } + " cached=\(text.cachedAttributedString != nil) changes=\(changes)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.appGolden, "golden app")
    }

    func testComposerAndSettingsState() async {
        let vm = h.vm!
        var lines: [String] = []
        vm.voiceUsedInComposition = true
        vm.inputText = "hello"
        lines.append("typed: voice=\(vm.voiceUsedInComposition)")
        vm.inputText = ""
        lines.append("cleared: voice=\(vm.voiceUsedInComposition)")
        vm.voiceUsedInComposition = true
        vm.inputText = ""
        lines.append("cleared again: voice=\(vm.voiceUsedInComposition)")
        vm.inputText = "/"
        lines.append("slash: menu=\(vm.showSlashMenu) filter=\(vm.slashFilter.debugDescription)")
        vm.inputText = ""
        vm.pendingCaret = 3
        vm.inputCaret = 2
        lines.append("caret 2: pending=\(vm.pendingCaret.debugDescription)")
        vm.inputCaret = 3
        lines.append("caret 3: pending=\(vm.pendingCaret.debugDescription)")
        vm.autoCompactEnabled = true
        lines.append("autoCompact on: stored=\(UserDefaults.standard.bool(forKey: "autoCompactOnThreshold"))")
        vm.autoCompactEnabled = false
        lines.append("autoCompact off: stored=\(UserDefaults.standard.bool(forKey: "autoCompactOnThreshold"))")
        var changes = 0
        vm.objectWillChange.sink { changes += 1 }.store(in: &bag)
        let was = VoiceOutputState.shared.isEnabled
        VoiceOutputState.shared.isEnabled = !was
        VoiceOutputState.shared.isEnabled = was
        await settle()
        lines.append("read replies toggled twice: changes=\(changes) speak=\(vm.speakEnabled)")
        vm.usesExternalSpeechPlayback = true
        lines.append("external playback: speak=\(vm.speakEnabled)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.composerGolden, "golden composer")
    }

    // MARK: Goldens

    static let onScreenGolden = """
        start: [] processing=true canResume=false held=false pendingReload=false needsSnapshot=false active=true paused=false
        sync while running: [] processing=true canResume=false held=false pendingReload=true needsSnapshot=false active=true paused=false
        stop: [snapshot, reload(deferredSyncReloadOnIdle)] processing=false canResume=false held=true pendingReload=true needsSnapshot=false active=false paused=false
        sync while held: [reload(cloudSyncDidFetchChanges)] processing=false canResume=false held=true pendingReload=true needsSnapshot=false active=false paused=false
        release: [reload(syncHoldReleased(test))] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false
        release again: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false
        sync while idle: [reload(cloudSyncDidFetchChanges)] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false
        start again: [] processing=true canResume=false held=false pendingReload=false needsSnapshot=false active=true paused=false
        interrupted: [] processing=true canResume=true held=false pendingReload=false needsSnapshot=false active=true paused=true
        stop interrupted: [snapshot] processing=false canResume=true held=true pendingReload=false needsSnapshot=false active=false paused=true
        new turn ends hold: [] processing=true canResume=true held=false pendingReload=false needsSnapshot=false active=true paused=false
        stop: [snapshot] processing=false canResume=true held=true pendingReload=false needsSnapshot=false active=false paused=false
        pending set: [] processing=false canResume=true held=true pendingReload=true needsSnapshot=false active=false paused=false
        resumed during retry: [] processing=false canResume=false held=true pendingReload=true needsSnapshot=false active=false paused=false
        interrupted again: [] processing=false canResume=true held=true pendingReload=true needsSnapshot=false active=false paused=true
        resumed: [reload(deferredAfterResumeCleared)] processing=false canResume=false held=true pendingReload=false needsSnapshot=false active=false paused=false
        redetected: [] processing=false canResume=true held=true pendingReload=false needsSnapshot=false active=false paused=true
        same value: [] processing=false canResume=true held=true pendingReload=false needsSnapshot=false active=false paused=true
        cleared: [] processing=false canResume=false held=true pendingReload=false needsSnapshot=false active=false paused=false
        """
    static let elsewhereGolden = """
        start: [] processing=true canResume=false held=false pendingReload=false needsSnapshot=false active=true paused=false
        stop: [posted(loopDidEnd)] processing=false canResume=false held=true pendingReload=false needsSnapshot=true active=false paused=false
        sync elsewhere: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=true active=false paused=false
        became active elsewhere: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=true active=false paused=false
        became active here: [snapshot] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false
        became active, nothing pending: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false
        loop ended on another vm: [posted(loopDidEnd), reload(detachedVMLoopEnd)] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false
        loop ended for another session: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false
        loop ended while running: [posted(loopDidEnd)] processing=true canResume=false held=false pendingReload=false needsSnapshot=false active=true paused=false
        stop: [snapshot] processing=false canResume=false held=true pendingReload=false needsSnapshot=false active=false paused=false
        loop ended, not on screen: [posted(loopDidEnd)] processing=false canResume=false held=true pendingReload=false needsSnapshot=false active=false paused=false
        """
    static let appGolden = """
        foreground without background: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false flags=false,false,false,false
        background: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false flags=false,false,false,false
        foreground: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false flags=true,false,false,false keepAlive=false
        font: [] processing=false canResume=false held=false pendingReload=false needsSnapshot=false active=false paused=false cached=false changes=1
        """
    static let composerGolden = """
        typed: voice=true
        cleared: voice=false
        cleared again: voice=true
        slash: menu=true filter=""
        caret 2: pending=Optional(3)
        caret 3: pending=nil
        autoCompact on: stored=true
        autoCompact off: stored=false
        read replies toggled twice: changes=4 speak=false
        external playback: speak=false
        """
}
