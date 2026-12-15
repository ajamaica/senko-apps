import XCTest
@testable import Senko

/// An editor-hosted chat is invisible to the rest of the app: it doesn't
/// take over the active session, badge, notify or start a Live Activity.
@MainActor
final class EmbeddedModeTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var host: FakeEditorHost!
    private var notified: [String] = []
    private var finished: [String] = []
    private var sampledActive = false
    private var savedNotifier: ((String, String, String, Bool, Bool) -> Void)!
    private var savedFinisher: ((String, String, Bool) async -> Void)!
    private var savedActive: String?

    override func setUp() async throws {
        savedNotifier = AIChatViewModel.completionNotifier
        savedFinisher = AIChatViewModel.liveActivityFinisher
        savedActive = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = "other"
        AIChatViewModel.completionNotifier = { [weak self] _, _, sid, _, _ in
            MainActor.assumeIsolated { self?.notified.append(sid) }
        }
        AIChatViewModel.liveActivityFinisher = { [weak self] sid, _, _ in
            await MainActor.run { self?.finished.append(sid) }
        }
        h = AgentLoopHarness()
        await h.start()
        h.seedUserTurn()
        host = FakeEditorHost()
        SessionBadgeStore.shared.remove(.unread, for: h.sid)
    }

    override func tearDown() async throws {
        AIChatViewModel.completionNotifier = savedNotifier
        AIChatViewModel.liveActivityFinisher = savedFinisher
        AIChatViewModel.activeSessionId = savedActive
        h.vm.endBackgroundProcessing()
        SessionBadgeStore.shared.remove(.unread, for: h.sid)
        await h.stop()
        h = nil
        host = nil
    }

    private var unread: Bool { SessionBadgeStore.shared.badgeStates[h.sid]?.contains(.unread) ?? false }

    /// One scripted reply, run the way a send does: processing on, a
    /// background grant, the loop, then the run's end.
    private func runTurn(detachMidRun: Bool = false) async throws {
        h.provider.script(.reply(S.text("done") + [S.endTurn]))
        h.provider.onRequest = { [weak self] _ in
            guard let self else { return }
            if SessionActivityTracker.shared.isActive(self.h.sid) { self.sampledActive = true }
            if detachMidRun { self.h.vm.editorHostState.host = nil }
        }
        h.vm.isProcessing = true
        h.vm.beginBackgroundProcessing()
        try await h.vm.runAgentLoop()
        h.vm.isProcessing = false
        h.vm.endBackgroundProcessing()
        _ = await h.waitUntil(timeout: 2) { !self.notified.isEmpty }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }

    func testEmbeddedRunLeavesActiveSession() async throws {
        h.vm.attach(host)
        try await runTurn()
        XCTAssertEqual(AIChatViewModel.activeSessionId, "other")
    }

    func testEmbeddedRunPostsNoNotificationOrLiveActivity() async throws {
        h.vm.attach(host)
        try await runTurn()
        XCTAssertEqual(notified, [])
        XCTAssertEqual(finished, [])
        XCTAssertFalse(sampledActive, "the tracker never listed the session")
        XCTAssertNil(SessionActivityTracker.shared.sessionToolInfo[h.sid], "no tool info reached the activity tracker")
        XCTAssertEqual(h.vm.backgroundTaskID, .invalid)
    }

    func testEmbeddedRunDoesNotMarkUnread() async throws {
        let before = h.vm.lastBadgedAssistantTurnCount
        h.vm.attach(host)
        try await runTurn()
        XCTAssertFalse(unread)
        XCTAssertEqual(h.vm.lastBadgedAssistantTurnCount, before)
    }

    func testRunDetachedMidRunStaysQuietAtItsEnd() async throws {
        h.vm.attach(host)
        try await runTurn(detachMidRun: true)
        XCTAssertFalse(h.vm.isEmbedded)
        XCTAssertEqual(notified, [])
        XCTAssertEqual(finished, [])
        XCTAssertFalse(unread)
    }

    func testDetachedRunBehavesAsBefore() async throws {
        try await runTurn()
        XCTAssertEqual(notified, [h.sid])
        XCTAssertEqual(finished, [h.sid])
        XCTAssertTrue(unread)
        XCTAssertTrue(sampledActive)
    }

    // MARK: activeSessionId guards, for real

    func testLoadSessionWhileAttachedLeavesActiveSession() async {
        h.vm.attach(host)
        await h.vm.loadSession()
        XCTAssertEqual(AIChatViewModel.activeSessionId, "other")
    }

    func testDraftSessionCreationWhileAttachedLeavesActiveSession() async {
        let vm = AIChatViewModel()
        vm.attach(host)
        let sid = await vm.ensureSessionReturningId()
        h.fx.adopt(sid)
        ViewModelCache.shared.remove(sessionId: sid)
        XCTAssertEqual(AIChatViewModel.activeSessionId, "other")
    }

    func testDraftRunWhileAttachedNeverReachesTheTracker() async {
        let vm = AIChatViewModel()
        vm.attach(host)
        vm.isProcessing = true
        let sid = await vm.ensureSessionReturningId()
        h.fx.adopt(sid)
        let listed = SessionActivityTracker.shared.activeSessions.contains(sid)
        vm.isProcessing = false
        ViewModelCache.shared.remove(sessionId: sid)
        XCTAssertFalse(listed)
    }

    // MARK: On screen while attached

    func testAttachedVMCountsAsOnScreenUntilDetached() {
        XCTAssertFalse(AIChatViewModel.isOnScreen(h.sid))
        h.vm.attach(host)
        XCTAssertTrue(AIChatViewModel.isOnScreen(h.sid))
        h.vm.detach()
        XCTAssertFalse(AIChatViewModel.isOnScreen(h.sid))
    }

    func testDetachKeepsAnotherHoldersRegistration() {
        let saved = AIChatViewModel.visibleSessionIds
        defer { AIChatViewModel.visibleSessionIds = saved }
        h.vm.attach(host)
        AIChatViewModel.visibleSessionIds = [h.sid]
        h.vm.detach()
        XCTAssertTrue(AIChatViewModel.isOnScreen(h.sid), "the chat screen still shows it")
    }

    func testDraftBecomesOnScreenUnderItsRealId() async {
        let vm = AIChatViewModel()
        vm.attach(host)
        let sid = await vm.ensureSessionReturningId()
        h.fx.adopt(sid)
        defer { vm.detach(); ViewModelCache.shared.remove(sessionId: sid) }
        XCTAssertTrue(AIChatViewModel.isOnScreen(sid))
        vm.detach()
        XCTAssertFalse(AIChatViewModel.isOnScreen(sid))
    }

    // MARK: Cache

    private let cache = ViewModelCache.shared

    func testSameVMForChatScreenAndEditor() async {
        await ChatStore.shared.setSessionDocumentRef(host.documentRef, for: h.sid)
        defer { cache.remove(sessionId: h.sid) }
        let a = await cache.vm(for: host.documentRef)
        XCTAssertTrue(cache.getOrCreate(for: h.sid).vm === a)
        XCTAssertEqual(a.sessionId, h.sid)
        XCTAssertEqual(a.documentRef, host.documentRef)
    }

    func testAttachedVMSurvivesMemoryWarning() async {
        await ChatStore.shared.setSessionDocumentRef(host.documentRef, for: h.sid)
        defer { cache.remove(sessionId: h.sid) }
        let vm = await cache.vm(for: host.documentRef)
        vm.attach(host)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertFalse(cache.getOrCreate(for: h.sid).isNew)
    }

    func testNoSessionRowUntilFirstSend() async {
        let ref = DocumentRef(kind: "docs", id: "new-\(UUID().uuidString)", name: "Fresh Doc")
        let vm = await cache.vm(for: ref)
        let again = await cache.vm(for: ref)
        XCTAssertTrue(vm === again, "one draft per document")
        let before = await ChatStore.shared.newestSession(for: ref)
        XCTAssertNil(before)
        vm.attach(FakeEditorHost(documentRef: ref))
        let sid = await vm.ensureSessionReturningId()
        h.fx.adopt(sid)
        defer { vm.detach(); cache.remove(sessionId: sid) }
        let row = await ChatStore.shared.newestSession(for: ref)
        XCTAssertEqual(row?.id, sid)
        XCTAssertEqual(row?.documentRef, ref)
        XCTAssertEqual(row?.title, "Fresh Doc")
        let next = await cache.vm(for: ref)
        XCTAssertTrue(next === vm)
    }

    // MARK: Fix round 1

    private func newRef() -> DocumentRef { DocumentRef(kind: "docs", id: "fix-\(UUID().uuidString)", name: "Fix Doc") }

    func testClosingEditorWithoutSendingReleasesTheDraft() async {
        let ref = newRef()
        let vm = await cache.vm(for: ref)
        let editor = FakeEditorHost(documentRef: ref)
        vm.attach(editor)
        defer { withExtendedLifetime(editor) {} }
        XCTAssertTrue(cache.hasDraft(for: ref))
        vm.detach()
        XCTAssertFalse(cache.hasDraft(for: ref))
    }

    func testMemoryWarningDropsUnattachedDraftsOnly() async {
        let free = newRef(), held = newRef()
        let freeVM = await cache.vm(for: free)
        let heldVM = await cache.vm(for: held)
        let heldHost = FakeEditorHost(documentRef: held)
        heldVM.attach(heldHost)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertFalse(cache.hasDraft(for: free))
        XCTAssertTrue(cache.hasDraft(for: held))
        _ = freeVM
        heldVM.detach()
    }

    func testHostReleasedWithoutDetachIsNoLongerOnScreen() {
        var released: FakeEditorHost? = FakeEditorHost()
        h.vm.attach(released!)
        XCTAssertTrue(AIChatViewModel.isOnScreen(h.sid))
        released = nil
        // The host is weak, so the registration clears itself: no sync point needed.
        XCTAssertFalse(AIChatViewModel.isOnScreen(h.sid))
    }

    func testRemovingTheCachedVMWhileAttachedClearsOnScreen() {
        let (vm, _) = cache.getOrCreate(for: h.sid)
        vm.attach(host)
        cache.remove(sessionId: h.sid)
        XCTAssertFalse(AIChatViewModel.isOnScreen(h.sid))
        XCTAssertFalse(vm.isEmbedded)
    }

    func testCachedDraftIsFoundByDocumentBeforeAnyRowLookupCanSeeIt() async {
        // A lookup that began before the first send read "no row"; the
        // in-memory map must still return the VM that has since been cached.
        let ref = newRef(), sid = "mem-\(UUID().uuidString)"
        let vm = AIChatViewModel()
        vm.documentRef = ref
        cache.cacheDraft(vm, sessionId: sid)
        defer { cache.remove(sessionId: sid) }
        let found = await cache.vm(for: ref)
        XCTAssertTrue(found === vm)
    }

    func testAttachedDraftIsNotSplitWhenARowAppears() async {
        let ref = newRef()
        let draft = await cache.vm(for: ref)
        let draftHost = FakeEditorHost(documentRef: ref)
        draft.attach(draftHost)
        defer { withExtendedLifetime(draftHost) {} }
        let other = await h.fx.makeSession()
        await ChatStore.shared.setSessionDocumentRef(ref, for: other)
        defer { draft.detach() }
        let found = await cache.vm(for: ref)
        XCTAssertTrue(found === draft)
    }
}
