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
}
