import WebKit
import XCTest
@testable import Senko

/// A link to another app (a wallet) opens it only for a person's own tap: never for a script, a frame or a
/// tab the browser tool is working in.
@MainActor
final class BrowserOutsideLinkPolicyTests: SenkoChatPageFixture {
    private var opened: [URL] = []
    private var savedOpen: ((URL) -> Void)?

    override func setUp() async throws {
        try await super.setUp()
        savedOpen = BrowserUseManager.systemOpen
        BrowserUseManager.systemOpen = { [weak self] in self?.opened.append($0) }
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
        XCTAssertTrue(manager.taps.isRecent)
        manager.setUserAgent(profile: .desktopSafari)
        XCTAssertFalse(manager.taps.isRecent)
    }

    /// A manager nobody wired counts as driven by the tool, and a pool's tab follows its `inUse`.
    func testATabTheToolIsWorkingInOpensNothing() async throws {
        XCTAssertTrue(BrowserUseManager().isAgentDriving())
        let pool = BrowserTabPool()
        let tab = pool.createTab(inUse: true, restore: false)
        let release = try await showLink(in: tab.manager)
        defer { release() }
        tap(tab.manager)
        try await follow(in: tab.manager)
        XCTAssertEqual(opened, [])

        pool.releaseAllTabs()
        tap(tab.manager)
        try await follow(in: tab.manager)
        XCTAssertEqual(opened.map(\.absoluteString), ["alipays://x"])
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
    }

    // MARK: Helpers

    private func showLink(in manager: BrowserUseManager) async throws -> () -> Void {
        let release = try await host(manager.webView)
        manager.webView.loadHTMLString("""
            <html><body><script>window.clicks = 0</script>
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
