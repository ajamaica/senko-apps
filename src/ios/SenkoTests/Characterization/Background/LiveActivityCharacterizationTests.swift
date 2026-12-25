#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import XCTest
@testable import Senko

/// Black-box pins for the Live Activity content (BI spec §4.3, §4.6, §4.7):
/// the tool table, the per-session snapshot text and the ContentState that
/// actually reaches ActivityKit, including privacy redaction.
@MainActor
final class LiveActivityCharacterizationTests: XCTestCase {
    private var switches: KeepAliveSwitches!
    private var defaultsSnapshot: DefaultsSnapshot!
    private var sessions: [String] = []

    override func setUp() async throws {
        switches = KeepAliveSwitches()
        defaultsSnapshot = DefaultsSnapshot(["liveActivityEnabled"])
        Bundle.setLanguage("en")
    }

    override func tearDown() async throws {
        for sid in sessions {
            SessionActivityTracker.shared.setInactive(sid, source: "char-test")
            SessionActivityTracker.shared.sessionToolInfo[sid] = nil
            IntentAgentRun.systemProgressSessions.remove(sid)
        }
        sessions = []
        AgentLiveActivityManager.shared.endActivity()
        switches.restore()
        defaultsSnapshot.restore()
        let lang = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        Bundle.setLanguage(lang.isEmpty ? nil : lang)
    }

    private func newSession(active: Bool = true) -> String {
        let sid = "char-la-\(UUID().uuidString)"
        sessions.append(sid)
        if active { SessionActivityTracker.shared.setActive(sid, source: "char-test") }
        return sid
    }

    // MARK: Tool table

    func testToolSymbolAndLabelTable() {
        let table: [(String, String, String)] = [
            ("browser", "globe", "Browser"),
            ("browser_use", "globe", "Browser"),
            ("shell", "terminal", "Shell"),
            ("shell_execute", "terminal", "Shell"),
            ("file_read", "doc.text", "Read File"),
            ("file_write", "doc.text.fill", "Write File"),
            ("file_edit", "pencil.line", "Edit File"),
            ("read_image", "photo", "Read Image"),
            ("memory", "brain.head.profile", "Memory"),
            ("text", "bubble", "Responding"),
            ("thinking", "lightbulb.max", "Thinking…"),
            ("code_interpret", "chevron.left.forwardslash.chevron.right", "Running code"),
            ("web_search", "ellipsis.circle", "Working"),
            ("", "ellipsis.circle", "Working"),
        ]
        for (tool, symbol, label) in table {
            XCTAssertEqual(AgentLiveActivityManager.sfSymbol(forTool: tool), symbol, tool)
            XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: tool), label, tool)
        }
        XCTAssertEqual(AgentLiveActivityManager.displayStatus(forToolStatus: "streaming"), "Streaming")
        XCTAssertEqual(AgentLiveActivityManager.displayStatus(forToolStatus: "ls -la"), "ls -la")
        XCTAssertEqual(AgentLiveActivityManager.userAudioToggleSource, "liveActivityToggle")
    }

    // MARK: Snapshots

    func testSessionSnapshotTitleIconAndStatusText() {
        let tracker = SessionActivityTracker.shared
        let shell = newSession()
        tracker.updateSessionTitle(shell, title: "Clean the repo")
        tracker.updateToolInfo(sessionId: shell, toolName: "shell_execute", toolStatus: "git status")
        tracker.updateLoopIteration(shell, iteration: 3)
        let idle = newSession()
        let browser = newSession()
        tracker.updateToolInfo(sessionId: browser, toolName: "browser", toolStatus: "")
        let text = newSession()
        tracker.updateToolInfo(sessionId: text, toolName: "text", toolStatus: "streaming")

        let snaps = BackgroundKeepAliveManager.shared.buildLiveSessionSnapshots()
            .filter { sessions.contains($0.sessionId) }
        XCTAssertEqual(snaps.map(\.sessionId), sessions.sorted(), "one per active session, sorted by id")
        let byId = Dictionary(uniqueKeysWithValues: snaps.map { ($0.sessionId, $0) })

        XCTAssertEqual(byId[shell]?.title, "Clean the repo")
        XCTAssertEqual(byId[shell]?.toolIcon, "terminal")
        XCTAssertEqual(byId[shell]?.toolStatus, "Shell · git status")
        XCTAssertEqual(byId[shell]?.loopIteration, 3)
        XCTAssertEqual(byId[shell]?.isCompleted, false)
        XCTAssertEqual(byId[shell]?.lastMessage, "")

        XCTAssertEqual(byId[idle]?.title, "Agent Task")
        XCTAssertEqual(byId[idle]?.toolIcon, "ellipsis.circle")
        XCTAssertEqual(byId[idle]?.toolStatus, "Working...")
        XCTAssertEqual(byId[idle]?.loopIteration, 0)

        XCTAssertEqual(byId[browser]?.toolStatus, "Browser")
        XCTAssertEqual(byId[browser]?.toolIcon, "globe")
        XCTAssertEqual(byId[text]?.toolStatus, "Responding · Streaming")
    }

    // MARK: ContentState pushed to ActivityKit

    private func currentState() -> AgentActivityAttributes.ContentState? {
        #if targetEnvironment(macCatalyst)
        nil
        #else
        Activity<AgentActivityAttributes>.activities.last?.content.state
        #endif
    }

    private func requireActivities() throws {
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("Live Activities are not available on Mac")
        #else
        guard AgentLiveActivityManager.isLiveActivitySupported,
              ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw XCTSkip("Live Activities are not available in this simulator")
        }
        UserDefaults.standard.set(true, forKey: "liveActivityEnabled")
        #endif
    }

    private func snapshot(_ sid: String, title: String, icon: String = "terminal",
                          status: String = "Shell · rm -rf build") -> LiveSessionSnapshot {
        LiveSessionSnapshot(sessionId: sid, title: title, toolIcon: icon, toolStatus: status, loopIteration: 2)
    }

    func testStartKeepsOnlyTrackedSessionsAndCountsThem() throws {
        try requireActivities()
        BackgroundKeepAliveManager.shared.liveActivityPrivacyMode = false
        let live = newSession()
        let gone = newSession(active: false)
        let system = newSession()
        IntentAgentRun.systemProgressSessions.insert(system)
        AgentLiveActivityManager.shared.startActivity(sessions: [
            snapshot(live, title: "Live task"), snapshot(gone, title: "Finished elsewhere"),
            snapshot(system, title: "System progress run"),
        ])
        let state = try XCTUnwrap(currentState())
        XCTAssertEqual(state.sessions.map(\.sessionId), [live])
        XCTAssertEqual(state.activeSessionCount, 1)
        XCTAssertEqual(state.carouselIndex, 0)
        XCTAssertEqual(state.sessions.first?.title, "Live task")
        XCTAssertEqual(state.sessions.first?.toolStatus, "Shell · rm -rf build")
        XCTAssertEqual(state.soulName, AgentLiveActivityManager.currentSoulName())
        XCTAssertFalse(state.soulName.isEmpty)
        XCTAssertFalse(state.allCompleted)
        XCTAssertFalse(state.privacyMode)
        XCTAssertNil(state.finishedAt)
    }

    func testPrivacyModeRedactsConversationFieldsOnly() throws {
        try requireActivities()
        BackgroundKeepAliveManager.shared.liveActivityPrivacyMode = true
        let a = newSession()
        let b = newSession()
        AgentLiveActivityManager.shared.startActivity(sessions: [
            snapshot(a, title: "Divorce papers"), snapshot(b, title: "Bank login", icon: "globe", status: "Browser · bank.com"),
        ])
        let state = try XCTUnwrap(currentState())
        XCTAssertTrue(state.privacyMode)
        XCTAssertEqual(state.activeSessionCount, 2)
        XCTAssertEqual(state.soulName, AgentLiveActivityManager.currentSoulName(), "soul name survives")
        XCTAssertEqual(state.latestToolIcon, "circle.dashed")
        XCTAssertFalse(state.minimalShowsTool)
        XCTAssertEqual(state.sessions.count, 2)
        for snap in state.sessions {
            XCTAssertEqual(snap.title, "Agent Task")
            XCTAssertEqual(snap.toolStatus, "Working…")
            XCTAssertEqual(snap.toolIcon, "circle.dashed")
            XCTAssertEqual(snap.lastMessage, "")
            XCTAssertEqual(snap.loopIteration, 2, "loop iteration is not redacted")
        }
        XCTAssertEqual(Set(state.sessions.map(\.sessionId)), [a, b], "ids are kept for routing")
    }

    func testMarkCompletedCollapsesTheLastMessage() async throws {
        try requireActivities()
        let throttles = (AgentLiveActivityManager.foregroundThrottle, AgentLiveActivityManager.backgroundThrottle)
        AgentLiveActivityManager.foregroundThrottle = 0.2
        AgentLiveActivityManager.backgroundThrottle = 0.2
        defer { (AgentLiveActivityManager.foregroundThrottle, AgentLiveActivityManager.backgroundThrottle) = throttles }
        let bka = BackgroundKeepAliveManager.shared
        bka.liveActivityPrivacyMode = false
        // Completion updates go through the keep-alive manager, which only
        // pushes while its master switch is on (BI R3).
        bka.enhancedBackgroundEnabled = true
        bka.backgroundSpeakEnabled = true
        let running = newSession()
        let done = newSession()
        AgentLiveActivityManager.shared.startActivity(sessions: [
            snapshot(running, title: "Still going"), snapshot(done, title: "Report"),
        ])
        let long = "  First line\nsecond line " + String(repeating: "x", count: 200)
        AgentLiveActivityManager.shared.markSessionCompleted(sessionId: done, lastMessage: long)
        // Updates are throttled in the foreground (3 s in the app, shortened here).
        var state = currentState()
        for _ in 0..<100 where state?.sessions.first(where: { $0.sessionId == done })?.isCompleted != true {
            try await Task.sleep(for: .milliseconds(100))
            state = currentState()
        }
        let snap = try XCTUnwrap(state?.sessions.first { $0.sessionId == done })
        XCTAssertTrue(snap.isCompleted)
        XCTAssertEqual(snap.toolIcon, "checkmark.circle.fill")
        XCTAssertEqual(snap.toolStatus, "Completed")
        XCTAssertEqual(snap.lastMessage.count, 120)
        XCTAssertTrue(snap.lastMessage.hasPrefix("First line second line xxx"))

        let bridge = newSession()
        AgentLiveActivityManager.shared.markSessionCompleted(sessionId: bridge, lastMessage: RawMessage.internalBridgeTexts[1])
        for _ in 0..<100 where currentState()?.sessions.first(where: { $0.sessionId == bridge })?.isCompleted != true {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(currentState()?.sessions.first { $0.sessionId == bridge }?.lastMessage,
                       "Task interrupted by a new message")
    }
}
