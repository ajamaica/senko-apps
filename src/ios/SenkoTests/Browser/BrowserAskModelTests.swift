import SwiftUI
import XCTest
@testable import Senko

/// Ask Senko in the Browser (spec 2026-11-25 §4.2, §4.5, §4.6): the panel's model on a scripted chat. The Home browser
/// lends its pool to the Browser chat while the panel is open and takes it back on close; a chat-opened browser only
/// lends its tools to that chat, whose run outlives the panel (Review Focus #1); a Browser chat that runs with the
/// browser closed uses its own hidden pool (Review Focus #2); the empty-state suggestions follow the page.
@MainActor
final class BrowserAskModelTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var pool: BrowserTabPool!
    private var ui: FakeBrowserHostUI!
    private var bookmarks: BrowserBookmarkStore!
    private var history: BrowserHistoryStore!
    private var folder: URL!
    private var model: BrowserAskModel?
    private var savedActive: String?

    override func setUp() async throws {
        savedActive = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = "other"
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserAskModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        bookmarks = BrowserBookmarkStore(fileURL: folder.appendingPathComponent("bookmarks.json"))
        history = BrowserHistoryStore(fileURL: folder.appendingPathComponent("history.json"))
        pool = BrowserTabPool()
        pool.createTab(id: 1, inUse: false, restore: false)
        pool.selectedTabId = 1
        ui = FakeBrowserHostUI()
    }

    override func tearDown() async throws {
        model?.close()
        model = nil
        h.vm.detach()
        if let pool { h.vm.returnBrowserPool(pool) }
        for t in pool?.tabs ?? [] { _ = pool.closeTab(id: t.id) }
        await h.stop()
        h = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        pool = nil; ui = nil; bookmarks = nil; history = nil
        AIChatViewModel.activeSessionId = savedActive
    }

    private func makeModel(_ target: BrowserAskModel.Target) -> BrowserAskModel {
        let vm = h.vm!
        let model = BrowserAskModel(pool: pool, target: target, ui: ui, bookmarks: bookmarks, history: history,
                                    loadVM: { _ in vm })
        self.model = model
        return model
    }

    // MARK: Targets

    func testHomeOpenBorrowsAndCloseReturns() async throws {
        let model = makeModel(.home)
        await model.open()
        XCTAssertTrue(model.isOpen)
        XCTAssertNotNil(model.host)
        XCTAssertTrue(h.vm.isEmbedded, "the Home browser's chat is the Browser document's")
        XCTAssertEqual(h.vm.documentRef, BrowserEditorHost.documentRef)
        XCTAssertTrue(h.vm.browserTabPool === pool, "the Browser chat drives the Home tabs while the panel is open")
        XCTAssertTrue(pool.followsVisibleTab)

        model.close()
        XCTAssertFalse(model.isOpen)
        XCTAssertNil(model.host, "the host is released and dropped")
        XCTAssertFalse(pool.followsVisibleTab, "the release gave the visible-tab routing back")
        XCTAssertTrue(h.vm.browserTabPool === h.vm.ownBrowserTabPool, "the pool went back to the Home browser")
        XCTAssertNil(h.vm.editorHost)
    }

    /// Minimize hides the Home panel and leaves everything attached: the run goes on, the pool stays lent, and the Ask
    /// ring shows while it works. Ask brings the panel back; a close still ends it all.
    func testHomeMinimizeKeepsTheRunGoing() async throws {
        let model = makeModel(.home)
        await model.open()
        h.provider.script(.stall(S.text("done") + [S.endTurn]))
        h.vm.inputText = "find the deals page"
        h.vm.send()
        let started = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && self.h.vm.isProcessing }
        XCTAssertTrue(started)

        model.minimize()
        XCTAssertTrue(model.isOpen)
        XCTAssertTrue(model.isMinimized)
        XCTAssertFalse(model.isShowing, "the panel is hidden")
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(h.vm.isProcessing, "minimizing doesn't stop the run")
        XCTAssertTrue(model.isWorking, "the Ask button rings while Senko works")
        XCTAssertNotNil(model.host)
        XCTAssertTrue(h.vm.browserTabPool === pool, "the pool stays lent")

        await model.open()
        XCTAssertTrue(model.isShowing, "Ask brings the panel back")
        XCTAssertFalse(model.isMinimized)

        h.provider.releaseStalls()
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertFalse(model.isWorking)

        model.minimize()
        model.close()
        XCTAssertFalse(model.isOpen)
        XCTAssertFalse(model.isMinimized, "a close clears minimized")
        XCTAssertTrue(h.vm.browserTabPool === h.vm.ownBrowserTabPool, "the pool went back to the Home browser")
    }

    func testMinimizeWhenClosedDoesNothing() {
        let model = makeModel(.home)
        model.minimize()
        XCTAssertFalse(model.isMinimized)
        XCTAssertFalse(model.isShowing)
    }

    /// C4 + Review Focus #1: a chat-opened browser attaches tools-only to the chat that owns the pool; closing the panel
    /// mid-run leaves that chat's run going and never makes a Browser document draft.
    func testChatTargetIsToolsOnly() async throws {
        let model = makeModel(.chat(h.vm))
        await model.open()
        XCTAssertTrue(model.isOpen)
        XCTAssertFalse(h.vm.isEmbedded)
        XCTAssertEqual(h.vm.editorAttachMode, .toolsOnly)
        XCTAssertNil(h.vm.documentRef, "the chat stays a normal chat")
        XCTAssertTrue(h.vm.browserTabPool === h.vm.ownBrowserTabPool, "a chat's browser is its own pool: nothing borrowed")

        h.provider.script(.stall(S.text("done") + [S.endTurn]))
        h.vm.inputText = "what's on this page?"
        h.vm.send()
        let started = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && self.h.vm.isProcessing }
        XCTAssertTrue(started)

        model.close()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(h.vm.isProcessing, "closing the panel doesn't stop the chat's run")
        XCTAssertNil(h.vm.editorHost)
        XCTAssertFalse(ViewModelCache.shared.hasDraft(for: BrowserEditorHost.documentRef), "no Browser document draft")
        h.provider.releaseStalls()
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
    }

    /// Review Focus #2: the Browser chat sent from the panel, then the panel closed; a later run of the same chat (from
    /// the chat list, the browser closed) uses the chat's own hidden pool, never the Home tabs.
    func testBrowserChatSentWithBrowserClosedUsesOwnPool() async throws {
        let model = makeModel(.home)
        await model.open()
        h.provider.script(.reply(S.text("Hello") + [S.endTurn]), .reply(S.text("Again") + [S.endTurn]))
        h.vm.inputText = "hi"
        h.vm.send()
        let first = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        XCTAssertTrue(first)
        XCTAssertNotNil(h.vm.sessionId, "the send made the session")
        model.close()

        h.vm.inputText = "again"
        h.vm.send()
        let second = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(second)
        XCTAssertTrue(h.vm.browserTabPool === h.vm.ownBrowserTabPool)
        XCTAssertFalse(h.vm.browserTabPool === pool)
    }

    /// Final fix wave (minor 7): a model dropped while open, as when an iPad scene is destroyed without onDisappear,
    /// still gives the Home pool back and releases its host (no dead window's pool left borrowed, no deinit assert).
    func testDroppedOpenModelReturnsPoolAndReleasesHost() async throws {
        let vm = h.vm!
        var dropped: BrowserAskModel? = BrowserAskModel(pool: pool, target: .home, ui: ui, bookmarks: bookmarks,
                                                        history: history, loadVM: { _ in vm })
        await dropped?.open()
        weak var host = dropped?.host
        XCTAssertNotNil(host)
        XCTAssertTrue(vm.browserTabPool === pool)
        weak var gone = dropped
        dropped = nil
        XCTAssertNil(gone, "nothing else keeps the model")
        for _ in 0..<200 where vm.browserTabPool === pool || host?.released == false {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(vm.browserTabPool === vm.ownBrowserTabPool, "the Home pool went back")
        XCTAssertFalse(pool.followsVisibleTab, "the host was released")
        XCTAssertNil(vm.editorHost, "the session closed")
        XCTAssertTrue(host?.released ?? true, "the host was released before it went")
    }

    /// Final fix wave (minor 8), parity with Android: a browser opened from an editor's panel chat (embedded) has no Ask;
    /// a normal chat's browser asks tools-only on that chat.
    func testEmbeddedChatsBrowserHasNoAsk() async throws {
        guard case .chat(let target)? = BrowserAskModel.Target.forChat(h.vm) else { return XCTFail("a normal chat asks") }
        XCTAssertTrue(target === h.vm)
        let model = makeModel(.home)
        await model.open()
        XCTAssertTrue(h.vm.isEmbedded)
        XCTAssertNil(BrowserAskModel.Target.forChat(h.vm), "an editor's panel chat gets no Ask in its browser")
    }

    /// Fix round 1, item 2: two windows' Home browsers share the Browser chat. Window A closing its panel after window B
    /// opened one leaves B's borrow and B's host in place.
    func testOlderPanelCloseKeepsNewerBorrow() async throws {
        let other = BrowserTabPool()
        defer { for t in other.tabs { _ = other.closeTab(id: t.id) } }
        let vm = h.vm!
        let a = makeModel(.home)
        let b = BrowserAskModel(pool: other, target: .home, ui: ui, bookmarks: bookmarks, history: history,
                                loadVM: { _ in vm })
        await a.open()
        await b.open()
        XCTAssertTrue(vm.browserTabPool === other)
        a.close()
        XCTAssertTrue(vm.browserTabPool === other, "B's pool stays borrowed")
        XCTAssertTrue(vm.editorHost === b.host, "B's host stays attached")
        b.close()
        XCTAssertTrue(vm.browserTabPool === vm.ownBrowserTabPool)
    }

    /// Fix round 1, minor 3: a panel request the Home browser never took expires, so a later ordinary open has no panel.
    func testAskRequestExpires() {
        let start = Date()
        BrowserEditorDocuments.noteAskRequest(at: start)
        XCTAssertTrue(BrowserEditorDocuments.takeAskRequest(now: start.addingTimeInterval(1)))
        XCTAssertFalse(BrowserEditorDocuments.takeAskRequest(now: start.addingTimeInterval(1)), "taken once")
        BrowserEditorDocuments.noteAskRequest(at: start)
        XCTAssertFalse(BrowserEditorDocuments.takeAskRequest(now: start.addingTimeInterval(30)), "expired")
    }

    // MARK: A checkout card in the panel ("Pay in browser")

    private let checkout = URL(string: "https://shop.example.com/checkout")!
    private static let notHere = RichBlockActionResult.rejected("Open the chat to use this card.")

    /// A card of `vm`'s conversation asks for `action`, as its button does.
    private func tap(_ action: RichBlockAction, in vm: AIChatViewModel? = nil) async -> RichBlockActionResult {
        let vm = vm ?? h.vm!
        let card = ChatMessage(role: .assistant, content: "card")
        vm.messages.append(card)
        return await RichBlockActionRouter.perform(RichBlockActionRequest(messageId: card.id, language: "checkout", action: action),
                                                   sessionId: vm.sessionId)
    }

    func testPayOpensThePageInTheHomeTabsAndMinimizes() async {
        let model = makeModel(.home)
        await model.open()
        let result = await tap(.openInBrowser(checkout))
        XCTAssertEqual(result, .opened)
        XCTAssertEqual(pool.activeManager?.lastRequestedURL, checkout)
        XCTAssertEqual(pool.tabs.count, 2)
        XCTAssertFalse(pool.isAgentBrowsing, "no cover over the page")
        XCTAssertTrue(model.isMinimized)
        XCTAssertTrue(model.isOpen)
        XCTAssertTrue(h.vm.checkoutHold)
        await model.open()
        XCTAssertTrue(model.isShowing)
        XCTAssertFalse(h.vm.messages.isEmpty, "with its conversation")
    }

    func testThePanelTakesNothingElseFromACard() async {
        let model = makeModel(.home)
        await model.open()
        for action: RichBlockAction in [.sendPrompt("hi"), .openURL(checkout),
                                        .runCommand(command: "apple-reminders", args: ["complete"])] {
            let result = await tap(action)
            XCTAssertEqual(result, Self.notHere, "\(action)")
        }
        XCTAssertTrue(h.provider.requests.isEmpty)
        // No card there offers "Enable actions", as before.
        let old = ChatMessage(role: .assistant, content: "old")
        h.vm.messages.append(old)
        h.vm.historicalMessageIds = [old.id]
        XCTAssertFalse(RichBlockActionRouter.isHistoryMessage(old.id, sessionId: h.sid))
        XCTAssertFalse(model.isMinimized)
    }

    func testOnlyAShopsSecureAddressOpens() async throws {
        let model = makeModel(.home)
        await model.open()
        for address in ["http://shop.example.com/c", "https://senko.computer/x", "senko://settings"] {
            let result = await tap(.openInBrowser(try XCTUnwrap(URL(string: address))))
            XCTAssertEqual(result, Self.notHere, address)
        }
        let foreign = RichBlockActionRequest(messageId: UUID(), language: "checkout", action: .openInBrowser(checkout))
        let result = await RichBlockActionRouter.perform(foreign, sessionId: h.sid)
        XCTAssertEqual(result, .rejected("This card belongs to another chat."))
        XCTAssertEqual(pool.tabs.count, 1)
        XCTAssertFalse(h.vm.checkoutHold)
        XCTAssertFalse(model.isMinimized)
    }

    func testAClosedPanelTakesNoTap() async throws {
        let model = makeModel(.home)
        await model.open()
        model.close()
        let closed = await tap(.openInBrowser(checkout))
        XCTAssertEqual(closed, Self.notHere)

        // Dropped while open, with no close.
        let vm = h.vm!
        var dropped: BrowserAskModel? = BrowserAskModel(pool: pool, target: .home, ui: ui, bookmarks: bookmarks,
                                                        history: history, loadVM: { _ in vm })
        await dropped?.open()
        let open = await tap(.openInBrowser(checkout))
        XCTAssertEqual(open, .opened)
        dropped = nil
        let returned = await h.waitUntil { vm.browserTabPool !== self.pool }
        XCTAssertTrue(returned)
        let gone = await tap(.openInBrowser(checkout))
        XCTAssertEqual(gone, Self.notHere)
    }

    /// Two windows' panels share the chat: the older one closing leaves the newer one's cards working.
    func testAnOlderPanelsCloseKeepsTheNewerOnesCards() async {
        let other = BrowserTabPool()
        defer { for t in other.tabs { _ = other.closeTab(id: t.id) } }
        let vm = h.vm!
        let a = makeModel(.home)
        let b = BrowserAskModel(pool: other, target: .home, ui: ui, bookmarks: bookmarks, history: history, loadVM: { _ in vm })
        await a.open()
        await b.open()
        a.close()
        let result = await tap(.openInBrowser(checkout))
        XCTAssertEqual(result, .opened)
        XCTAssertEqual(other.activeManager?.lastRequestedURL, checkout)
        XCTAssertTrue(b.isMinimized)
        b.close()
    }

    /// The reply waits while the person pays and goes on when they bring the panel back.
    func testARunningReplyGoesOnWhenThePanelComesBack() async {
        let model = makeModel(.home)
        await model.open()
        h.provider.script(.stall(S.tool("b1", "browser_use", ["action": "screenshot"]) + [S.toolUse]),
                          .reply(S.text("Did you pay?") + [S.endTurn]))
        h.vm.inputText = "buy it"
        h.vm.send()
        let started = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 1 && self.h.vm.isProcessing }
        XCTAssertTrue(started)
        let result = await tap(.openInBrowser(checkout))
        XCTAssertEqual(result, .opened)
        XCTAssertTrue(model.isMinimized)
        XCTAssertTrue(h.vm.isProcessing, "not cancelled")
        h.provider.releaseStalls()
        let waiting = await h.waitUntil(timeout: 20) { self.h.vm.midActionTakeoverContinuation != nil }
        XCTAssertTrue(waiting)
        XCTAssertFalse(pool.isAgentBrowsing)
        await model.open()
        let finished = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        let told = String(describing: h.provider.requests.last?.messages.suffix(2).map(\.parts) ?? [])
        XCTAssertTrue(told.contains("Not run: "), told)
        XCTAssertFalse(told.contains("shop.example.com"), told)
        XCTAssertTrue(h.vm.checkoutHold)
    }

    /// A chat's browser: the chat underneath opens the page, once, and the panel over it is minimized.
    func testAChatsBrowserOpensThePageOnce() async {
        let vm = h.vm!, own = vm.browserTabPool
        own.createTab(id: 1, inUse: false, restore: false)
        own.selectedTabId = 1
        var opened = 0
        RichBlockActionRouter.register(vm)
        vm.richBlockOpenInBrowser = { url in opened += 1; vm.showCheckout(url); return true }
        let model = BrowserAskModel(pool: own, target: .chat(vm), ui: ui, bookmarks: bookmarks, history: history)
        self.model = model
        await model.open()
        let result = await tap(.openInBrowser(checkout))
        XCTAssertEqual(result, .opened)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(own.tabs.count, 2)
        XCTAssertTrue(model.isMinimized)

        // The chat's screen goes; its browser is still in a window of its own.
        RichBlockActionRouter.unregister(vm)
        vm.richBlockOpenInBrowser = nil
        await model.open()
        let alone = await tap(.openInBrowser(checkout))
        XCTAssertEqual(alone, .opened)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(own.tabs.count, 2, "the shop's tab is kept")
        XCTAssertTrue(model.isMinimized)
        model.close()
        for t in own.tabs { _ = own.closeTab(id: t.id) }
    }

    // MARK: The checkout hold is the Home browser's, not one chat's

    private static let listTabs = #"{"action":"list_tabs"}"#

    func testTheHoldStaysWithTheHomeTabsUntilThePersonWrites() async {
        let model = makeModel(.home)
        await model.open()
        _ = await tap(.openInBrowser(checkout))
        let refused = await h.vm.runEditorTool(name: BrowserAsk.toolName, argumentsJSON: Self.listTabs)
        XCTAssertEqual(refused.text, CheckoutHold.notRun)
        h.vm.agentHistory = [AgentMessage(role: .user, parts: [.text("hi")])]
        let sent = await h.vm.requestHistory()
        XCTAssertTrue(String(describing: sent).contains(CheckoutHold.resumed.prefix(60)))
        XCTAssertFalse(String(describing: sent).contains("shop.example.com"))
        model.close()
        XCTAssertFalse(h.vm.checkoutHold, "the chat's own tabs are free")

        // The chat's model is made anew (evicted), and borrows the same live tabs.
        let again = AIChatViewModel()
        let second = BrowserAskModel(pool: pool, target: .home, ui: ui, bookmarks: bookmarks, history: history, loadVM: { _ in again })
        await second.open()
        XCTAssertTrue(again.checkoutHold)
        let stillRefused = await again.runEditorTool(name: BrowserAsk.toolName, argumentsJSON: Self.listTabs)
        XCTAssertEqual(stillRefused.text, CheckoutHold.notRun)
        second.close()

        await model.open()
        XCTAssertTrue(h.vm.checkoutHold)
        h.provider.script(.reply(S.text("Good") + [S.endTurn]))
        h.vm.inputText = "yes, I paid"
        h.vm.send(byPerson: true)
        XCTAssertFalse(h.vm.checkoutHold)
        let finished = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        let runs = await h.vm.runEditorTool(name: BrowserAsk.toolName, argumentsJSON: Self.listTabs)
        XCTAssertTrue(runs.success, runs.text)
    }

    /// An ordinary chat on the Home tabs: its `browser_use` is refused, and what the person said there about its own
    /// tabs' checkout says nothing about this one.
    func testAnotherChatOnTheHomeTabsIsRefused() async {
        let model = makeModel(.home)
        await model.open()
        _ = await tap(.openInBrowser(checkout))
        model.close()

        let other = AIChatViewModel(), provider = h.provider
        other.sessionId = await h.fx.makeSession(modelId: h.entries[0].model.id, title: "Other chat")
        other.titleGenAttempts = 3
        other.kernelStatus = .booted
        other.agentProviderOverride = { _ in provider }
        other.showCheckout(checkout)
        other.isProcessing = true
        other.inputText = "I paid the other shop"
        other.enqueuePrompt(byPerson: true)
        other.borrowBrowserPool(pool)
        h.provider.script(.reply(S.tool("b1", "browser_use", ["action": "get_page_info"]) + [S.toolUse]),
                          .reply(S.text("done") + [S.endTurn]))
        await other.drainQueuedPrompts()
        other.isProcessing = false
        XCTAssertTrue(other.checkoutHold)
        XCTAssertTrue(pool.checkoutHold)
        let told = String(describing: h.provider.requests.last?.messages.last?.parts ?? [])
        XCTAssertTrue(told.contains("Not run: "), told)
        XCTAssertFalse(told.contains("shop.example.com"))
        other.returnBrowserPool(pool)
        for t in other.ownBrowserTabPool.tabs { _ = other.ownBrowserTabPool.closeTab(id: t.id) }
    }

    // MARK: A reply paused by a checkout goes on once the person is back

    /// The chat's reply is between two actions: it waits for the browser, with no time limit.
    private func pauseBetweenActions(_ pay: () async -> Void) async {
        h.provider.script(.stall(S.tool("p1", "char_probe", ["q": 1]) + [S.toolUse]),
                          .reply(S.text("Did you pay?") + [S.endTurn]))
        h.vm.inputText = "buy it"
        h.vm.send()
        let started = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 1 && self.h.vm.isProcessing }
        XCTAssertTrue(started)
        await pay()
        h.provider.releaseStalls()
        let waiting = await h.waitUntil(timeout: 20) { self.h.vm.takeoverContinuation != nil }
        XCTAssertTrue(waiting)
    }

    private func makeChatModel() -> BrowserAskModel {
        let model = BrowserAskModel(pool: h.vm.browserTabPool, target: .chat(h.vm), ui: ui, bookmarks: bookmarks, history: history)
        self.model = model
        return model
    }

    /// Paid from the chat, then the browser's Ask button for the first time.
    func testAFirstOpenOfThePanelResumesThePausedReply() async {
        await pauseBetweenActions { h.vm.showCheckout(checkout) }
        let model = makeChatModel()
        await model.open()
        let finished = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertTrue(model.isShowing)
        XCTAssertTrue(h.vm.checkoutHold)
    }

    /// Paid from the panel, then away to a bank's app: the session closes, the reply stays paused, and what the person
    /// writes on return is answered and ends the hold.
    func testAPanelOpenedAgainAfterLeavingTheAppResumesThePausedReply() async {
        let model = makeChatModel()
        await model.open()
        await pauseBetweenActions {
            let result = await tap(.openInBrowser(checkout))
            XCTAssertEqual(result, .opened)
        }
        model.session?.close() // as on didEnterBackground
        XCTAssertFalse(model.isOpen)
        XCTAssertTrue(h.vm.isProcessing)
        h.provider.script(.reply(S.text("Thanks") + [S.endTurn]))
        h.vm.inputText = "I paid"
        h.vm.enqueuePrompt(byPerson: true)
        XCTAssertTrue(h.vm.checkoutHold)
        await model.open()
        let finished = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 3 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertTrue(h.vm.promptQueue.isEmpty)
        XCTAssertFalse(h.vm.checkoutHold)
    }

    /// The chat's screen was made anew (iPhone Duo opened, or the person went elsewhere) and its browser went with the
    /// old one, whose sheet may never report closing. With its browser still up, the reply keeps waiting.
    func testAChatScreenWithoutItsBrowserResumesThePausedReply() async throws {
        await pauseBetweenActions { h.vm.showCheckout(checkout) }
        let window = UIWindow(frame: UIScreen.main.bounds)
        defer { window.isHidden = true; window.rootViewController = nil }
        func show(browserOpen: Bool) {
            window.rootViewController = UIHostingController(rootView: Color.clear.modifier(
                RichBlockActionBinding(vm: h.vm, browserOpen: browserOpen, openURL: { _ in }, openInBrowser: { _ in true })))
            window.makeKeyAndVisible()
        }
        show(browserOpen: true)
        let appeared = await h.waitUntil { self.h.vm.richBlockOpenInBrowser != nil }
        XCTAssertTrue(appeared)
        XCTAssertNotNil(h.vm.takeoverContinuation)
        show(browserOpen: false)
        let finished = await h.waitUntil(timeout: 20) { self.h.provider.requests.count == 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertTrue(h.vm.checkoutHold)
    }

    // MARK: Suggestions

    /// No form and one tab: Summarize, Add to favorites, Find. A form and two tabs: all five. A favorite hides its row.
    func testSuggestionsFollowPage() async throws {
        let model = makeModel(.home)
        await model.open()
        let host = try XCTUnwrap(model.host)
        try await loadPage(tab: 1, "<p>Plain page</p>", url: "https://example.com/plain")
        await host.refreshSuggestions()
        XCTAssertEqual(host.state.suggestions.map(\.id), ["summarize", "addFavorite", "find"])
        XCTAssertEqual(host.state.suggestions.map(\.symbol), ["doc.text.magnifyingglass", "star", "magnifyingglass"])

        try await loadPage(tab: 1, "<form><input name=name><input type=email name=mail></form>",
                           url: "https://example.com/form")
        pool.createTab(id: 2, inUse: false, restore: false)
        await host.refreshSuggestions()
        XCTAssertEqual(host.state.suggestions.map(\.id), ["summarize", "fillForm", "addFavorite", "find", "closeOtherTabs"])
        XCTAssertEqual(host.state.suggestions.first { $0.id == "fillForm" }?.symbol, "pencil.and.list.clipboard")
        XCTAssertEqual(host.state.suggestions.first { $0.id == "closeOtherTabs" }?.symbol, "xmark.square")
        XCTAssertFalse(host.state.suggestions.contains { $0.prompt.isEmpty })
        XCTAssertEqual(host.state.suggestions.filter { !$0.sends }.map(\.id), ["find"],
                       "Find needs a search term: it fills the composer instead of sending")

        bookmarks.add(url: try XCTUnwrap(pool.tab(1)?.manager.currentURL), title: "Form")
        await host.refreshSuggestions()
        XCTAssertFalse(host.state.suggestions.contains { $0.id == "addFavorite" }, "already a favorite")
    }

    /// Loads `html` into `tab` and waits until it is up, with `url` as its address.
    private func loadPage(tab id: Int, _ html: String, url: String) async throws {
        let manager = try XCTUnwrap(pool.tab(id)?.manager)
        let token = "p" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        manager.webView.loadHTMLString(html + "<p id=\(token)>ready</p>", baseURL: nil)
        var ready = false
        for _ in 0..<100 where !ready {
            try await Task.sleep(nanoseconds: 50_000_000)
            ready = ((try? await manager.webView.evaluateJavaScript("document.getElementById('\(token)') !== null")) as? Bool) == true
        }
        XCTAssertTrue(ready, "the local page loaded")
        manager.currentURL = url
        manager.committedURL = URL(string: url)
    }
}
