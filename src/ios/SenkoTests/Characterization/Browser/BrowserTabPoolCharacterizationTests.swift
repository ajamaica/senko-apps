import WebKit
import XCTest
@testable import Senko

/// Tab pool routing, tab texts, the dead-action ceiling, the cross-pool
/// registry and per-session persistence (browser-automation spec §5;
/// scenarios 14, 15). No network: pages are local HTML loaded into a tab's
/// web view; navigation-dependent paths are noted as gaps.
@MainActor
final class BrowserTabPoolCharacterizationTests: XCTestCase {
    private var pools: [BrowserTabPool] = []
    private var sessionIds: [String] = []
    private var defaults: SyncDefaultsSnapshot!

    override func setUp() {
        defaults = SyncDefaultsSnapshot(keys: ["BrowserUserAgentProfile", "BrowserCustomUserAgentString",
                                               "BrowserCustomViewportWidth", "BrowserCustomViewportHeight"])
        defaults.clear()
    }

    override func tearDown() async throws {
        for p in pools { for t in p.tabs { _ = p.closeTab(id: t.id) } }
        pools = []
        for s in sessionIds { BrowserTabPool.deletePersistedData(for: s) }
        BrowserTabPool.actionDeadTimeoutOverride = nil
        defaults.restore()
    }

    private func pool(session: Bool = false) -> BrowserTabPool {
        let p = BrowserTabPool()
        // These cover routing, not the confirmations (BrowserActionGuardTests): execute_js is allowed at once.
        p.confirmer = FakeBrowserConfirmer(.allowed)
        p.scriptPermission = { _ in .allowed }
        if session {
            let sid = "char-pool-\(UUID().uuidString)"
            sessionIds.append(sid)
            p.sessionId = sid
        }
        pools.append(p)
        return p
    }

    private func run(_ p: BrowserTabPool, _ json: String, singleTab: Bool = false) async throws -> BrowserActionResult {
        try await p.execute(action: XCTUnwrap(BrowserActionInput.parse(from: json)), singleTab: singleTab)
    }

    private func load(_ m: BrowserUseManager, _ html: String, base: String = "https://fixture.senko.test/page.html") async throws {
        m.webView.loadHTMLString(html, baseURL: URL(string: base))
        for _ in 0..<200 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if !m.isLoading, m.currentURL == base { return }
        }
        XCTFail("fixture did not finish loading")
    }

    private func tabsFile(_ sid: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat/browser_tabs/\(sid).json")
    }

    // MARK: - Constants

    func testLimits() {
        XCTAssertEqual(BrowserTabPool.maxTabs, 3)
        XCTAssertEqual(BrowserTabPool.idleTimeout, 900)
        XCTAssertEqual(BrowserTabPool.postActionGraceSeconds, 15)
        XCTAssertEqual(BrowserTabPool.actionDeadTimeout, 300)
        XCTAssertEqual(BrowserTabPoolRegistry.globalTabCap, 8)
    }

    // MARK: - Tab texts

    func testNewListCloseTexts() async throws {
        let p = pool()
        var r = p.newTab(url: nil, forAgent: false)
        XCTAssertEqual(r.text, "Opened new tab 0. You now have 1 tab(s). Use tab_id: 0 to target this tab.")
        XCTAssertEqual(r.tabId, 0)
        r = try await run(p, #"{"action":"new_tab","url":"  https://example.invalid/x  "}"#)
        XCTAssertEqual(r.text, "Opened new tab 1 at https://example.invalid/x. You now have 2 tab(s). Use tab_id: 1 to target this tab.")
        XCTAssertTrue(p.tabs[1].inUse, "agent new_tab marks the tab in use")
        XCTAssertFalse(p.tabs[0].inUse, "a manual tab never takes the agent lock")
        _ = p.newTab(url: nil, forAgent: false)
        r = p.newTab(url: nil)
        XCTAssertEqual(r.text, "Error: Maximum of 3 tabs reached. Close a tab first with close_tab.")
        XCTAssertFalse(r.success)

        p.tabs[0].manager.stopLoading()
        try await load(p.tabs[0].manager, "<body>z</body>")
        r = try await run(p, #"{"action":"list_tabs"}"#)
        XCTAssertEqual(r.text, """
        Open tabs:
          Tab 0: (untitled) — https://fixture.senko.test/page.html
          Tab 1: (untitled) — (blank)
          Tab 2: (untitled) — (blank) *
        """)

        r = try await run(p, #"{"action":"close_tab","tab_id":9}"#)
        XCTAssertEqual(r.text, "Error: No tab with id 9")
        r = try await run(p, #"{"action":"close_tab"}"#)
        XCTAssertEqual(r.text, "Closed tab 2. 2 tab(s) remaining.")
        XCTAssertEqual(p.selectedTabId, 0, "selection moves to the first remaining tab")
        r = p.newTab(url: nil, forAgent: false)
        XCTAssertEqual(r.tabId, 2, "new ids are max + 1")
    }

    func testEmptyPoolListsNoTabs() async throws {
        let r = try await run(pool(), #"{"action":"list_tabs"}"#)
        XCTAssertEqual(r.text, "No tabs open.")
    }

    // MARK: - Routing and stamping

    func testReadActionCreatesDefaultTabAndStampsTabId() async throws {
        let p = pool()
        let r = try await run(p, #"{"action":"execute_js","script":"return 'ok'"}"#)
        XCTAssertEqual(r.text, "ok\n  tab_id: 0")
        XCTAssertEqual(r.tabId, 0)
        XCTAssertEqual(p.tabs.map(\.id), [0])
        XCTAssertTrue(p.tabs[0].inUse, "grace keeps the tab in use after the action")
        XCTAssertTrue(p.isAgentBrowsing)

        let again = try await run(p, #"{"action":"execute_js","script":"return 'x tab_id: 7'"}"#)
        XCTAssertEqual(again.text, "x tab_id: 7", "no second stamp when the text already has tab_id:")
        XCTAssertEqual(again.tabId, 0)
        XCTAssertEqual(p.tabs.count, 1, "read actions never fan out")

        p.releaseAllTabs()
        XCTAssertFalse(p.isAgentBrowsing)
    }

    func testExplicitTabAndUnknownTab() async throws {
        let p = pool()
        _ = p.newTab(url: nil, forAgent: false)
        _ = p.newTab(url: nil, forAgent: false)
        var r = try await run(p, #"{"action":"execute_js","script":"return 1","tab_id":0}"#)
        XCTAssertEqual(r.tabId, 0)
        XCTAssertEqual(p.selectedTabId, 0, "the target becomes selected")
        r = try await run(p, #"{"action":"execute_js","script":"return 1","tab_id":42}"#)
        XCTAssertEqual(r.tabId, 0, "an unknown tab id on a read action falls back to the selected tab")
    }

    func testErrorsAreStampedToo() async throws {
        let r = try await run(pool(), #"{"action":"execute_js","script":""}"#)
        XCTAssertEqual(r.text, "Error: execute_js requires 'script'\n  tab_id: 0")
        XCTAssertFalse(r.success)
    }

    func testTwoConcurrentImplicitNavigatesFanOut() async throws {
        let p = pool()
        _ = p.acquireTab()  // tab 0 busy
        let inputs = [#"{"action":"navigate","url":"https://char-a.invalid/"}"#,
                      #"{"action":"navigate","url":"https://char-b.invalid/"}"#].compactMap(BrowserActionInput.parse(from:))
        let tasks = inputs.map { input in Task { @MainActor in try? await p.execute(action: input) } }
        for t in tasks { _ = await t.value }
        XCTAssertEqual(p.tabs.map(\.id).sorted(), [0, 1, 2], "each implicit navigate took a fresh tab")
        let c: BrowserActionResult? = try? await run(p, #"{"action":"navigate","url":"https://char-c.invalid/"}"#)
        _ = c
        XCTAssertEqual(p.tabs.count, 3, "at the cap an implicit navigate reuses the default tab")
    }

    // MARK: - Viewport and UA

    func testViewportTextsAndUserAgentText() async throws {
        let p = pool(session: true)
        var r = try await run(p, #"{"action":"set_viewport","viewport_width":0,"viewport_height":5}"#)
        XCTAssertEqual(r.text, "Error: set_viewport requires positive viewport_width and viewport_height, or reset=true")
        r = try await run(p, #"{"action":"set_viewport","viewport_width":800,"viewport_height":600}"#)
        XCTAssertEqual(r.text, "Viewport set to 800x600 for this session")
        XCTAssertEqual(p.resolvedViewportSize().width, 800)
        let json = try XCTUnwrap(CharJSON.object(Data(contentsOf: tabsFile(sessionIds[0]))))
        XCTAssertEqual(json["sessionViewportWidth"] as? Int, 800)
        XCTAssertEqual(json["sessionViewportHeight"] as? Int, 600)
        r = try await run(p, #"{"action":"set_user_agent","user_agent":"desktop_safari"}"#)
        XCTAssertEqual(r.text, "Switched to desktop_safari (800x600)", "R7 fixed: the session viewport in force")
        XCTAssertNil(UserDefaults.standard.object(forKey: "BrowserUserAgentProfile"), "agent UA switch is not persisted")
        r = try await run(p, #"{"action":"set_viewport","reset":true}"#)
        XCTAssertEqual(r.text, "Viewport reset to default (1280x800)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tabsFile(sessionIds[0]).path),
                       "no URLs and no override: the file is deleted")
    }

    /// R7 (fix): `set_user_agent` should report the viewport actually in force,
    /// not the profile's default, when a session viewport is set.
    func testSetUserAgentReportsResolvedViewport() async throws {
        let p = pool()
        _ = try await run(p, #"{"action":"set_viewport","viewport_width":800,"viewport_height":600}"#)
        let r = try await run(p, #"{"action":"set_user_agent","user_agent":"desktop_safari"}"#)
        XCTAssertEqual(r.text, "Switched to desktop_safari (800x600)")
    }

    func testPersistedSettings() {
        let p = pool()
        p.customUserAgentString = "Custom/1"
        p.setUserAgentProfile(.custom)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "BrowserUserAgentProfile"), "custom")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "BrowserCustomUserAgentString"), "Custom/1")
        XCTAssertEqual(p.resolvedUserAgentString(), "Custom/1")
        p.customUserAgentString = ""
        XCTAssertNil(p.resolvedUserAgentString())
        p.setGlobalViewport(width: -3, height: 700)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "BrowserCustomViewportWidth"), 0)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "BrowserCustomViewportHeight"), 700)
        XCTAssertEqual(p.resolvedViewportSize().width, 390, "a zero dimension means the profile default")
        p.setGlobalViewport(width: 1024, height: 700)
        let fresh = pool()
        XCTAssertEqual(fresh.userAgentProfile, .custom)
        XCTAssertEqual(fresh.resolvedViewportSize().width, 1024)
        XCTAssertEqual(fresh.resolvedViewportSize().height, 700)
    }

    // MARK: - Persistence (scenario 15)

    func testTabFileShapeAndLazyRestore() async throws {
        let p = pool(session: true)
        let sid = sessionIds[0]
        _ = try await run(p, #"{"action":"execute_js","script":"return 1"}"#)
        try await load(p.tabs[0].manager, "<body>x</body>")
        _ = try await run(p, #"{"action":"execute_js","script":"return 1"}"#)
        let data = try Data(contentsOf: tabsFile(sid))
        let json = try XCTUnwrap(CharJSON.object(data))
        XCTAssertEqual(json.keys.sorted(), ["selectedTabId", "tabURLs"])
        XCTAssertEqual(json["tabURLs"] as? [String: String], ["0": "https://fixture.senko.test/page.html"])
        XCTAssertEqual(json["selectedTabId"] as? Int, 0)

        // A new pool for the same session holds the URL until tab 0 exists.
        let q = BrowserTabPool()
        pools.append(q)
        q.sessionId = sid
        XCTAssertTrue(q.tabs.isEmpty)
        _ = q.acquireTab()
        XCTAssertEqual(q.tabs[0].manager.webView.url?.absoluteString, "https://fixture.senko.test/page.html",
                       "the saved URL is loaded when tab 0 is created")

        BrowserTabPool.deletePersistedData(for: sid)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tabsFile(sid).path))
    }

    func testExplicitCloseIsNotRestorable() async throws {
        let p = pool(session: true)
        _ = try await run(p, #"{"action":"execute_js","script":"return 1"}"#)
        try await load(p.tabs[0].manager, "<body>x</body>")
        _ = try await run(p, #"{"action":"execute_js","script":"return 1"}"#)
        _ = p.closeTab(id: 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tabsFile(sessionIds[0]).path))
    }

    // MARK: - Dead ceiling (override)

    func testDeadActionRebuildsTab() async throws {
        BrowserTabPool.actionDeadTimeoutOverride = 2
        let p = pool()
        _ = try await run(p, #"{"action":"execute_js","script":"return 1"}"#)
        try await load(p.tabs[0].manager, "<body>x</body>")
        let r = try await run(p, #"{"action":"execute_js","script":"await new Promise(r => setTimeout(r, 8000)); return 1"}"#)
        XCTAssertFalse(r.success)
        XCTAssertEqual(r.tabId, 0, "the dead tab is removed first, so the fresh tab reuses id max+1 = 0")
        XCTAssertEqual(r.pageURL, "https://fixture.senko.test/page.html")
        XCTAssertEqual(r.text, "Browser tab 0 became unresponsive: the 'execute_js' action ran for over 2s without completing while on https://fixture.senko.test/page.html — its web page most likely wedged (an infinite script, a never-completing navigation, or a background-suspended renderer). The tab could not be recovered and was closed. A fresh tab (id 0) has been opened for you. To continue, retry on tab_id 0 (e.g. navigate it to https://fixture.senko.test/page.html again, or take a different approach if that page keeps hanging).")
        XCTAssertEqual(p.tabs.map(\.id), [0])
        XCTAssertTrue(p.tabs[0].inUse)
    }

    // MARK: - Registry (scenario 14)

    func testRegistryEvictsIdleThenPreemptsBusy() async throws {
        let reg = BrowserTabPoolRegistry.shared
        try XCTSkipIf(reg.totalLiveTabs() != 0, "another pool in the process holds tabs")
        let a = pool(), b = pool(), c = pool()
        for _ in 0..<3 { _ = a.newTab(url: nil, forAgent: false) }
        for _ in 0..<3 { _ = b.newTab(url: nil, forAgent: false) }
        for _ in 0..<2 { _ = c.newTab(url: nil, forAgent: false) }
        XCTAssertEqual(reg.totalLiveTabs(), 8)

        // 9th: the longest-idle not-in-use tab in another pool goes (a's tab 0).
        _ = c.closeTab(id: 1)
        _ = c.newTab(url: nil, forAgent: false)
        XCTAssertEqual(reg.totalLiveTabs(), 8)
        _ = c.newTab(url: nil, forAgent: false)
        XCTAssertEqual(a.tabs.map(\.id), [1, 2])
        XCTAssertEqual(c.tabs.count, 3)
        XCTAssertEqual(reg.totalLiveTabs(), 8)

        // Everyone busy: preempt the longest-idle in-use tab elsewhere.
        for p in [a, b] { for i in p.tabs.indices { p.tabs[i].inUse = true } }
        _ = c.closeTab(id: c.tabs[0].id)
        _ = c.newTab(url: nil)               // back to 8, no victim needed
        for i in c.tabs.indices { c.tabs[i].inUse = true }
        let d = pool()
        let r = d.newTab(url: nil)
        XCTAssertTrue(r.success)
        XCTAssertEqual(reg.totalLiveTabs(), 8)
        XCTAssertEqual(a.tabs.map(\.id), [2], "a's tab 1 was preempted")
        var e = try await run(a, #"{"action":"execute_js","script":"return 1","tab_id":1}"#)
        XCTAssertEqual(e.text, "Error: Browser tab 1 was reclaimed under memory pressure (another session needed the slot). Please retry — the page URL has been saved and will be restored.")
        e = try await run(a, #"{"action":"execute_js","script":"return 1","tab_id":1}"#)
        XCTAssertNotEqual(e.text.prefix(30), "Error: Browser tab 1 was recla", "the reclaimed error fires once")

        let snaps = reg.allTabSnapshots()
        XCTAssertEqual(snaps.count, reg.totalLiveTabs())
        XCTAssertTrue(snaps.allSatisfy { $0.sessionId == "unknown" })
    }

    func testDeniedWhenNoVictim() throws {
        let reg = BrowserTabPoolRegistry.shared
        try XCTSkipIf(reg.totalLiveTabs() != 0, "another pool in the process holds tabs")
        let a = pool()
        for _ in 0..<3 { _ = a.newTab(url: nil) }
        let b = pool()
        for _ in 0..<3 { _ = b.newTab(url: nil) }
        let c = pool()
        for _ in 0..<2 { _ = c.newTab(url: nil) }
        // c can't evict itself; a and b are busy but preemptable, so it succeeds.
        let r = c.newTab(url: nil)
        XCTAssertTrue(r.success)
        XCTAssertEqual(c.tabs.count, 3)
        let full = c.newTab(url: nil)
        XCTAssertEqual(full.text, "Error: Maximum of 3 tabs reached. Close a tab first with close_tab.")
    }

    func testMemoryWarningEvictsIdleOnly() {
        let p = pool()
        _ = p.newTab(url: nil, forAgent: false)
        _ = p.newTab(url: nil)
        XCTAssertEqual(p.evictAllIdleForMemoryWarning(), 1)
        XCTAssertEqual(p.tabs.map(\.id), [1])
    }
}
