import XCTest
@testable import Senko

/// Where a checkout card's page opens: the tab already on the shop, else a new one, else the selected one.
@MainActor
final class BrowserCheckoutTabTests: XCTestCase {
    private var pool: BrowserTabPool!

    override func setUp() async throws { pool = BrowserTabPool() }

    override func tearDown() async throws {
        for tab in pool.tabs { _ = pool.closeTab(id: tab.id) }
        pool = nil
    }

    func testCheckoutTabChoice() {
        let tabs = [(id: 1, url: "https://news.example/a"), (id: 2, url: "https://Shop.example.com/cart")]
        func pick(_ selected: Int?, _ tabs: [(id: Int, url: String)], free: Bool) -> CheckoutTabChoice {
            BrowserTabPool.checkoutTab(host: "shop.example.com", selected: selected, tabs: tabs, canOpenTab: free)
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
            BrowserTabPool.checkoutTab(host: "Shop.example.com", selected: selected, tabs: tabs, canOpenTab: false)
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
        pool.createTab(id: id, inUse: false, restore: false).manager.currentURL = url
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
        (pool ?? h.vm.browserTabPool).createTab(id: id, inUse: inUse, restore: false).manager.currentURL = url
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

    func testAnIdlePoolSetsNoTakeover() {
        addTab(0, "https://shop.example.com/cart", inUse: false)
        h.vm.browserTabPool.selectedTabId = 0
        h.vm.isProcessing = true
        h.vm.showCheckout(checkout)
        XCTAssertFalse(h.vm.browserTakeoverActive)
        XCTAssertFalse(h.vm.browserTabPool.isAgentBrowsing)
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
        pool.scriptPermission = { _ in
            await MainActor.run { self.h.vm.showCheckout(self.checkout) }
            return .allowed
        }
        let result = try await pool.execute(action: input(#"{"action":"execute_js","script":"return 1"}"#))
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.text.contains("was not run"), result.text)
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
        XCTAssertEqual(pool.tab(0)?.manager.lastRequestedURL, checkout)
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
        addTab(0, "https://shop.example.com/cart", inUse: true)
        pool.selectedTabId = 0
        h.vm.kernelStatus = .booted
        h.provider.script(.stall(S.tool("b1", "browser_use", ["action": "navigate", "url": "https://news.example/b"]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = "buy it"
        h.vm.send()
        let thinking = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 1 && self.h.vm.isProcessing }
        XCTAssertTrue(thinking)
        h.vm.showCheckout(checkout)
        h.provider.releaseStalls()
        let parked = await h.waitUntil(timeout: 20) { self.h.vm.midActionTakeoverContinuation != nil }
        XCTAssertTrue(parked)
        XCTAssertFalse(pool.isAgentBrowsing, "the action did not take the tab")
        XCTAssertNil(pool.tab(0)?.manager.lastRequestedURL, "the action did not run")

        h.vm.resumeFromBrowserTakeover()
        let finished = await h.waitUntil(timeout: 30) { self.h.provider.requests.count >= 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertFalse(h.vm.browserTakeoverActive)
        let told = String(describing: h.provider.requests.last?.messages.last?.parts ?? [])
        XCTAssertTrue(told.contains("[Browser takeover]") && told.contains("was not run"), told)
    }
}
