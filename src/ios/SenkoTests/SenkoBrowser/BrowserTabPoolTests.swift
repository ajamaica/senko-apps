import WebKit
import XCTest
@testable import Senko

/// The clean-room tab pool (B3): the serial gate, tab-state storage, single
/// rebuilds on identity changes (R7), the reuse note and the liveness probe.
@MainActor
final class BrowserTabPoolTests: XCTestCase {
    private var pools: [BrowserTabPool] = []
    private var files: [URL] = []
    private var defaults: SyncDefaultsSnapshot!

    override func setUp() {
        defaults = SyncDefaultsSnapshot(keys: [BrowserTabPool.profileKey, BrowserTabPool.customUserAgentKey,
                                               BrowserTabPool.viewportWidthKey, BrowserTabPool.viewportHeightKey])
        defaults.clear()
    }

    override func tearDown() async throws {
        for p in pools { for t in p.tabs { _ = p.closeTab(id: t.id) } }
        pools = []
        for f in files { try? FileManager.default.removeItem(at: f) }
        BrowserTabPool.actionDeadTimeoutOverride = nil
        defaults.restore()
    }

    private func pool() -> BrowserTabPool {
        let p = BrowserTabPool()
        // These cover routing, not the confirmations (BrowserActionGuardTests): execute_js is allowed at once.
        p.confirmer = FakeBrowserConfirmer(.allowed)
        p.scriptPermission = { _ in .allowed }
        pools.append(p)
        return p
    }

    // MARK: - Serial gate

    /// A caller that gives up waiting does not let the next caller run beside
    /// the stuck action: the queue stays ordered behind it.
    func testTimedOutWaiterKeepsTheQueueOrdered() async throws {
        let gate = BrowserSerialGate()
        guard case .acquired(let first) = await gate.enter(7, waitingUpTo: 5) else { return XCTFail("first runs at once") }
        guard case .timedOut = await gate.enter(7, waitingUpTo: 0.2) else { return XCTFail("second times out") }
        var thirdRan = false
        let third = Task { @MainActor () -> BrowserSerialLink? in
            guard case .acquired(let link) = await gate.enter(7, waitingUpTo: 5) else { return nil }
            thirdRan = true
            return link
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(thirdRan, "still behind the stuck first action")
        gate.release(first, tabId: 7)
        let link = await third.value
        XCTAssertTrue(thirdRan)
        if let link { gate.release(link, tabId: 7) }
        gate.release(first, tabId: 7)   // idempotent
        guard case .acquired(let again) = await gate.enter(7, waitingUpTo: 0.2) else { return XCTFail("queue drained") }
        gate.release(again, tabId: 7)
    }

    func testOtherTabsAreNotSerialisedTogether() async {
        let gate = BrowserSerialGate()
        guard case .acquired(let a) = await gate.enter(1, waitingUpTo: 1) else { return XCTFail() }
        guard case .acquired(let b) = await gate.enter(2, waitingUpTo: 0.1) else { return XCTFail("tab 2 is independent") }
        gate.release(a, tabId: 1)
        gate.release(b, tabId: 2)
    }

    // MARK: - Tab state storage

    func testTabStateFileNamesAreContained() {
        XCTAssertNil(BrowserTabStore.fileURL(for: "../escape"))
        XCTAssertNil(BrowserTabStore.fileURL(for: "a/b"))
        XCTAssertNil(BrowserTabStore.fileURL(for: ""))
        XCTAssertNil(BrowserTabStore.fileURL(for: ".hidden"))
        XCTAssertEqual(BrowserTabStore.fileURL(for: "abc-123")?.lastPathComponent, "abc-123.json")
    }

    func testTabStateRoundTripAndEmptyDeletes() throws {
        let sid = "b3-\(UUID().uuidString)"
        let url = try XCTUnwrap(BrowserTabStore.fileURL(for: sid))
        files.append(url)
        let state = BrowserTabState(tabURLs: ["1": "https://a.chartest/"], selectedTabId: 1,
                                    sessionViewportWidth: 800, sessionViewportHeight: 600)
        BrowserTabStore.save(state, for: sid)
        XCTAssertEqual(BrowserTabStore.load(sid), state)
        BrowserTabStore.save(BrowserTabState(tabURLs: [:], selectedTabId: 0), for: sid)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(BrowserTabStore.load(sid), "unreadable state is ignored")
    }

    func testRestoredViewportIsClamped() throws {
        let sid = "b3-\(UUID().uuidString)"
        files.append(try XCTUnwrap(BrowserTabStore.fileURL(for: sid)))
        BrowserTabStore.save(BrowserTabState(tabURLs: [:], selectedTabId: 0, sessionViewportWidth: 10_000_000,
                                             sessionViewportHeight: 500), for: sid)
        let p = pool()
        p.sessionId = sid
        XCTAssertEqual(p.resolvedViewportSize(), CGSize(width: BrowserInputField.maxViewportSide, height: 500))
    }

    /// Self-review fix: a pool moved to another session does not carry the
    /// old session's saved URLs or viewport into the new session's file.
    func testSessionSwitchDropsPreviousSessionState() throws {
        let a = "b3a-\(UUID().uuidString)", b = "b3b-\(UUID().uuidString)"
        files.append(try XCTUnwrap(BrowserTabStore.fileURL(for: a)))
        files.append(try XCTUnwrap(BrowserTabStore.fileURL(for: b)))
        BrowserTabStore.save(BrowserTabState(tabURLs: ["2": "https://secret.chartest/"], selectedTabId: 0,
                                             sessionViewportWidth: 800, sessionViewportHeight: 600), for: a)
        let p = pool()
        p.sessionId = a
        XCTAssertEqual(p.resolvedViewportSize(), CGSize(width: 800, height: 600))
        p.sessionId = b
        XCTAssertEqual(p.resolvedViewportSize(), CGSize(width: 390, height: 844))
        _ = p.newTab(url: nil, forAgent: false)
        p.persist()
        XCTAssertNil(BrowserTabStore.load(b), "nothing of session a is written for b")
    }

    // MARK: - R7: one rebuild per tab

    func testIdentitySwitchRebuildsEachTabOnce() {
        let p = pool()
        _ = p.newTab(url: nil, forAgent: false)
        _ = p.newTab(url: nil, forAgent: false)
        var changes = 0
        let subs = p.tabs.map { $0.manager.$webView.dropFirst().sink { _ in changes += 1 } }
        p.setUserAgentProfile(.desktopSafari, persist: false)
        XCTAssertEqual(changes, 2, "one rebuild (and reload) per tab")
        XCTAssertTrue(p.tabs.allSatisfy { $0.manager.webView.customUserAgent == UserAgentProfile.desktopUserAgent })
        XCTAssertTrue(p.tabs.allSatisfy { $0.manager.webView.frame.size == CGSize(width: 1280, height: 800) })
        withExtendedLifetime(subs) {}
    }

    // MARK: - Reuse note

    func testImplicitNavigateOnAnotherPageGetsReuseNote() async throws {
        let name = "b3-\(UUID().uuidString).html"
        try FileManager.default.createDirectory(at: SenkoPaths.shared, withIntermediateDirectories: true)
        let file = SenkoPaths.shared.appendingPathComponent(name)
        try Data("<title>B3</title><body>b3</body>".utf8).write(to: file)
        files.append(file)

        let p = pool()
        _ = p.newTab(url: nil, forAgent: false)
        let m = p.tabs[0].manager
        m.webView.loadHTMLString("<body>old</body>", baseURL: URL(string: "https://old.chartest/page"))
        for _ in 0..<100 where m.currentURL != "https://old.chartest/page" {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let r = try await p.execute(action: XCTUnwrap(BrowserActionInput.parse(
            from: "{\"action\":\"navigate\",\"url\":\"senko://shared/\(name)\"}")))
        XCTAssertTrue(r.success, r.text)
        XCTAssertTrue(r.text.hasPrefix("[Note] Reused existing tab 0, which was showing https://old.chartest/page."), r.text)
        XCTAssertTrue(r.text.hasSuffix("\n  tab_id: 0"), r.text)
        XCTAssertEqual(r.tabId, 0)
    }

    /// Review fix: only equivalent spellings count as the same page.
    func testSameAddressKeepsPathQueryAndCase() {
        XCTAssertTrue(BrowserTabPool.sameAddress("https://example.com/", "HTTPS://EXAMPLE.com"))
        XCTAssertTrue(BrowserTabPool.sameAddress("https://example.com/a", "example.com/a"))
        XCTAssertTrue(BrowserTabPool.sameAddress("https://example.com/a", "https://example.com:443/a"))
        XCTAssertTrue(BrowserTabPool.sameAddress("http://example.com/", "http://example.com:80"))
        XCTAssertFalse(BrowserTabPool.sameAddress("https://example.com/a/", "https://example.com/a"), "trailing slash is a different path")
        XCTAssertFalse(BrowserTabPool.sameAddress("https://example.com/Wiki", "https://example.com/wiki"), "path case matters")
        XCTAssertFalse(BrowserTabPool.sameAddress("https://example.com/?q=A", "https://example.com/?q=a"), "query case matters")
        XCTAssertFalse(BrowserTabPool.sameAddress("https://example.com/?page=1", "https://example.com/?page=2"))
        XCTAssertFalse(BrowserTabPool.sameAddress("https://example.com:8443/", "https://example.com/"))
        XCTAssertFalse(BrowserTabPool.sameAddress("https://example.com/", nil))
    }

    /// Review fix: a reuse note belongs to its navigate only. A navigate that
    /// fails does not leave it behind for a later action on that tab.
    func testFailedNavigateLeavesNoNoteForTheNextAction() async throws {
        let p = pool()
        _ = p.newTab(url: nil, forAgent: false)
        let m = p.tabs[0].manager
        m.webView.loadHTMLString("<body>old</body>", baseURL: URL(string: "https://old.chartest/page"))
        for _ in 0..<100 where m.currentURL != "https://old.chartest/page" {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let failed = try? await p.execute(action: XCTUnwrap(BrowserActionInput.parse(
            from: #"{"action":"navigate","url":"https://b3-review.invalid/"}"#)))
        XCTAssertNotEqual(failed?.success, true, "the navigate does not succeed")
        let next = try await p.execute(action: XCTUnwrap(BrowserActionInput.parse(
            from: #"{"action":"execute_js","script":"return 'x'","tab_id":0}"#)))
        XCTAssertFalse(next.text.contains("[Note]"), next.text)
        XCTAssertEqual(next.text, "x\n  tab_id: 0")
    }

    /// Review fix: the tab that replaces a hung one starts blank instead of
    /// reloading the hung page from its saved URL.
    func testDeadTabReplacementDoesNotRestoreTheHungPage() async throws {
        BrowserTabPool.actionDeadTimeoutOverride = 1
        let p = pool()
        p.savedURLs[0] = "https://hung.chartest/page"
        _ = p.acquireTab()
        XCTAssertEqual(p.tabs[0].manager.webView.url?.absoluteString, "https://hung.chartest/page", "restored at first")
        let r = try await p.execute(action: XCTUnwrap(BrowserActionInput.parse(
            from: #"{"action":"execute_js","script":"await new Promise(r => setTimeout(r, 4000)); return 1"}"#)))
        XCTAssertFalse(r.success)
        XCTAssertEqual(r.tabId, 0)
        XCTAssertNil(p.tabs[0].manager.webView.url, "the replacement is blank")
        XCTAssertNil(p.savedURLs[0])
        XCTAssertTrue(r.text.contains("retry on tab_id 0"), r.text)
    }

    // MARK: - Registry

    func testLivenessProbeAndSnapshots() {
        let reg = BrowserTabPoolRegistry.shared
        XCTAssertNil(BrowserResourceMonitor.shared.livenessProbe?(9_999), "unknown tab id")
        let p = pool()
        p.sessionId = "b3abcdefghijk"
        _ = p.newTab(url: nil, forAgent: false)
        let id = p.tabs[0].id
        XCTAssertEqual(BrowserResourceMonitor.shared.livenessProbe?(id)?.looksBlank, true)
        let snap = reg.allTabSnapshots().first { $0.sessionId == "b3abcdef" }
        XCTAssertEqual(snap?.tabId, id)
        XCTAssertEqual(snap?.inUse, false)
        p.sessionId = nil
    }

    func testClosingTheSelectedTabMovesSelection() {
        let p = pool()
        _ = p.newTab(url: nil, forAgent: false)
        _ = p.newTab(url: nil, forAgent: false)
        XCTAssertEqual(p.selectedTabId, 1)
        XCTAssertTrue(p.activeManager === p.tabs[1].manager)
        _ = p.closeTab(id: 1)
        XCTAssertEqual(p.selectedTabId, 0)
        XCTAssertTrue(p.activeManager === p.tabs[0].manager)
        XCTAssertNil(p.closeWebView(WKWebView()), "an unknown web view closes nothing")
    }
}
