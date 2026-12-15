import XCTest
@testable import Senko

/// Chat spec part A (§A.3, §A.5, §A.7, §A.9, §A.12–A.13, §A.17; test gaps
/// A.24): view-model state rules other code relies on — composer flags,
/// session creation and its notification, sync-hold reload deferral, the
/// enhanced-cache toggle, stream-tail clearing, offload migration, unread
/// badging and the Stop button's no-op rule — plus the pinned limits.
@MainActor
final class ChatViewModelCoreCharacterizationTests: XCTestCase {
    private typealias G = ProviderGraph
    private let fx = SharedSessionFixture()
    private var swap: SharedProviderConfigSwap?

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
    }

    override func tearDown() async throws {
        AIChatViewModel.reloadRequested = nil
        await fx.cleanUp()
        swap?.restore()
        swap = nil
    }

    // MARK: - Limits

    func testPinnedLimits() {
        XCTAssertEqual(AIChatViewModel.kMaxToolResultChars, 15_000)
        XCTAssertEqual(AIChatViewModel.kImageContextKeepCount, 20)
        XCTAssertEqual(AIChatViewModel.kPerImageMaxBytes, 5 * 1024 * 1024)
        XCTAssertEqual(AIChatViewModel.kMessageImageMaxBytes, 25 * 1024 * 1024)
        XCTAssertEqual(AIChatViewModel.kRequestImageMaxBytes, 25 * 1024 * 1024)
        XCTAssertEqual(AIChatViewModel.maxAgentTurns, 200)
        XCTAssertEqual(AIChatViewModel.maxInLoopCompactions, 3)
        XCTAssertEqual(AIChatViewModel.maxConcurrentTools, 10)
        XCTAssertEqual(AIChatViewModel.retryDelays, [3, 5, 10, 15, 30])
        XCTAssertEqual(AIChatViewModel.postStopSyncHoldSeconds, 60)
    }

    // MARK: - Composer state

    func testClearingTheComposerClearsTheVoiceFlagOnlyOnATransitionToEmpty() {
        let vm = AIChatViewModel()
        vm.voiceUsedInComposition = true
        vm.inputText = "a"
        XCTAssertTrue(vm.voiceUsedInComposition)
        vm.inputText = ""
        XCTAssertFalse(vm.voiceUsedInComposition)
        vm.voiceUsedInComposition = true
        vm.inputText = ""
        XCTAssertTrue(vm.voiceUsedInComposition, "empty → empty is not a clear")
    }

    func testPendingCaretClearsOnlyWhenTheCaretArrives() {
        let vm = AIChatViewModel()
        vm.inputText = "hello world"
        vm.pendingCaret = 5
        vm.inputCaret = 3
        XCTAssertEqual(vm.pendingCaret, 5)
        vm.inputCaret = 5
        XCTAssertNil(vm.pendingCaret)
    }

    func testAutoCompactIsAGlobalDefault() {
        let key = "autoCompactOnThreshold"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        UserDefaults.standard.removeObject(forKey: key)
        let vm = AIChatViewModel()
        XCTAssertFalse(vm.autoCompactEnabled)
        vm.autoCompactEnabled = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? Bool, true)
        XCTAssertTrue(AIChatViewModel().autoCompactEnabled, "a fresh view model reads it")

        // Setting the same value again writes nothing: a value planted behind
        // the view model's back survives.
        UserDefaults.standard.set("sentinel", forKey: key)
        vm.autoCompactEnabled = true
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "sentinel")
    }

    // MARK: - Session creation

    func testEnsureSessionPostsOneSessionDidCreateWithTheDraftId() async throws {
        let vm = AIChatViewModel()
        vm.draftId = "__new__X"
        var notes: [Notification] = []
        let token = NotificationCenter.default.addObserver(forName: .sessionDidCreate, object: nil, queue: nil) { notes.append($0) }
        defer { NotificationCenter.default.removeObserver(token) }

        let id = await vm.ensureSessionReturningId()
        fx.adopt(id)
        XCTAssertEqual(vm.sessionId, id)
        XCTAssertEqual(AIChatViewModel.activeSessionId, id)
        XCTAssertTrue(ViewModelCache.shared.get(for: id) === vm, "cached under the new id")
        let mine = notes.filter { $0.object as? String == id }
        XCTAssertEqual(mine.count, 1)
        XCTAssertEqual(mine.first?.userInfo as? [String: String], ["draftId": "__new__X"])

        let again = await vm.ensureSessionReturningId()
        XCTAssertEqual(again, id)
        XCTAssertEqual(notes.filter { $0.object as? String == id }.count, 1, "a second call posts nothing")
        let exists = await ChatStore.shared.sessionExists(id: id)
        XCTAssertTrue(exists)
    }

    func testEnsureSessionWhileProcessingMovesActivityOffTheDraft() async throws {
        let tracker = SessionActivityTracker.shared
        let draft = "__new__\(UUID().uuidString)"
        let vm = AIChatViewModel()
        vm.draftId = draft
        tracker.setActive(draft, source: "test")
        vm.isProcessing = true
        let id = await vm.ensureSessionReturningId()
        fx.adopt(id)
        defer {
            vm.isProcessing = false
            tracker.setInactive(id, source: "test")
            tracker.setInactive(draft, source: "test")
        }
        XCTAssertTrue(tracker.activeSessions.contains(id))
        XCTAssertFalse(tracker.activeSessions.contains(draft))
        XCTAssertEqual(tracker.draftAliases[draft], id)
        XCTAssertTrue(tracker.isActive(draft), "the draft id reaches the run through the alias")
    }

    // MARK: - Reload hold

    func testSyncHoldDefersBackgroundReloadsButNotSessionOpen() async {
        let vm = AIChatViewModel()
        vm.sessionId = await fx.makeSession()
        var reasons: [String] = []
        AIChatViewModel.reloadRequested = { reasons.append($0) }
        vm.postStopSyncHoldUntil = Date().addingTimeInterval(60)
        XCTAssertTrue(vm.isSyncHeld)

        await vm.reloadMessagesFromDB(reason: "cloudSyncDidFetchChanges")
        XCTAssertTrue(vm.pendingSyncReloadOnIdle, "held, never dropped")
        vm.pendingSyncReloadOnIdle = false
        await vm.reloadMessagesFromDB(reason: "deferredSyncReloadOnIdle")
        XCTAssertTrue(vm.pendingSyncReloadOnIdle)
        vm.pendingSyncReloadOnIdle = false
        await vm.reloadMessagesFromDB(reason: "sessionOpen")
        XCTAssertFalse(vm.pendingSyncReloadOnIdle, "other reasons pass the hold")
        XCTAssertEqual(reasons, ["cloudSyncDidFetchChanges", "deferredSyncReloadOnIdle", "sessionOpen"])
        vm.postStopSyncHoldUntil = nil
    }

    func testABusyViewModelRearmsTheReload() async {
        let vm = AIChatViewModel()
        vm.sessionId = await fx.makeSession()
        vm.isCompacting = true
        await vm.reloadMessagesFromDB(reason: "sessionOpen")
        XCTAssertTrue(vm.pendingSyncReloadOnIdle)
        vm.isCompacting = false
    }

    // MARK: - Enhanced cache toggle

    func testEnhancedCacheToggleOnlyForOfficialAnthropic() async {
        func toggle(_ type: ProviderType, base: String?) async -> Bool {
            var inst = G.instance("cache", type: type)
            inst.customBaseURL = base
            let entry = G.entry(inst, model: "char-cache-\(UUID().uuidString.prefix(4))")
            let group = G.group("Default", members: [entry])
            swap?.restore()
            swap = SharedProviderConfigSwap(G.config(instances: [inst], entries: [entry], groups: [group], primary: group.id))
            let vm = AIChatViewModel()
            vm.sessionId = await fx.makeSession(modelId: entry.model.id)
            ProviderConfigStore.shared.setBinding(
                SessionModelBinding(sessionId: vm.sessionId!, primarySource: .directEntry(modelEntryId: entry.id)), for: vm.sessionId!)
            return vm.showEnhancedCacheToggle
        }
        let official = await toggle(.anthropic, base: nil)
        let proxied = await toggle(.anthropic, base: "https://x")
        let empty = await toggle(.anthropic, base: "")
        let openAI = await toggle(.openAI, base: nil)
        XCTAssertTrue(official)
        XCTAssertFalse(proxied)
        XCTAssertTrue(empty)
        XCTAssertFalse(openAI)
    }

    // MARK: - Stream tail

    private func block(_ kind: AssistantBlockKind, _ status: ToolBlockStatus? = nil) -> AssistantBlock {
        AssistantBlock(kind: kind, content: "x", toolStatus: status)
    }

    private func tailFixture() -> ChatMessage {
        ChatMessage(role: .assistant, content: "", blocks: [
            block(.text), block(.shellTool(command: "a"), .success), block(.text), block(.thinking),
            block(.shellTool(command: "b"), .streaming(bytes: 0)), block(.shellTool(command: "c"), .success),
        ])
    }

    private func shape(_ m: ChatMessage) -> [String] {
        m.blocks.map { b in
            switch b.kind {
            case .text: return "text"
            case .thinking: return "thinking"
            case .shellTool(let c): return "tool:\(c):\(b.toolStatus?.label ?? "-")"
            default: return "other"
            }
        }
    }

    func testClearUncommittedStreamTail() {
        let m = tailFixture()
        AIChatViewModel.clearUncommittedStreamTail(m, committedBlockCount: 2)
        XCTAssertEqual(shape(m), ["text", "tool:a:success", "tool:c:success"])

        let all = tailFixture()
        AIChatViewModel.clearUncommittedStreamTail(all, committedBlockCount: 99)
        XCTAssertEqual(shape(all).count, 6, "past the end → unchanged")

        let negative = tailFixture()
        AIChatViewModel.clearUncommittedStreamTail(negative, committedBlockCount: -1)
        XCTAssertEqual(shape(negative), ["tool:a:success", "tool:c:success"], "negative is treated as 0")

        let running = ChatMessage(role: .assistant, content: "", blocks: [block(.shellTool(command: "r"), .running)])
        AIChatViewModel.clearUncommittedStreamTail(running, committedBlockCount: 0)
        XCTAssertEqual(shape(running), [])
    }

    // MARK: - Shell input parsing

    func testParseToolInput() {
        let vm = AIChatViewModel()
        let full = vm.parseToolInput(from: #"{"command":"ls","timeout":30,"delay":2}"#)
        XCTAssertEqual(full.command, "ls")
        XCTAssertEqual(full.timeout, 30)
        XCTAssertEqual(full.delay, 2)
        let bad = vm.parseToolInput(from: "not json")
        XCTAssertEqual(bad.command, "")
        XCTAssertEqual(bad.delay, 0)
        let noCommand = vm.parseToolInput(from: #"{"command":5}"#)
        XCTAssertEqual(noCommand.command, "")
        XCTAssertEqual(noCommand.timeout, bad.timeout, "the default timeout")
    }

    // MARK: - Offload migration

    func testLegacyOffloadsMoveIntoTheSessionFolderOnce() async throws {
        let sid = await fx.makeSession()
        // An empty session returns before the migration step, so give it a row.
        await fx.append([SessionRows.user(sid, "hi")])
        let legacy = CharDB.senkoChat.appendingPathComponent("offloads/\(sid)", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: legacy.appendingPathComponent("a.txt"))

        let vm = AIChatViewModel()
        vm.sessionId = sid
        await vm.loadSession()
        let moved = AIChatViewModel.senkoOffloadsPersistentDir(for: sid).appendingPathComponent("a.txt")
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "payload")
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        vm.migrateOffloadsIfNeeded(for: sid)
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "payload", "a second call is a no-op")
    }

    // MARK: - Stop and background

    func testStopCurrentCommandIsANoOpWithNothingRunning() {
        let vm = AIChatViewModel()
        vm.stopCurrentCommand()
        XCTAssertFalse(vm.commandCancelledByUser)
        vm.toolDelayWaitCount = 1
        vm.stopCurrentCommand()
        XCTAssertTrue(vm.commandCancelledByUser)
        vm.toolDelayWaitCount = 0
    }

    func testWaitIfBackgroundSuspendedReturnsAtOnceWhenActive() async {
        let vm = AIChatViewModel()
        vm.backgroundSuspended = true
        await vm.waitIfBackgroundSuspended()
        XCTAssertFalse(vm.backgroundSuspended)
        vm.endBackgroundProcessing()
    }

    func testEndBackgroundProcessingWithoutAGrantBadgesOnceAndNeverNotifies() async {
        let sid = await fx.makeSession()
        let vm = AIChatViewModel()
        vm.sessionId = sid
        let savedActive = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = "someone-else"
        defer { AIChatViewModel.activeSessionId = savedActive }
        vm.agentHistory = [AgentMessage(role: .user, parts: [.text("q")]),
                           AgentMessage(role: .assistant, parts: [.text("a")])]
        let savedNotifier = AIChatViewModel.completionNotifier
        var notified = 0
        AIChatViewModel.completionNotifier = { _, _, _, _, _ in notified += 1 }
        defer { AIChatViewModel.completionNotifier = savedNotifier }
        SessionBadgeStore.shared.remove(.unread, for: sid)

        vm.endBackgroundProcessing()
        XCTAssertTrue((SessionBadgeStore.shared.badgeStates[sid]?.contains(.unread) ?? false))
        SessionBadgeStore.shared.remove(.unread, for: sid)
        vm.endBackgroundProcessing()
        XCTAssertFalse((SessionBadgeStore.shared.badgeStates[sid]?.contains(.unread) ?? false), "a second end does not re-badge")
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(notified, 0)
        XCTAssertEqual(vm.lastBadgedAssistantTurnCount, 1)
    }

    func testTheForegroundSessionIsNeverBadged() async {
        let sid = await fx.makeSession()
        let vm = AIChatViewModel()
        vm.sessionId = sid
        let savedActive = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = sid
        defer { AIChatViewModel.activeSessionId = savedActive }
        vm.agentHistory = [AgentMessage(role: .assistant, parts: [.text("a")])]
        vm.endBackgroundProcessing()
        XCTAssertFalse((SessionBadgeStore.shared.badgeStates[sid]?.contains(.unread) ?? false))
        XCTAssertEqual(vm.lastBadgedAssistantTurnCount, 1, "its count still advances")
    }

    // MARK: - Kernel boot

    func testKernelBootGoesThroughBootingToBooted() async throws {
        let vm = AIChatViewModel()
        XCTAssertEqual(vm.kernelStatus, .notBooted)
        var seen: [KernelStatus] = []
        let sub = vm.$kernelStatus.sink { seen.append($0) }
        defer { sub.cancel() }
        vm.ensureKernelBooted()
        XCTAssertEqual(vm.kernelStatus, .booting)
        vm.ensureKernelBooted()
        let deadline = Date().addingTimeInterval(60)
        while vm.kernelStatus == .booting, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(vm.kernelStatus, .booted)
        XCTAssertEqual(seen, [.notBooted, .booting, .booted], "booted once")
    }
}
