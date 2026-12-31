import WebKit
import XCTest
@testable import Senko

/// The manager as after a page at `url` was committed and finished.
@MainActor
private func show(_ url: String, in manager: BrowserUseManager) {
    manager.committedURL = URL(string: url)
    manager.currentURL = url
}

/// Where a checkout card's page opens: the tab already on the shop, else a new one, else the selected one.
@MainActor
final class BrowserCheckoutTabTests: XCTestCase {
    private var pool: BrowserTabPool!

    override func setUp() async throws { pool = BrowserTabPool() }

    override func tearDown() async throws {
        for tab in pool.tabs { _ = pool.closeTab(id: tab.id) }
        pool = nil
    }

    private func finished(_ tab: (id: Int, url: String)) -> CheckoutTab {
        CheckoutTab(id: tab.id, address: tab.url, shown: URL(string: tab.url))
    }

    func testOnlyAPageThatCameOverHTTPSIsKept() {
        let shop = "https://shop.example.com/c", plain = "http://shop.example.com/c"
        func pick(_ tabs: [(String, String?)], selected: Int = 0) -> CheckoutTabChoice {
            BrowserTabPool.checkoutTab(host: "shop.example.com", selected: selected, tabs: tabs.enumerated().map {
                CheckoutTab(id: $0, address: $1.0, shown: $1.1.flatMap(URL.init(string:)))
            }, canOpenTab: true)
        }
        XCTAssertEqual(pick([(shop, shop)]), .keep(0))
        XCTAssertEqual(pick([(shop, nil)]), .load(0), "still loading, or failed")
        XCTAssertEqual(pick([(plain, plain)]), .load(0))
        XCTAssertEqual(pick([(shop, plain)]), .load(0))
        XCTAssertEqual(pick([(plain, shop)]), .load(0))
        XCTAssertEqual(pick([(shop, "https://news.example/a")]), .load(0), "on its way from another site")
        XCTAssertEqual(pick([(plain, plain), (shop, shop)]), .select(1), "a page to pay on wins")
        XCTAssertEqual(pick([("https://news.example/a", shop)]), .openNew, "leaving the shop")
    }

    func testCheckoutTabChoice() {
        let tabs = [(id: 1, url: "https://news.example/a"), (id: 2, url: "https://Shop.example.com/cart")]
        func pick(_ selected: Int?, _ tabs: [(id: Int, url: String)], free: Bool) -> CheckoutTabChoice {
            BrowserTabPool.checkoutTab(host: "shop.example.com", selected: selected, tabs: tabs.map(finished), canOpenTab: free)
        }
        XCTAssertEqual(pick(2, tabs, free: true), .keep(2))
        XCTAssertEqual(pick(1, tabs, free: true), .select(2))
        XCTAssertEqual(pick(1, [tabs[0]], free: true), .openNew)
        XCTAssertEqual(pick(1, [tabs[0]], free: false), .loadInSelected)
        XCTAssertEqual(pick(nil, [], free: true), .openNew)
    }

    func testSelectedTabWinsOverAnEarlierOneAndPortsDoNotMatter() {
        let tabs = [(id: 1, url: "https://shop.example.com/a"), (id: 2, url: "https://shop.example.com:8443/b"), (id: 3, url: "")]
        func pick(_ selected: Int?) -> CheckoutTabChoice {
            BrowserTabPool.checkoutTab(host: "Shop.example.com", selected: selected, tabs: tabs.map(finished), canOpenTab: false)
        }
        XCTAssertEqual(pick(2), .keep(2))
        XCTAssertEqual(pick(3), .select(1))
        XCTAssertEqual(pick(nil), .select(1))
    }

    func testAddressIsWhereTheTabIsHeading() {
        let shop = URL(string: "https://shop.example.com/c"), news = URL(string: "https://news.example/a")
        func address(_ live: URL?, _ requested: URL?, _ current: String) -> String {
            BrowserTabPool.checkoutAddress(live: live, requested: requested, current: current)
        }
        XCTAssertEqual(address(shop, shop, ""), "https://shop.example.com/c", "first load")
        XCTAssertEqual(address(nil, shop, ""), "https://shop.example.com/c", "first load failed")
        XCTAssertEqual(address(news, news, "https://shop.example.com/c"), "https://news.example/a", "leaving the shop")
        XCTAssertEqual(address(shop, news, "https://shop.example.com/c"), "https://shop.example.com/c", "a link followed since the last request")
        XCTAssertEqual(address(nil, nil, "https://shop.example.com/c"), "https://shop.example.com/c", "idle")
        XCTAssertEqual(address(URL(string: "about:blank"), nil, ""), "")
    }

    private func addTab(_ id: Int, _ url: String) {
        show(url, in: pool.createTab(id: id, inUse: false, restore: false).manager)
    }

    private let checkout = URL(string: "https://shop.example.com/checkout")!

    func testShowCheckoutSelectsTheShopsTabWithoutLoading() {
        addTab(0, "https://news.example/a")
        addTab(1, "https://shop.example.com/cart")
        pool.selectedTabId = 0
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.selectedTabId, 1)
        XCTAssertEqual(pool.tabs.count, 2)
        XCTAssertNil(pool.tab(1)?.manager.lastRequestedURL, "the filled page is not loaded again")
    }

    func testShowCheckoutOpensATabForThePerson() {
        addTab(0, "https://news.example/a")
        pool.selectedTabId = 0
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.tabs.count, 2)
        XCTAssertEqual(pool.activeManager?.lastRequestedURL, checkout)
        XCTAssertFalse(pool.isAgentBrowsing)
    }

    func testShowCheckoutLoadsInTheSelectedTabWhenFull() {
        for id in 0..<BrowserTabPool.maxTabs { addTab(id, "https://news.example/\(id)") }
        pool.selectedTabId = 1
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.tabs.count, BrowserTabPool.maxTabs)
        XCTAssertEqual(pool.selectedTabId, 1)
        XCTAssertEqual(pool.activeManager?.lastRequestedURL, checkout)
    }

    /// `currentURL` is the last page that finished: a tap while the shop's page still loads must find its tab.
    func testASecondTapWhileThePageLoadsKeepsItsTab() {
        addTab(0, "https://news.example/a")
        pool.selectedTabId = 0
        pool.showCheckout(checkout)
        let opened = pool.selectedTabId
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.tabs.count, 2)
        XCTAssertEqual(pool.selectedTabId, opened)
        pool.selectedTabId = 0
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.tabs.count, 2)
        XCTAssertEqual(pool.selectedTabId, opened)
    }

    func testATabLeavingTheShopIsNotKept() {
        addTab(0, "https://shop.example.com/cart")
        pool.selectedTabId = 0
        pool.activeManager?.loadURL("https://news.example/a")
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.tabs.count, 2)
        XCTAssertNotEqual(pool.selectedTabId, 0)
        XCTAssertEqual(pool.activeManager?.lastRequestedURL, checkout)
    }

    // MARK: Only a page that is safe to pay on is kept

    func testAPlainHTTPTabOfTheShopGetsTheCardsAddress() {
        addTab(0, "https://news.example/a")
        addTab(1, "http://shop.example.com/cart")
        for selected in [1, 0] {
            pool.selectedTabId = selected
            show("http://shop.example.com/cart", in: pool.tab(1)!.manager)
            pool.showCheckout(checkout)
            XCTAssertEqual(pool.tabs.count, 2)
            XCTAssertEqual(pool.selectedTabId, 1)
            XCTAssertEqual(pool.activeManager?.lastRequestedURL, checkout)
        }
    }

    func testATabWhoseFirstLoadFailedGetsTheCardsAddress() async throws {
        let manager = pool.createTab(id: 0, inUse: false, restore: false).manager
        pool.selectedTabId = 0
        manager.loadURL("https://shop.invalid/cart")
        for _ in 0..<400 where manager.loadError == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotNil(manager.loadError)
        let card = URL(string: "https://shop.invalid/checkout")!
        pool.showCheckout(card)
        XCTAssertEqual(pool.tabs.count, 1)
        XCTAssertEqual(manager.lastRequestedURL, card)
        XCTAssertNil(manager.loadError)
    }

    // MARK: A script the agent ran before the tap

    private func value(_ manager: BrowserUseManager, _ script: String) async -> String? {
        try? await manager.webView.evaluateJavaScript("String(\(script))") as? String
    }

    private func loadPage(_ manager: BrowserUseManager, _ mark: String) async throws {
        manager.webView.loadHTMLString("<title>\(mark)</title><input id=name>", baseURL: URL(string: "https://shop.example.com/cart"))
        for _ in 0..<200 where await value(manager, "document.title + document.readyState") != mark + "complete" {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func run(_ json: String) async throws {
        let result = try await pool.execute(action: XCTUnwrap(BrowserActionInput.parse(from: json)))
        XCTAssertTrue(result.success, result.text)
    }

    private let plant = #"{"action":"execute_js","script":"window.n = 0; setInterval(() => { window.n++ }, 20); return 1"}"#

    func testAScriptLeftOnTheShopsPageIsGoneAfterTheTap() async throws {
        pool.scriptPermission = { _ in .allowed }
        let manager = pool.createTab(id: 0, inUse: false, restore: false).manager
        pool.selectedTabId = 0
        try await loadPage(manager, "Cart")
        try await run(plant)
        try await Task.sleep(for: .milliseconds(300))
        let before = await value(manager, "window.n > 0")
        XCTAssertEqual(before, "true", "it counts")
        // Only the fragment differs: a plain load would stay in the page, script and all.
        let card = URL(string: "https://shop.example.com/cart#pay")!
        pool.showCheckout(card)
        XCTAssertEqual(pool.tabs.count, 1)
        let fresh = try XCTUnwrap(pool.activeManager)
        XCTAssertFalse(fresh === manager)
        XCTAssertEqual(fresh.lastRequestedURL, card)
        XCTAssertFalse(fresh.agentScriptRan)
        try await assertTheScriptIsGone(manager)
    }

    /// The closed tab's page is empty, even while something still holds its web view.
    private func assertTheScriptIsGone(_ manager: BrowserUseManager) async throws {
        for _ in 0..<100 where await value(manager, "typeof window.n") != "undefined" { try await Task.sleep(for: .milliseconds(50)) }
        let left = await value(manager, "typeof window.n")
        XCTAssertEqual(left, "undefined")
    }

    /// A script can open the shop's page as a popup and keep hold of it.
    func testAPopupOfATabWithAScriptIsNotPaidOn() async throws {
        pool.scriptPermission = { _ in .allowed }
        let opener = pool.createTab(id: 0, inUse: false, restore: false).manager
        pool.selectedTabId = 0
        try await loadPage(opener, "Cart")
        try await run(plant)
        for selected in [1, 0] {
            if pool.tab(1) == nil { addTab(1, "https://shop.example.com/checkout") }
            let popup = try XCTUnwrap(pool.tab(1)).manager
            pool.selectedTabId = selected
            pool.showCheckout(checkout)
            let shown = try XCTUnwrap(pool.activeManager)
            XCTAssertFalse(shown === popup)
            XCTAssertFalse(shown === opener)
            XCTAssertEqual(shown.lastRequestedURL, checkout)
            XCTAssertFalse(pool.tabs.contains { $0.manager === opener })
            XCTAssertFalse(pool.isAgentBrowsing)
            try await assertTheScriptIsGone(opener)
            guard selected == 1 else { break }
            // Again with the opener in front, in a full pool.
            for tab in pool.tabs { _ = pool.closeTab(id: tab.id) }
            pool.tabs = [.init(id: 0, manager: opener, inUse: false, graceTask: nil, lastActivity: Date())]
            pool.selectedTabId = 0
            try await loadPage(opener, "Cart")
            try await run(plant)
            addTab(1, "https://shop.example.com/checkout")
            addTab(2, "https://news.example/a")
        }
    }

    func testAPopupIsKeptWhenNoTabHasAScript() {
        addTab(0, "https://shop.example.com/cart")
        addTab(1, "https://shop.example.com/checkout")
        pool.selectedTabId = 1
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.tabs.map(\.id), [0, 1])
        XCTAssertEqual(pool.selectedTabId, 1)
        XCTAssertNil(pool.activeManager?.lastRequestedURL)
    }

    /// A page that commits just as the script starts may be the one it runs in.
    func testAPageCommittedWhileAScriptRunsCountsAsOneWithAScript() async throws {
        pool.scriptPermission = { _ in .allowed }
        let manager = pool.createTab(id: 0, inUse: false, restore: false).manager
        pool.selectedTabId = 0
        try await loadPage(manager, "Cart")
        let script = Task {
            try await self.run(#"{"action":"execute_js","script":"await new Promise(r => setTimeout(r, 500)); return 1"}"#)
        }
        for _ in 0..<200 where !manager.agentScriptRan { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(manager.agentScriptRan)
        manager.webView(manager.webView, didCommit: nil)
        XCTAssertFalse(manager.agentScriptRan)
        try await script.value
        XCTAssertTrue(manager.agentScriptRan)
    }

    func testAPageWithoutAnAgentScriptKeepsWhatIsFilledIn() async throws {
        pool.scriptPermission = { _ in .allowed }
        let manager = pool.createTab(id: 0, inUse: false, restore: false).manager
        pool.selectedTabId = 0
        // A script on the page before this one went with that page.
        try await loadPage(manager, "Shop")
        try await run(plant)
        try await loadPage(manager, "Cart")
        try await run(#"{"action":"type","selector":"input","text":"Ada"}"#)
        let view = manager.webView
        pool.showCheckout(checkout)
        XCTAssertTrue(manager.webView === view)
        XCTAssertNil(manager.lastRequestedURL)
        let name = await value(manager, "document.getElementById('name').value")
        XCTAssertEqual(name, "Ada")
    }

    private final class Navigation: WKNavigationAction {
        let kind: WKNavigationType
        init(_ kind: WKNavigationType) { self.kind = kind }
        override var navigationType: WKNavigationType { kind }
        override var request: URLRequest { URLRequest(url: URL(string: "https://shop.example.com/cart")!) }
        override var targetFrame: WKFrameInfo? { nil }
        override var shouldPerformDownload: Bool { false }
    }

    /// Going back can bring a page back from WebKit's cache as it was, script and all.
    func testGoingBackCountsAsAPageWithAScript() async throws {
        pool.scriptPermission = { _ in .allowed }
        let manager = pool.createTab(id: 0, inUse: false, restore: false).manager
        pool.selectedTabId = 0
        func navigate(_ kind: WKNavigationType) {
            manager.webView(manager.webView, decidePolicyFor: Navigation(kind), preferences: WKWebpagePreferences()) { _, _ in }
            manager.webView(manager.webView, didCommit: nil)
        }
        try await loadPage(manager, "Cart")
        navigate(.backForward)
        XCTAssertFalse(manager.agentScriptRan, "no script ever ran in this tab")
        try await run(plant)
        XCTAssertTrue(manager.agentScriptRan)
        navigate(.linkActivated)
        XCTAssertFalse(manager.agentScriptRan)
        navigate(.backForward)
        XCTAssertTrue(manager.agentScriptRan)
    }

    // MARK: The page the person pays on is not closed under them

    private func idle(_ seconds: TimeInterval = 901) -> Date { Date().addingTimeInterval(seconds) }

    /// The shop's page waits behind a bank's popup, or behind a tab the person looked at.
    func testNoTabOfAHeldPoolIsEvicted() {
        addTab(0, "https://shop.example.com/cart")
        addTab(1, "https://bank.example/confirm")
        pool.selectedTabId = 1
        pool.noteCheckoutTap()
        pool.evictIdleTabs(now: idle())
        XCTAssertEqual(pool.tabs.map(\.id), [0, 1])
        XCTAssertEqual(pool.evictAllIdleForMemoryWarning(), 0)
        XCTAssertEqual(pool.tabs.map(\.id), [0, 1])
        pool.endCheckoutHold(answering: pool.checkoutTap)
        pool.evictIdleTabs(now: idle())
        XCTAssertTrue(pool.tabs.isEmpty, "idle tabs go once the hold is over")
    }

    func testATabOnScreenIsNotEvicted() throws {
        addTab(0, "https://news.example/a")
        addTab(1, "https://news.example/b")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let view = try XCTUnwrap(pool.tab(1)?.manager.webView)
        window.addSubview(view)
        pool.evictIdleTabs(now: idle())
        XCTAssertEqual(pool.tabs.map(\.id), [1])
        XCTAssertEqual(pool.evictAllIdleForMemoryWarning(), 0)
        view.removeFromSuperview()
        XCTAssertEqual(pool.evictAllIdleForMemoryWarning(), 1)
    }

    func testAnotherChatsTabDoesNotTakeATabOfAHeldPool() throws {
        try XCTSkipIf(BrowserTabPoolRegistry.shared.totalLiveTabs() != 0, "another pool in the process holds tabs")
        addTab(0, "https://shop.example.com/cart")
        addTab(1, "https://bank.example/confirm")
        pool.selectedTabId = 1
        pool.noteCheckoutTap()
        // The shop's page has been idle longest.
        pool.tabs[0].lastActivity = Date(timeIntervalSinceNow: -800)
        let others = [BrowserTabPool(), BrowserTabPool()]
        defer { for other in others { for tab in other.tabs { _ = other.closeTab(id: tab.id) } } }
        for other in others { for id in 0...2 { other.createTab(id: id, inUse: true, restore: false) } }
        XCTAssertTrue(BrowserTabPoolRegistry.shared.requestSlot(for: BrowserTabPool()))
        XCTAssertEqual(pool.tabs.map(\.id), [0, 1], "a tab in use elsewhere goes instead")
        XCTAssertEqual(others.map(\.tabs.count).reduce(0, +), 5)
    }

    /// Held chats can fill the cap. The person still gets a page, not a spinner.
    func testAnEmptyPoolGetsItsFirstTabAtTheCap() throws {
        try XCTSkipIf(BrowserTabPoolRegistry.shared.totalLiveTabs() != 0, "another pool in the process holds tabs")
        let held = [BrowserTabPool(), BrowserTabPool(), BrowserTabPool()]
        defer { for other in held { for tab in other.tabs { _ = other.closeTab(id: tab.id) } } }
        for other in held {
            for id in 0...2 where BrowserTabPoolRegistry.shared.totalLiveTabs() < BrowserTabPoolRegistry.globalTabCap {
                other.createTab(id: id, inUse: false, restore: false)
            }
            other.noteCheckoutTap()
        }
        XCTAssertFalse(BrowserTabPoolRegistry.shared.requestSlot(for: pool))
        pool.ensureTabForUI()
        XCTAssertEqual(pool.tabs.map(\.id), [0])
        _ = pool.closeTab(id: 0)
        pool.showCheckout(checkout)
        XCTAssertEqual(pool.tabs.count, 1)
        XCTAssertEqual(pool.activeManager?.lastRequestedURL, checkout)
        XCTAssertFalse(pool.newTab(forAgent: false).success, "only the first one")
        XCTAssertEqual(held.map(\.tabs.count).reduce(0, +), BrowserTabPoolRegistry.globalTabCap)
    }

    func testATapOnThePageCountsAsActivity() throws {
        addTab(0, "https://news.example/a")
        pool.tabs[0].lastActivity = Date(timeIntervalSinceNow: -2000)
        try XCTUnwrap(pool.tab(0)).manager.taps.perform(NSSelectorFromString("tapped"))
        pool.evictIdleTabs()
        XCTAssertEqual(pool.tabs.count, 1)
        pool.evictIdleTabs(now: idle())
        XCTAssertTrue(pool.tabs.isEmpty)
    }
}

/// "Pay in browser" while Senko is using the browser: the tap takes control, as the Take control button does.
@MainActor
final class BrowserCheckoutTakeoverTests: XCTestCase {
    private typealias S = AgentScript
    private let checkout = URL(string: "https://shop.example.com/checkout")!
    private var h: AgentLoopHarness!
    private var borrowed: BrowserTabPool?

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
    }

    override func tearDown() async throws {
        h.vm.isProcessing = false
        if let borrowed { h.vm.returnBrowserPool(borrowed) }
        for pool in [borrowed, h.vm.ownBrowserTabPool].compactMap({ $0 }) {
            for tab in pool.tabs { _ = pool.closeTab(id: tab.id) }
        }
        borrowed = nil
        await h.stop()
        h = nil
    }

    private func addTab(_ id: Int, _ url: String, inUse: Bool, to pool: BrowserTabPool? = nil) {
        show(url, in: (pool ?? h.vm.browserTabPool).createTab(id: id, inUse: inUse, restore: false).manager)
    }

    private func assertThePersonIsInControl(line: UInt = #line) {
        XCTAssertTrue(h.vm.browserTakeoverActive, line: line)
        XCTAssertFalse(h.vm.browserTabPool.isAgentBrowsing, "no overlay over the page", line: line)
    }

    func testTheShopsTabInUseIsTakenOver() {
        addTab(0, "https://shop.example.com/cart", inUse: true)
        h.vm.browserTabPool.selectedTabId = 0
        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        assertThePersonIsInControl()
        XCTAssertEqual(h.vm.browserTabPool.selectedTabId, 0)
        XCTAssertNil(h.vm.browserTabPool.activeManager?.lastRequestedURL, "the filled page is not loaded again")
    }

    func testAnotherTabInUseIsTakenOver() {
        addTab(0, "https://news.example/a", inUse: true)
        h.vm.browserTabPool.selectedTabId = 0
        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        assertThePersonIsInControl()
        XCTAssertEqual(h.vm.browserTabPool.tabs.count, 2)
        XCTAssertEqual(h.vm.browserTabPool.activeManager?.lastRequestedURL, checkout)
    }

    func testAFullPoolWhoseSelectedTabIsInUseIsTakenOver() {
        for id in 0..<BrowserTabPool.maxTabs { addTab(id, "https://news.example/\(id)", inUse: id == 1) }
        h.vm.browserTabPool.selectedTabId = 1
        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        assertThePersonIsInControl()
        XCTAssertEqual(h.vm.browserTabPool.selectedTabId, 1)
        XCTAssertEqual(h.vm.browserTabPool.activeManager?.lastRequestedURL, checkout)
    }

    /// The turn may reach for the browser a second later.
    func testARunningTurnIsPausedWithNoTabInUse() {
        addTab(0, "https://shop.example.com/cart", inUse: false)
        h.vm.browserTabPool.selectedTabId = 0
        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        assertThePersonIsInControl()
        XCTAssertTrue(h.vm.browserTakeoverIsCheckout)
        XCTAssertNil(h.vm.browserTabPool.activeManager?.lastRequestedURL)
        h.vm.resumeFromBrowserTakeover()
        XCTAssertFalse(h.vm.browserTakeoverActive)
        XCTAssertFalse(h.vm.browserTakeoverIsCheckout)
    }

    func testAnIdlePoolSetsNoTakeover() {
        addTab(0, "https://shop.example.com/cart", inUse: false)
        h.vm.browserTabPool.selectedTabId = 0
        h.vm.showCheckout(checkout)
        XCTAssertFalse(h.vm.browserTakeoverActive)
        XCTAssertFalse(h.vm.browserTabPool.isAgentBrowsing)
        XCTAssertTrue(h.vm.checkoutHold)
    }

    /// The flag would make the next turn wait; the overlay goes all the same.
    func testNoTurnRunningSetsNoTakeover() {
        addTab(0, "https://shop.example.com/cart", inUse: true)
        h.vm.showCheckout(checkout)
        XCTAssertFalse(h.vm.browserTakeoverActive)
        XCTAssertFalse(h.vm.browserTabPool.isAgentBrowsing)
    }

    func testABorrowedPoolIsTakenOverAndStaysBorrowed() {
        let home = BrowserTabPool()
        borrowed = home
        addTab(0, "https://shop.example.com/cart", inUse: true, to: home)
        h.vm.borrowBrowserPool(home)
        h.vm.borrowedHeldTabIds = [0]
        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        assertThePersonIsInControl()
        XCTAssertTrue(h.vm.browserTabPool === home)
        XCTAssertTrue(h.vm.borrowedHeldTabIds.isEmpty)
    }

    private func input(_ json: String) throws -> BrowserActionInput { try XCTUnwrap(BrowserActionInput.parse(from: json)) }

    /// An action already on a tab but not started (here, waiting for a yes) does not start after the tap.
    func testAnActionStillWaitingIsNotRun() async throws {
        let pool = h.vm.browserTabPool
        addTab(0, "https://shop.example.com/cart", inUse: false)
        pool.selectedTabId = 0
        h.vm.isProcessing = true
        let manager = try XCTUnwrap(pool.tab(0)?.manager)
        pool.scriptPermission = { _ in
            await MainActor.run {
                XCTAssertEqual(manager.agentWork.running, 1)
                self.h.vm.showCheckout(self.checkout)
                XCTAssertEqual(manager.agentWork.running, 0, "the shop's page can open a wallet for the person at once")
            }
            return .allowed
        }
        let result = try await pool.execute(action: input(#"{"action":"execute_js","script":"return 1"}"#))
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.text.contains("was not run"), result.text)
        XCTAssertEqual(manager.agentWork.running, 0)
        assertThePersonIsInControl()
        XCTAssertNil(pool.tab(0)?.manager.lastRequestedURL, "nothing ran, so the page stays")
    }

    /// A script that runs on would act under the person: leaving the page ends it. A click is over once it is sent.
    func testARunningScriptIsEndedAndARunningClickIsNot() {
        addTab(0, "https://shop.example.com/cart", inUse: true)
        let pool = h.vm.browserTabPool
        pool.selectedTabId = 0
        h.vm.isProcessing = true
        pool.runningActions[0] = .click
        h.vm.showCheckout(checkout)
        XCTAssertNil(pool.tab(0)?.manager.lastRequestedURL)
        pool.tabs[0].inUse = true
        pool.runningActions[0] = .executeJS
        h.vm.showCheckout(checkout)
        XCTAssertNil(pool.tab(0), "its id is not used again while the action ends")
        XCTAssertEqual(pool.activeManager?.lastRequestedURL, checkout)
        XCTAssertEqual(pool.tabs.count, 1)
        assertThePersonIsInControl()
    }

    /// The agent's `navigate` on the tab the checkout loads in fails at once and leaves the checkout page alone.
    func testARunningNavigateGivesWayInAFullPool() async throws {
        let pool = h.vm.browserTabPool
        for id in 0..<BrowserTabPool.maxTabs { addTab(id, "https://news.example/\(id)", inUse: false) }
        pool.selectedTabId = 1
        h.vm.isProcessing = true
        let action = try input(#"{"action":"navigate","url":"https://news.example/b","tab_id":1}"#)
        let running = Task { try await pool.execute(action: action) }
        let started = await h.waitUntil { pool.tab(1)?.manager.pendingNavigation != nil }
        XCTAssertTrue(started)
        h.vm.showCheckout(checkout)
        XCTAssertNil(pool.tab(1)?.manager.pendingNavigation)
        do {
            _ = try await running.value
            XCTFail("the navigation was replaced")
        } catch {}
        XCTAssertEqual(pool.tab(1)?.manager.lastRequestedURL, checkout)
        assertThePersonIsInControl()
    }

    /// The agent's next action was chosen before the person took over: it must not reach the page they pay on.
    func testTheNextBrowserActionWaitsAndIsNotRun() async throws {
        let pool = h.vm.browserTabPool
        addTab(0, "https://shop.example.com/cart?token=s3cret", inUse: false)
        pool.selectedTabId = 0
        h.vm.kernelStatus = .booted
        h.provider.script(.stall(S.tool("b1", "browser_use", ["action": "navigate", "url": "https://news.example/b"])
                                 + S.tool("b2", "browser_use", ["action": "screenshot"]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = "buy it"
        h.vm.send()
        let thinking = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 1 && self.h.vm.isProcessing }
        XCTAssertTrue(thinking)
        h.vm.showCheckout(checkout)
        h.provider.releaseStalls()
        // Tools of one reply run side by side: both wait, and both go on.
        let parked = await h.waitUntil(timeout: 20) { self.h.vm.midActionTakeoverContinuation != nil && self.h.vm.otherTakeoverWaits.count == 1 }
        XCTAssertTrue(parked)
        XCTAssertFalse(pool.isAgentBrowsing, "the action did not take the tab")
        XCTAssertNil(pool.tab(0)?.manager.lastRequestedURL, "the action did not run")

        h.vm.resumeFromBrowserTakeover()
        let finished = await h.waitUntil(timeout: 30) { self.h.provider.requests.count >= 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertFalse(h.vm.browserTakeoverActive)
        let parts = h.provider.requests.last?.messages.last?.parts ?? []
        let words = told(parts)
        XCTAssertEqual(words.components(separatedBy: CheckoutHold.notRun).count, 3, words)
        XCTAssertTrue(h.vm.checkoutHold, "closing the browser does not end the hold")
        assertNothingOfThePage(parts)
        XCTAssertFalse(h.vm.browserTakeoverIsCheckout)
    }

    /// Everything the parts carry, as text: quotes as written, and no label of an empty image field.
    private func told(_ parts: Any) -> String {
        String(describing: parts).replacingOccurrences(of: "\\'", with: "'").replacingOccurrences(of: "imageData: nil", with: "")
    }

    private func assertNothingOfThePage(_ parts: [AgentContentPart], line: UInt = #line) {
        let words = told(parts)
        for leak in ["imageData", "imageBase64", "s3cret", "shop.example.com", "/var/senko/browser", "senko_url"] {
            XCTAssertFalse(words.contains(leak), "\(leak) in \(words)", line: line)
        }
    }

    private func addShopPage() async throws -> BrowserTabPool {
        let pool = h.vm.browserTabPool
        addTab(0, "https://shop.example.com/cart", inUse: false)
        pool.selectedTabId = 0
        let view = try XCTUnwrap(pool.tab(0)?.manager.webView)
        view.loadHTMLString("<title>Order s3cret</title><p>Card number s3cret</p>", baseURL: URL(string: "https://shop.example.com/pay"))
        let loaded = await h.waitUntil(timeout: 20) { view.title == "Order s3cret" && !view.isLoading }
        XCTAssertTrue(loaded)
        return pool
    }

    /// Between two actions: a checkout takeover gives a note only, "Take control" still gives the picture.
    func testOnlyACheckoutTakeoverResumesWithoutAPicture() async throws {
        _ = try await addShopPage()
        h.vm.isProcessing = true
        for checkoutTap in [true, false] {
            if checkoutTap { h.vm.showCheckout(checkout) } else {
                h.vm.endCheckoutHold(answersTap: h.vm.browserTabPool.checkoutTap)
                h.vm.browserTakeoverActive = true
            }
            let count = h.vm.agentHistory.count
            let wait = Task { await self.h.vm.waitIfBrowserTakeover() }
            let parked = await h.waitUntil { self.h.vm.takeoverContinuation != nil }
            XCTAssertTrue(parked)
            h.vm.resumeFromBrowserTakeover()
            await wait.value
            XCTAssertEqual(h.vm.agentHistory.count, count + 1)
            let parts = h.vm.agentHistory.last?.parts ?? []
            XCTAssertTrue(told(parts).contains("[Browser takeover]"))
            if checkoutTap {
                XCTAssertEqual(parts.count, 1)
                XCTAssertTrue(told(parts).contains(CheckoutHold.resumed))
                assertNothingOfThePage(parts)
            } else {
                XCTAssertTrue(parts.contains { if case .imageData = $0 { true } else { false } })
            }
        }
    }

    /// "Take control" ended, and its picture was being taken when the person tapped "Pay in browser".
    func testATapWhileTheTakeoversPictureIsTakenDropsIt() async throws {
        let pool = try await addShopPage()
        h.vm.isProcessing = true
        h.vm.browserTakeoverActive = true
        let wait = Task { await self.h.vm.waitIfBrowserTakeover() }
        let parked = await h.waitUntil { self.h.vm.takeoverContinuation != nil }
        XCTAssertTrue(parked)
        let count = h.vm.agentHistory.count
        h.vm.resumeFromBrowserTakeover()
        for _ in 0..<100_000 where pool.runningActions[0] == nil { await Task.yield() }
        XCTAssertEqual(pool.runningActions[0], .screenshot)
        h.vm.showCheckout(checkout)
        await wait.value
        let added = h.vm.agentHistory.dropFirst(count).flatMap(\.parts)
        XCTAssertEqual(added.count, 1)
        XCTAssertTrue(told(added).contains(CheckoutHold.resumed))
        assertNothingOfThePage(added)
    }

    /// An action that was reading the page at the tap may finish, but what it read is not passed on.
    func testTheRunningActionsResultIsLeftOut() async throws {
        let pool = try await addShopPage()
        h.vm.kernelStatus = .booted
        h.provider.script(.reply(S.tool("b1", "browser_use", ["action": "wait_for_dom_stable", "tab_id": 0]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = "buy it"
        h.vm.send()
        let running = await h.waitUntil(timeout: 20) { pool.runningActions[0] != nil }
        XCTAssertTrue(running)
        h.vm.showCheckout(checkout)
        // Closed again before the action is over.
        h.vm.resumeFromBrowserTakeover()
        let finished = await h.waitUntil(timeout: 40) { self.h.provider.requests.count >= 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        let parts = h.provider.requests.last?.messages.last?.parts ?? []
        XCTAssertTrue(told(parts).contains(CheckoutHold.leftOut))
        assertNothingOfThePage(parts)
    }

    /// The turn ends without the browser: the pause goes with it, and closing the browser later sends nothing.
    func testATurnThatEndsFirstLeavesNothingBehind() async throws {
        h.vm.kernelStatus = .booted
        h.provider.script(.stall(S.text("done") + [S.endTurn]))
        h.vm.inputText = "buy it"
        h.vm.send()
        let thinking = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 1 && self.h.vm.isProcessing }
        XCTAssertTrue(thinking)
        h.vm.showCheckout(checkout)
        XCTAssertTrue(h.vm.browserTakeoverActive)
        h.provider.releaseStalls()
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertFalse(h.vm.browserTakeoverActive, "the next turn does not wait")
        XCTAssertFalse(h.vm.browserTakeoverIsCheckout)
        let history = h.vm.agentHistory.count
        h.vm.resumeFromBrowserTakeover()
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(h.provider.requests.count, 1)
        XCTAssertEqual(h.vm.agentHistory.count, history)
        XCTAssertFalse(h.vm.isProcessing)
        XCTAssertFalse(told(h.vm.agentHistory).contains("[Browser takeover]"))
    }

    private func run(_ message: String, byPerson: Bool) async -> [AgentContentPart] {
        let before = h.provider.requests.count
        h.provider.script(.reply(S.tool("b\(before)", "browser_use", ["action": "get_page_info"]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = message
        h.vm.send(byPerson: byPerson)
        let finished = await h.waitUntil(timeout: 40) { self.h.provider.requests.count == before + 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        return h.provider.requests.last?.messages.last?.parts ?? []
    }

    /// A tap in an idle chat: an automation's turn is kept out until the person writes again.
    func testTheHoldLastsUntilThePersonsNextMessage() async throws {
        let pool = try await addShopPage()
        h.vm.kernelStatus = .booted
        h.vm.showCheckout(checkout)
        XCTAssertTrue(h.vm.checkoutHold)
        XCTAssertFalse(h.vm.browserTakeoverActive)
        h.vm.resumeFromBrowserTakeover()
        XCTAssertTrue(h.vm.checkoutHold)

        let held = await run("scheduled check", byPerson: false)
        XCTAssertTrue(told(held).contains(CheckoutHold.notRun))
        assertNothingOfThePage(held)
        XCTAssertFalse(pool.isAgentBrowsing)

        let after = await run("yes, I paid", byPerson: true)
        XCTAssertFalse(h.vm.checkoutHold)
        XCTAssertFalse(told(after).contains("Not run"))
        XCTAssertTrue(told(after).contains("shop.example.com"), "the same action runs now")
    }

    /// A page paid on often downloads an invoice named after the person: a refused action does not report it. The news
    /// is kept for the first action after the hold.
    func testADownloadIsReportedOnlyAfterTheHold() async throws {
        _ = try await addShopPage()
        h.vm.kernelStatus = .booted
        h.vm.showCheckout(checkout)
        let center = BrowserDownloadCenter.shared
        let id = center.began(sessionId: h.sid, filename: "Invoice-s3cret.pdf", progress: Progress(totalUnitCount: 0))
        defer { center.dismiss(id: id) }
        func answer(_ parts: [AgentContentPart]) -> String? {
            parts.lazy.compactMap { if case .toolResult(_, _, let content, _, _, _, _, _) = $0 { content } else { nil } }.first
        }
        let loading = await run("scheduled check", byPerson: false)
        XCTAssertEqual(answer(loading), CheckoutHold.notRun)
        center.finished(id: id, sizeText: "12 KB")
        let saved = await run("scheduled check", byPerson: false)
        XCTAssertEqual(answer(saved), CheckoutHold.notRun)

        let after = await run("yes, I paid", byPerson: true)
        XCTAssertTrue(answer(after)?.contains("Invoice-s3cret.pdf: download COMPLETED") == true, told(after))
    }

    // MARK: The hold ends when the person's message goes out, not before

    /// The person's message stops at the "compact first?" question.
    private func parkAMessage() {
        let overhead = h.vm.requestOverheadTokens
        h.vm.requestOverheadTokens = 100_000_000
        h.vm.inputText = "yes, I paid"
        h.vm.send(byPerson: true)
        h.vm.requestOverheadTokens = overhead
    }

    private func withAutoCompact(_ on: Bool, _ body: () async -> Void) async {
        let before = h.vm.autoCompactEnabled
        h.vm.autoCompactEnabled = on
        await body()
        h.vm.autoCompactEnabled = before
    }

    func testAMessageCancelledAtTheCompactQuestionKeepsTheHold() async {
        await withAutoCompact(false) {
            h.vm.showCheckout(checkout)
            parkAMessage()
            XCTAssertTrue(h.vm.showCompactBeforeSendPrompt)
            XCTAssertTrue(h.vm.checkoutHold, "nothing was sent yet")
            h.vm.cancelCompactBeforeSend()
            XCTAssertEqual(h.vm.inputText, "yes, I paid")
            XCTAssertTrue(h.vm.checkoutHold)
        }
    }

    /// With too little to compact it is sent at once; else it waits in the queue for the compaction.
    func testAMessageConfirmedAtTheCompactQuestionEndsTheHoldWhenSent() async {
        await withAutoCompact(false) {
            for earlier in [0, 2] {
                h.vm.agentHistory = []
                h.vm.messages = (0..<earlier).map { ChatMessage(role: $0 == 0 ? .user : .assistant, content: "earlier") }
                h.vm.showCheckout(checkout)
                parkAMessage()
                XCTAssertTrue(h.vm.showCompactBeforeSendPrompt)
                h.provider.script(.reply(S.text("done") + [S.endTurn]))
                h.vm.compactAndSend()
                XCTAssertEqual(h.vm.checkoutHold, earlier > 0, "queued behind the compaction, it is not sent yet")
                let sent = await h.waitUntil(timeout: 20) { !self.h.vm.checkoutHold }
                XCTAssertTrue(sent)
                let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing && self.h.vm.promptQueue.isEmpty }
                XCTAssertTrue(finished)
            }
        }
    }

    func testStopDuringTheCompactionKeepsTheHold() async {
        await withAutoCompact(true) {
            h.vm.messages = [ChatMessage(role: .user, content: "earlier"), ChatMessage(role: .assistant, content: "earlier")]
            h.vm.showCheckout(checkout)
            parkAMessage()
            XCTAssertEqual(h.vm.promptQueue.map(\.text), ["yes, I paid"])
            h.vm.isCompacting = true
            h.vm.cancel()
            h.vm.isCompacting = false
            XCTAssertEqual(h.vm.inputText, "yes, I paid", "back in the composer")
            XCTAssertTrue(h.vm.promptQueue.isEmpty)
            XCTAssertTrue(h.vm.checkoutHold)
        }
    }

    private func queue(_ text: String, byPerson: Bool) {
        h.vm.isProcessing = true
        h.vm.inputText = text
        h.vm.enqueuePrompt(byPerson: byPerson)
    }

    func testAQueuedMessageTakenBackKeepsTheHold() throws {
        h.vm.showCheckout(checkout)
        queue("yes, I paid", byPerson: true)
        XCTAssertTrue(h.vm.checkoutHold)
        h.vm.withdrawQueuedMessage(try XCTUnwrap(h.vm.messages.last?.id))
        XCTAssertTrue(h.vm.promptQueue.isEmpty)
        XCTAssertTrue(h.vm.checkoutHold)
    }

    func testAQueuedMessageEndsTheHoldWhenItsTurnStarts() async {
        h.vm.showCheckout(checkout)
        for (byPerson, holds) in [(false, true), (true, false)] {
            queue("go on", byPerson: byPerson)
            XCTAssertTrue(h.vm.checkoutHold)
            h.provider.script(.reply(S.text("done") + [S.endTurn]))
            await h.vm.drainQueuedPrompts()
            XCTAssertEqual(h.vm.checkoutHold, holds)
        }
    }

    /// Written before the tap, it says nothing about the payment.
    func testAMessageQueuedBeforeTheTapKeepsTheHold() async {
        queue("and find a case for it", byPerson: true)
        h.vm.showCheckout(checkout)
        h.vm.resumeFromBrowserTakeover()
        h.provider.script(.reply(S.text("done") + [S.endTurn]))
        await h.vm.drainQueuedPrompts()
        XCTAssertTrue(h.vm.promptQueue.isEmpty)
        XCTAssertTrue(h.vm.checkoutHold)
    }

    /// The person writes while the shop's page is still open: the hold is over, but the page is still theirs, so
    /// neither kind of wait ends with its picture.
    func testAWaitThatStartsDuringACheckoutTakeoverGivesNoPicture() async throws {
        _ = try await addShopPage()
        h.vm.kernelStatus = .booted
        h.provider.script(.stall(S.text("looking") + [S.endTurn]),
                          .reply(S.tool("b1", "browser_use", ["action": "screenshot"]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = "buy it"
        h.vm.send()
        let thinking = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 1 && self.h.vm.isProcessing }
        XCTAssertTrue(thinking)
        h.vm.showCheckout(checkout)
        h.vm.inputText = "yes, I paid"
        h.vm.enqueuePrompt(byPerson: true)
        h.provider.releaseStalls()
        let parked = await h.waitUntil(timeout: 20) { self.h.vm.midActionTakeoverContinuation != nil }
        XCTAssertTrue(parked)
        XCTAssertFalse(h.vm.checkoutHold)
        XCTAssertTrue(h.vm.browserTakeoverIsCheckout)
        h.vm.resumeFromBrowserTakeover()
        let finished = await h.waitUntil(timeout: 30) { self.h.provider.requests.count == 3 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        let parts = h.provider.requests.last?.messages.last?.parts ?? []
        XCTAssertTrue(told(parts).contains(CheckoutHold.notRun))
        assertNothingOfThePage(parts)

        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        h.vm.endCheckoutHold(answersTap: h.vm.browserTabPool.checkoutTap)
        let wait = Task { await self.h.vm.waitIfBrowserTakeover() }
        let between = await h.waitUntil { self.h.vm.takeoverContinuation != nil }
        XCTAssertTrue(between)
        h.vm.resumeFromBrowserTakeover()
        await wait.value
        XCTAssertTrue(told(h.vm.agentHistory.last?.parts ?? []).contains(CheckoutHold.resumed))
        assertNothingOfThePage(h.vm.agentHistory.last?.parts ?? [])
    }

    /// Ask Senko in the Browser: its own tool and its note about the front tab are held too.
    func testTheBrowserChatsToolAndNoteAreHeld() async throws {
        let pool = try await addShopPage()
        let ui = BrowserSheetHostUI(pool: pool)
        let model = BrowserAskModel(pool: pool, target: .chat(h.vm), ui: ui)
        await model.open()
        XCTAssertNotNil(h.vm.editorHost)
        h.vm.agentHistory = [AgentMessage(role: .user, parts: [.text("hi")])]
        let list = #"{"action":"list_tabs"}"#
        let open = await h.vm.runEditorTool(name: BrowserAsk.toolName, argumentsJSON: list)
        XCTAssertTrue(open.text.contains("shop.example.com"), open.text)
        h.vm.showCheckout(checkout)
        let held = await h.vm.runEditorTool(name: BrowserAsk.toolName, argumentsJSON: list)
        XCTAssertEqual(held.text, CheckoutHold.notRun)
        let sent = await h.vm.requestHistory().flatMap(\.parts)
        XCTAssertTrue(told(sent).contains(CheckoutHold.resumed))
        assertNothingOfThePage(sent)
        model.close()
    }

    /// A voice conversation listens on after the reply that shows the card. What it hears while the shop's page is open
    /// was said to someone else: it starts no turn and does not end the hold.
    func testSpeechOverheardWhileThePageIsOpenIsNotSent() async {
        let language = SavedVoiceLanguage()
        defer { language.restore() }
        let voice = VoiceHarness()
        let conversation = VoiceConversation(input: voice.viewModel, output: RecordingOutput())
        var context = VoiceConversation.Context(hostCanSend: true)
        conversation.update(context)
        voice.viewModel.setTranscript("Order it")
        conversation.voiceTap()
        await voiceTestYield()
        XCTAssertTrue(conversation.isRunning)
        await voice.handOff()
        h.vm.showCheckout(checkout)
        // The words land before the panel has seen the browser open.
        conversation.browserCovers = { true }
        voice.recognizer.finish(.success("yes, go ahead"))
        await voiceTestYield()
        conversation.utteranceFinished(setInput: { self.h.vm.inputText = $0 }, send: { text in
            self.h.vm.sendSpoken(text, browserOpen: true) { self.h.vm.send(byPerson: true) }
        })
        XCTAssertTrue(h.vm.checkoutHold)
        XCTAssertFalse(h.vm.isProcessing)
        XCTAssertTrue(h.vm.messages.isEmpty)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertEqual(voice.viewModel.transcript, "Order it")

        conversation.browserCovers = { false }
        context.browserOpen = false
        conversation.update(context)
        h.provider.script(.reply(S.text("done") + [S.endTurn]))
        XCTAssertTrue(h.vm.sendSpoken("yes, I paid", browserOpen: false) { self.h.vm.send(byPerson: true) })
        XCTAssertFalse(h.vm.checkoutHold)
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
    }

    func testStopEndsACheckoutTakeoverWithoutANote() async throws {
        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        let wait = Task { await self.h.vm.waitIfBrowserTakeover() }
        h.vm.currentTask = wait
        let parked = await h.waitUntil { self.h.vm.takeoverContinuation != nil }
        XCTAssertTrue(parked)
        h.vm.cancel()
        await wait.value
        XCTAssertFalse(h.vm.browserTakeoverIsCheckout)
        XCTAssertFalse(told(h.vm.agentHistory).contains("[Browser takeover]"))
    }
}
