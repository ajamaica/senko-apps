import WebKit
import XCTest
@testable import Senko

/// A link to another app (a wallet) opens it only for a person's own tap: never for a script, a frame or a
/// tab the browser tool is working in.
@MainActor
final class BrowserOutsideLinkPolicyTests: SenkoChatPageFixture {
    private var opened: [URL] = []
    /// What the system answers to the next open.
    private var appIsInstalled = true
    private var savedOpen: ((URL, @escaping @MainActor @Sendable (Bool) -> Void) -> Void)?

    override func setUp() async throws {
        try await super.setUp()
        savedOpen = BrowserUseManager.systemOpen
        BrowserUseManager.systemOpen = { [weak self] url, done in
            self?.opened.append(url)
            done(self?.appIsInstalled ?? true)
        }
    }

    override func tearDown() async throws {
        if let savedOpen { BrowserUseManager.systemOpen = savedOpen }
        try await super.tearDown()
    }

    func testOpensAppOnlyForAPersonsTapOnAnAppScheme() {
        func opens(_ scheme: String, main: Bool = true, tap: Bool = true, agent: Bool = false) -> Bool {
            BrowserOutsideLinkPolicy.opensApp(scheme: scheme, isMainFrame: main, recentTap: tap, agentDriving: agent)
        }
        XCTAssertTrue(opens("alipays"))
        XCTAssertTrue(opens("ALIPAYS"))
        XCTAssertFalse(opens("alipays", tap: false))
        XCTAssertFalse(opens("alipays", agent: true))
        XCTAssertFalse(opens("alipays", main: false))
        for scheme in ["http", "https", "about", "blob", "senko", "file", "javascript", "data", ""] {
            XCTAssertFalse(opens(scheme), scheme)
        }
    }

    func testTheAppsOwnSchemesNeverOpen() {
        XCTAssertFalse(PreviewNavigationPolicy.ownSchemes.isEmpty)
        for scheme in PreviewNavigationPolicy.ownSchemes.flatMap({ [$0, $0.uppercased()] }) {
            XCTAssertFalse(BrowserOutsideLinkPolicy.opensApp(scheme: scheme, isMainFrame: true, recentTap: true,
                                                             agentDriving: false), scheme)
        }
    }

    func testTheToolDrivesATabWhileItWorksAndUntilThePersonTouchesIt() {
        let end = Date(timeIntervalSinceReferenceDate: 1_000)
        func driving(running: Bool = false, ended: Date? = end, touched: TimeInterval? = nil, after: TimeInterval) -> Bool {
            BrowserOutsideLinkPolicy.agentDriving(running: running, lastEnded: ended,
                                                  lastTouch: touched.map { end.addingTimeInterval($0) },
                                                  grace: BrowserTabPool.postActionGraceSeconds,
                                                  now: end.addingTimeInterval(after))
        }
        XCTAssertTrue(driving(running: true, touched: 0.5, after: 1), "running, even with a touch")
        XCTAssertTrue(driving(running: true, ended: nil, touched: 0.5, after: 1), "the first action")
        XCTAssertTrue(driving(after: 1))
        XCTAssertTrue(driving(touched: -1, after: 1), "a touch from before the action ended")
        XCTAssertFalse(driving(touched: 0.5, after: 1), "the person's first touch takes over")
        XCTAssertFalse(driving(after: 16))
        XCTAssertFalse(driving(ended: nil, after: 1), "never acted")
    }

    func testATapCountsForFiveSecondsInTheBrowserAndOneInAPreview() throws {
        let taps = UserTapTracker()
        XCTAssertFalse(taps.isRecent(within: BrowserOutsideLinkPolicy.tapWindow))
        taps.perform(NSSelectorFromString("tapped"))
        let tap = try XCTUnwrap(taps.lastTap)
        XCTAssertTrue(taps.isRecent(within: BrowserOutsideLinkPolicy.tapWindow, now: tap.addingTimeInterval(4)))
        XCTAssertFalse(taps.isRecent(within: BrowserOutsideLinkPolicy.tapWindow, now: tap.addingTimeInterval(6)))
        XCTAssertFalse(taps.isRecent(within: BrowserOutsideLinkPolicy.tapWindow, now: tap.addingTimeInterval(-1)),
                       "the device clock moved back")
        XCTAssertEqual(UserTapTracker.window, 1)
    }

    func testAPersonsTapOpensTheWalletAndLeavesAWaitingNavigateAlone() async throws {
        let manager = BrowserUseManager()
        manager.isAgentDriving = { false }
        let release = try await showLink(in: manager)
        defer { release() }
        let waiting = BrowserOnce<BrowserUseManager.NavigationOutcome>()
        manager.pendingNavigation = waiting
        tap(manager)
        try await follow(in: manager)
        XCTAssertEqual(opened.map(\.absoluteString), ["alipays://x"])
        XCTAssertTrue(manager.pendingNavigation === waiting, "the page did not fail to load")
        XCTAssertFalse(manager.isLoading)
        XCTAssertNil(manager.loadError)
        manager.resolvePendingNavigation(.finished)
    }

    func testAScriptWithoutATapOpensNothing() async throws {
        let manager = BrowserUseManager()
        manager.isAgentDriving = { false }
        let release = try await showLink(in: manager)
        defer { release() }
        try await follow(in: manager)
        XCTAssertEqual(opened, [])
    }

    func testATapOnTheOldWebViewDoesNotCountAfterARebuild() async throws {
        let manager = BrowserUseManager()
        manager.isAgentDriving = { false }
        tap(manager)
        XCTAssertNotNil(manager.taps.lastTap)
        manager.setUserAgent(profile: .desktopSafari)
        XCTAssertNil(manager.taps.lastTap)
    }

    /// No app for the scheme: the person sees the browser's error, and leaving it goes back to the page they were on.
    func testALinkNoAppOpensShowsTheErrorAndKeepsThePage() async throws {
        appIsInstalled = false
        let manager = BrowserUseManager()
        manager.isAgentDriving = { false }
        let release = try await showLink(in: manager)
        defer { release() }
        let waiting = BrowserOnce<BrowserUseManager.NavigationOutcome>()
        manager.pendingNavigation = waiting
        tap(manager)
        try await follow(in: manager)
        XCTAssertEqual(opened.map(\.absoluteString), ["alipays://x"])
        XCTAssertEqual(manager.loadError?.failedURL?.absoluteString, "alipays://x")
        XCTAssertTrue(waiting.isFinished, "a waiting navigate fails as for any unsupported address")
        XCTAssertNil(manager.pendingNavigation)

        manager.retryFailedLoad()
        XCTAssertNil(manager.loadError)
        let clicks = await value(manager.webView, "String(window.clicks)") { $0 == "1" }
        XCTAssertEqual(clicks, "1", "the page was not reloaded")
    }

    /// A manager nobody wired counts as driven by the tool; in a pool's tab the person's touch after the tool's last
    /// action is enough, with the tab still marked in use.
    func testTheFirstTouchAfterTheToolsActionTakesOver() async throws {
        XCTAssertTrue(BrowserUseManager().isAgentDriving())
        let pool = BrowserTabPool()
        let tab = pool.createTab(inUse: true, restore: false)
        let release = try await showLink(in: tab.manager)
        defer { release() }
        XCTAssertTrue(tab.manager.isAgentDriving(), "the tool just opened it")

        let end = tab.manager.beginAgentAction()
        tap(tab.manager)
        try await follow(in: tab.manager)
        end()
        try await follow(in: tab.manager)
        XCTAssertEqual(opened, [], "a touch from before the action ended does not count")

        tap(tab.manager)
        try await follow(in: tab.manager)
        XCTAssertEqual(opened.map(\.absoluteString), ["alipays://x"])
        XCTAssertEqual(pool.tab(tab.id)?.inUse, true)
    }

    /// The tool's own click takes the tab, even right after a person touched the page.
    func testTheToolsClickOpensNothing() async throws {
        let pool = BrowserTabPool()
        pool.confirmer = FakeBrowserConfirmer(.allowed)
        let tab = pool.createTab(inUse: false, restore: false)
        let release = try await showLink(in: tab.manager)
        defer { release() }
        tap(tab.manager)
        let click = try XCTUnwrap(BrowserActionInput.parse(from: ##"{"action":"click","selector":"#pay","tab_id":\##(tab.id)}"##))
        let result = try await pool.execute(action: click)
        XCTAssertTrue(result.success, result.text)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(opened, [])
        let clicks = await value(tab.manager.webView, "String(window.clicks)") { $0 == "1" }
        XCTAssertEqual(clicks, "1", "the click reached the link")

        try await follow(in: tab.manager)
        XCTAssertEqual(opened, [], "nor does a script the action left behind")
        tap(tab.manager)
        try await follow(in: tab.manager)
        XCTAssertEqual(opened.map(\.absoluteString), ["alipays://x"], "the person's touch takes over at once")
    }

    // MARK: Ask Senko's tool

    /// `senko_browser` works on the tab the person sees, so they may just have touched it.
    func testAnAddressAskSenkoOpensOpensNoApp() async throws {
        let (pool, manager, ask, ui) = askSenko()
        defer { ask.release(); _ = ui }
        let release = try await showLink(in: manager)
        defer { release() }
        tap(manager)
        // A documentation address (RFC 5737): it never answers, so the page stays for the scripted link.
        let result = await ask.handle(name: BrowserAsk.toolName,
                                      argumentsJSON: #"{"action":"open","url_or_query":"http://192.0.2.1/"}"#)
        XCTAssertTrue(result.success, result.text)
        try await follow(in: manager)
        XCTAssertEqual(opened, [])
        XCTAssertTrue(pool.activeManager === manager)
    }

    func testAFormAskSenkoFillsOpensNoApp() async throws {
        let (pool, manager, ask, ui) = askSenko()
        defer { ask.release(); _ = (pool, ui) }
        let release = try await showLink(in: manager)
        defer { release() }
        tap(manager)
        let result = await ask.handle(name: BrowserAsk.toolName, argumentsJSON:
            #"{"action":"fill_form","fields":[{"field":"Email","value":"a@b.example"}]}"#)
        XCTAssertTrue(result.success, result.text)
        try await Task.sleep(for: .milliseconds(500))
        let changes = await value(manager.webView, "String(window.changes)") { $0 != "0" }
        XCTAssertNotEqual(changes, "0", "the page's handler ran and tried the link")
        XCTAssertEqual(opened, [])
    }

    func testAskSenkosPageActionsCountAsDrivingAndItsListsDoNot() async throws {
        let (pool, _, ask, ui) = askSenko()
        defer { ask.release(); _ = ui; for tab in pool.tabs { _ = pool.closeTab(id: tab.id) } }
        func drives(_ json: String) async throws -> Bool {
            let before = try XCTUnwrap(pool.activeManager)
            tap(before)
            XCTAssertFalse(before.isAgentDriving(), json)
            _ = await ask.handle(name: BrowserAsk.toolName, argumentsJSON: json)
            return try XCTUnwrap(pool.activeManager).isAgentDriving()
        }
        for json in [#"{"action":"reload"}"#, #"{"action":"stop"}"#, #"{"action":"back"}"#, #"{"action":"forward"}"#,
                     #"{"action":"zoom","percent":100}"#, #"{"action":"find","text":"x"}"#, #"{"action":"new_tab"}"#,
                     #"{"action":"switch_tab","id":0}"#, #"{"action":"close_tab"}"#] {
            let drove = try await drives(json)
            XCTAssertTrue(drove, json)
        }
        for json in [#"{"action":"list_tabs"}"#, #"{"action":"list_favorites"}"#,
                     #"{"action":"search_history","query":"x"}"#] {
            let drove = try await drives(json)
            XCTAssertFalse(drove, json)
        }
    }

    // MARK: A tab replaced while an action waits for it

    /// Tab ids are reused: the action was meant for the page that is gone, and only that tab was marked.
    func testAWaitingActionDoesNotRunOnTheTabThatReplacedItsOwn() async throws {
        let pool = BrowserTabPool()
        pool.confirmer = FakeBrowserConfirmer(.allowed)
        let old = pool.createTab(id: 0, inUse: false, restore: false).manager
        guard case .acquired(let link) = await pool.serialGate.enter(0, waitingUpTo: 1) else { return XCTFail("gate") }
        let click = try XCTUnwrap(BrowserActionInput.parse(from: ##"{"action":"click","selector":"#pay","tab_id":0}"##))
        let waiting = Task { try await pool.execute(action: click) }
        while old.agentWork.running == 0 { await Task.yield() }
        _ = pool.closeTab(id: 0)
        let fresh = pool.createTab(id: 0, inUse: false, restore: false).manager
        let release = try await showLink(in: fresh)
        defer { release() }
        tap(fresh)
        pool.serialGate.release(link, tabId: 0)
        let result = try await waiting.value
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.text.contains("was closed"), result.text)
        let clicks = await value(fresh.webView, "String(window.clicks)") { $0 == "0" }
        XCTAssertEqual(clicks, "0")
        XCTAssertEqual(opened, [])
    }

    func testAWaitingFormFillDoesNotRunOnTheTabThatReplacedItsOwn() async throws {
        let (pool, old, ask, ui) = askSenko()
        defer { ask.release(); _ = ui }
        guard case .acquired(let link) = await pool.serialGate.enter(0, waitingUpTo: 1) else { return XCTFail("gate") }
        let waiting = Task {
            await ask.handle(name: BrowserAsk.toolName, argumentsJSON:
                #"{"action":"fill_form","fields":[{"field":"Email","value":"a@b.example"}]}"#)
        }
        try await Task.sleep(for: .milliseconds(200))
        _ = pool.closeTab(id: 0)
        let fresh = pool.createTab(id: 0, inUse: false, restore: false).manager
        XCTAssertFalse(fresh === old)
        let release = try await showLink(in: fresh)
        defer { release() }
        tap(fresh)
        pool.serialGate.release(link, tabId: 0)
        let result = await waiting.value
        XCTAssertFalse(result.success, result.text)
        let changes = await value(fresh.webView, "String(window.changes)") { $0 == "0" }
        XCTAssertEqual(changes, "0")
        XCTAssertEqual(opened, [])
    }

    // MARK: Helpers

    /// Ask Senko's tool on a pool with one tab (0). The host holds the pool and `ui` weakly: the test keeps them.
    private func askSenko() -> (BrowserTabPool, BrowserUseManager, BrowserEditorHost, FakeBrowserHostUI) {
        let pool = BrowserTabPool()
        pool.confirmer = FakeBrowserConfirmer(.allowed)
        let manager = pool.createTab(id: 0, inUse: false, restore: false).manager
        let ui = FakeBrowserHostUI()
        return (pool, manager, BrowserEditorHost(pool: pool, ui: ui), ui)
    }

    private func showLink(in manager: BrowserUseManager) async throws -> () -> Void {
        let release = try await host(manager.webView)
        manager.webView.loadHTMLString("""
            <html><body><script>window.clicks = 0; window.changes = 0</script>
            <label for="email">Email</label>
            <input id="email" name="email" onchange="window.changes++; location.href = 'alipays://form'">
            <a id="pay" href="alipays://x" onclick="window.clicks++">Pay</a></body></html>
            """, baseURL: URL(string: "https://shop.example/")!)
        let ready = await value(manager.webView, "document.getElementById('pay') ? document.readyState : ''") { $0 == "complete" }
        XCTAssertEqual(ready, "complete")
        return release
    }

    /// What the tap recogniser reports when a touch ends on the web view.
    private func tap(_ manager: BrowserUseManager) {
        manager.taps.perform(NSSelectorFromString("tapped"))
    }

    private func follow(in manager: BrowserUseManager) async throws {
        _ = try await manager.webView.evaluateJavaScript("document.getElementById('pay').click(); true")
        try await Task.sleep(for: .milliseconds(500))
    }
}
