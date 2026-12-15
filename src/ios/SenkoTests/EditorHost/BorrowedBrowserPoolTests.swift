import XCTest
@testable import Senko

/// The Home browser lends its pool to the Browser chat: the chat's tools use
/// it while borrowed, but the chat never re-keys, saves or releases it. Also
/// the visible-tab routing the Home browser turns on.
@MainActor
final class BorrowedBrowserPoolTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var pools: [BrowserTabPool] = []

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
    }

    override func tearDown() async throws {
        for p in pools { for t in p.tabs { _ = p.closeTab(id: t.id) } }
        pools = []
        BrowserTabPool.deletePersistedData(for: "s1")
        await h.stop()
        h = nil
    }

    private func pool() -> BrowserTabPool {
        let p = BrowserTabPool()
        pools.append(p)
        return p
    }

    private func navigate() throws -> BrowserActionInput {
        try XCTUnwrap(BrowserActionInput.parse(from: #"{"action":"navigate","url":"https://example.com/next"}"#))
    }

    func testBorrowedPoolIsUsedAndUntouched() async throws {
        let borrowed = pool()
        _ = borrowed.newTab(url: "https://example.com", forAgent: true)
        XCTAssertEqual(borrowed.tabs.count, 1)
        XCTAssertTrue(borrowed.tabs[0].inUse)

        h.vm.borrowBrowserPool(borrowed)
        h.vm.sessionId = "s1"

        XCTAssertTrue(h.vm.browserTabPool === borrowed)
        XCTAssertNil(borrowed.sessionId, "a borrowed pool isn't re-keyed by the chat's session")
        XCTAssertEqual(h.vm.ownBrowserTabPool.sessionId, "s1")

        // Teardown paths: a run ending and the chat being cleared.
        h.vm.isProcessing = true
        h.vm.isProcessing = false
        h.vm.clearChat()

        XCTAssertEqual(borrowed.tabs.count, 1)
        XCTAssertTrue(borrowed.tabs[0].inUse, "the chat's teardown doesn't release the borrowed tabs")
        XCTAssertNil(borrowed.sessionId)
    }

    func testReturnedPoolFallsBackToOwn() {
        let borrowed = pool()
        h.vm.borrowBrowserPool(borrowed)
        XCTAssertTrue(h.vm.browserTabPool === borrowed)
        h.vm.returnBrowserPool(borrowed)
        XCTAssertTrue(h.vm.browserTabPool === h.vm.ownBrowserTabPool)
    }

    /// Fix round 1, item 2: two windows' Home pools, one Browser chat. The newer borrow wins; the older pool's return is
    /// a no-op, so window A closing its panel never takes window B's pool away.
    func testReturnOnlyReturnsItsOwnPool() {
        let a = pool()
        let b = pool()
        h.vm.borrowBrowserPool(a)
        h.vm.borrowBrowserPool(b)
        XCTAssertTrue(h.vm.browserTabPool === b, "the newer borrow wins")
        h.vm.returnBrowserPool(a)
        XCTAssertTrue(h.vm.browserTabPool === b, "the older pool's return is a no-op")
        h.vm.returnBrowserPool(b)
        XCTAssertTrue(h.vm.browserTabPool === h.vm.ownBrowserTabPool)
    }

    func testFollowsVisibleTabNavigatesFrontTab() throws {
        let p = pool()
        p.createTab(id: 1, inUse: false, restore: false)
        p.createTab(id: 2, inUse: false, restore: false)
        p.selectedTabId = 2

        // Agent mode picks the first free tab.
        XCTAssertEqual(p.pickTarget(try navigate(), singleTab: false).0, 1)

        p.followsVisibleTab = true
        let (target, replaced) = p.pickTarget(try navigate(), singleTab: false)
        XCTAssertEqual(target, 2)
        XCTAssertNil(replaced)
        XCTAssertEqual(p.tabs.map(\.id), [1, 2], "no tab is created")
    }

    /// C1: chat Stop on a borrowed pool stops only the tabs the agent holds; the user's own page load in the Home browser
    /// keeps going. With its own pool, Stop still stops every loading tab.
    func testStopOnBorrowedPoolStopsOnlyAgentTabs() throws {
        let borrowed = pool()
        borrowed.createTab(id: 1, inUse: true, restore: false)
        borrowed.createTab(id: 2, inUse: false, restore: false)
        let agent = try XCTUnwrap(borrowed.tab(1)?.manager)
        let user = try XCTUnwrap(borrowed.tab(2)?.manager)
        agent.isLoading = true
        user.isLoading = true
        h.vm.borrowBrowserPool(borrowed)
        h.vm.stopCurrentCommand()
        XCTAssertFalse(agent.isLoading, "the agent's tab stops")
        XCTAssertTrue(user.isLoading, "the user's own page load keeps going")

        h.vm.returnBrowserPool(borrowed)
        h.vm.ownBrowserTabPool.createTab(id: 1, inUse: false, restore: false)
        let own = try XCTUnwrap(h.vm.ownBrowserTabPool.tab(1)?.manager)
        own.isLoading = true
        h.vm.stopCurrentCommand()
        XCTAssertFalse(own.isLoading, "the chat's own pool: every loading tab stops")
        _ = h.vm.ownBrowserTabPool.closeTab(id: 1)
        user.isLoading = false
    }

    /// C2: the tabs this chat's run held on the borrowed pool are given back at the run's end (no 15 s grace), so the
    /// Home browser doesn't stay "Senko is browsing"; a tab held before the borrow is left as it was.
    func testRunEndClearsHeldBorrowedTabs() async throws {
        let borrowed = pool()
        borrowed.createTab(id: 1, inUse: false, restore: false)
        borrowed.createTab(id: 2, inUse: true, restore: false)
        h.vm.kernelStatus = .booted
        h.vm.borrowBrowserPool(borrowed)
        h.provider.script(.reply(S.tool("b1", "browser_use", ["action": "get_page_info", "tab_id": 1]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        h.vm.inputText = "read tab 1"
        h.vm.send()
        let finished = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertEqual(h.provider.requests.count, 2, "the browser call ran")
        XCTAssertEqual(borrowed.tab(1)?.inUse, false, "the run's tab is given back at once")
        XCTAssertEqual(borrowed.tab(2)?.inUse, true, "a tab the run never held is left alone")
    }

    /// C2: returning the pool mid-run gives back the tabs the run held there.
    func testReturnClearsHeldBorrowedTabs() async throws {
        let borrowed = pool()
        borrowed.createTab(id: 1, inUse: false, restore: false)
        h.vm.kernelStatus = .booted
        h.vm.borrowBrowserPool(borrowed)
        h.provider.script(.reply(S.tool("b1", "browser_use", ["action": "get_page_info", "tab_id": 1]) + [S.toolUse]),
                          .stall(S.text("done") + [S.endTurn]))
        h.vm.inputText = "read tab 1"
        h.vm.send()
        let held = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 }
        XCTAssertTrue(held)
        XCTAssertEqual(borrowed.tab(1)?.inUse, true, "held in its grace period while the run goes on")
        h.vm.returnBrowserPool(borrowed)
        XCTAssertEqual(borrowed.tab(1)?.inUse, false)
        h.provider.releaseStalls()
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
    }

    func testFollowsVisibleTabDefaultsOff() {
        XCTAssertFalse(BrowserTabPool().followsVisibleTab)
    }
}
