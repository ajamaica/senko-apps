import XCTest
@testable import Senko

/// Stands in for the browser sheet: records the find and zoom requests and lends a page selection.
@MainActor
final class FakeBrowserHostUI: BrowserHostUI {
    private(set) var finds: [String] = []
    private(set) var zooms: [Int] = []
    var selection: String?

    func showFind(_ text: String) { finds.append(text) }
    func setZoom(_ percent: Int) { zooms.append(percent) }
    var pageSelection: String? { get async { selection } }
}

/// The Browser as a `ChatEditorHost` (spec §4.1, §4.3): the context note, the `senko_browser` actions on a real pool of
/// `about:blank` tabs (no page loads but `open`'s), stores in a temporary folder, and the closed-browser stub.
@MainActor
final class BrowserEditorHostTests: XCTestCase {
    private var pool: BrowserTabPool!
    private var ui: FakeBrowserHostUI!
    private var host: BrowserEditorHost!
    private var bookmarks: BrowserBookmarkStore!
    private var history: BrowserHistoryStore!
    private var folder: URL!
    private var confirmer: FakeBrowserConfirmer!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserEditorHostTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        bookmarks = BrowserBookmarkStore(fileURL: folder.appendingPathComponent("bookmarks.json"))
        history = BrowserHistoryStore(fileURL: folder.appendingPathComponent("history.json"))
        pool = BrowserTabPool()
        confirmer = FakeBrowserConfirmer(.allowed)
        pool.confirmer = confirmer
        pool.createTab(id: 1, inUse: false, restore: false)
        pool.createTab(id: 2, inUse: false, restore: false)
        pool.selectedTabId = 2
        ui = FakeBrowserHostUI()
        host = BrowserEditorHost(pool: pool, bookmarks: bookmarks, history: history, ui: ui)
    }

    override func tearDown() async throws {
        host?.release()
        for t in pool?.tabs ?? [] { _ = pool.closeTab(id: t.id) }
        EditorDocumentCatalog.reset()
        if let folder { try? FileManager.default.removeItem(at: folder) }
        host = nil; pool = nil; confirmer = nil; ui = nil; bookmarks = nil; history = nil
    }

    private func call(_ args: [String: Any]) async throws -> EditorHostToolResult {
        let data = try JSONSerialization.data(withJSONObject: args)
        return await host.handle(name: BrowserAsk.toolName, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    private func page(_ id: Int, _ url: String, _ title: String) throws {
        let manager = try XCTUnwrap(pool.tab(id)?.manager)
        manager.currentURL = url
        manager.pageTitle = title
    }

    // MARK: Lifetime

    func testFollowsVisibleTabWhileAttached() {
        XCTAssertTrue(pool.followsVisibleTab)
        XCTAssertEqual(host.documentRef, DocumentRef(kind: "browser", id: "home", name: "Browser"))
        XCTAssertEqual(BrowserEditorHost.documentRef.json, #"{"kind":"browser","id":"home","name":"Browser"}"#)
        XCTAssertEqual(host.tools.map(\.name), [BrowserAsk.toolName])
        XCTAssertEqual(host.promptSection, BrowserAsk.promptSection)
        host.release()
        XCTAssertFalse(pool.followsVisibleTab)
    }

    /// The engine holds the host for its run's end: a message that starts or ends after the release is a no-op.
    func testMessageAfterReleaseIsSafe() async throws {
        host.release()
        host.beginMessage()
        host.endMessage(.completed)
        host.endMessage(.stopped)
        let result = try await call(["action": "list_tabs"])
        XCTAssertEqual(result.text, BrowserAsk.Refusal.closed)
        XCTAssertFalse(result.success)
        let note = await host.contextNote()
        XCTAssertEqual(note, BrowserAsk.Note.closed)
        XCTAssertFalse(pool.followsVisibleTab)
    }

    // MARK: Context note

    func testContextNoteNamesCurrentFrontTab() async throws {
        try page(1, "https://example.com/one", "One")
        try page(2, "https://www.senko.dev/two", "Two")
        var lines = await host.contextNote().components(separatedBy: "\n")
        XCTAssertTrue(lines[0].hasPrefix("Front tab 2:"), lines[0])
        XCTAssertEqual(lines[0], "Front tab 2: Two — https://www.senko.dev/two")
        XCTAssertEqual(lines[1], "Open tabs (2): 1 example.com, 2 senko.dev")

        // The user switched tabs between messages: the note follows.
        pool.selectedTabId = 1
        lines = await host.contextNote().components(separatedBy: "\n")
        XCTAssertTrue(lines[0].hasPrefix("Front tab 1:"), lines[0])
        XCTAssertEqual(host.state.contextLine, AppLocalized("Browsing \("example.com")"))
    }

    func testContextNoteSelectionIsCapped() async throws {
        try page(2, "https://example.com/", "")
        ui.selection = String(repeating: "a", count: 600)
        let lines = await host.contextNote().components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Front tab 2: example.com — https://example.com/", "an empty title falls back to the host")
        XCTAssertEqual(lines.last, "Selected on the page: \"\(String(repeating: "a", count: 500))\"")
        XCTAssertEqual(lines.count, 3, "front, tabs, selection")
    }

    func testBlankTabsShowAboutBlankAndNoFrontWithoutSelection() async throws {
        var lines = await host.contextNote().components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Front tab 2: about:blank — about:blank")
        XCTAssertEqual(lines[1], "Open tabs (2): 1 about:blank, 2 about:blank")
        pool.selectedTabId = 7
        lines = await host.contextNote().components(separatedBy: "\n")
        XCTAssertEqual(lines, ["Open tabs (2): 1 about:blank, 2 about:blank"], "no front line when no tab is selected")
    }

    // MARK: Tabs

    func testCloseTabDefaultsToFront() async throws {
        try page(1, "https://example.com/", "Example")
        let result = try await call(["action": "close_tab"])
        XCTAssertTrue(result.success, result.text)
        XCTAssertEqual(pool.tabs.map(\.id), [1])
        XCTAssertTrue(result.text.contains("Front tab is now 1"), result.text)
        XCTAssertEqual(result.text, "Closed tab 2. Front tab is now 1: Example.")

        let last = try await call(["action": "close_tab", "id": 1])
        XCTAssertEqual(last.text, "Closed tab 1. No tabs are open.")
        let missing = try await call(["action": "close_tab", "id": 9])
        XCTAssertEqual(missing.text, BrowserAsk.Refusal.noSuchTab)
        XCTAssertFalse(missing.success)
    }

    /// Review Focus #3: the user switched tabs since the last message; "close this" closes the new front tab.
    func testCloseTabFollowsSwitchedFront() async throws {
        try page(2, "https://example.com/two", "Two")
        let before = await host.contextNote()
        XCTAssertTrue(before.hasPrefix("Front tab 2:"))
        pool.selectedTabId = 1
        let result = try await call(["action": "close_tab"])
        XCTAssertEqual(pool.tabs.map(\.id), [2])
        XCTAssertEqual(result.text, "Closed tab 1. Front tab is now 2: Two.")
    }

    func testPoolFailuresUseContractRefusals() async throws {
        pool.createTab(id: 3, inUse: false, restore: false)
        let full = try await call(["action": "new_tab", "url": "example.com"])
        XCTAssertEqual(full.text, BrowserAsk.Refusal.tooManyTabs)
        XCTAssertFalse(full.success)
        let fav = try await call(["action": "open_favorite", "url": "https://nope.example/", "new_tab": true])
        XCTAssertEqual(fav.text, "Nothing matched https://nope.example/.")
        let back = try await call(["action": "back"])
        XCTAssertEqual(back.text, "Tab 2 has no earlier page.")
        let forward = try await call(["action": "forward"])
        XCTAssertEqual(forward.text, "Tab 2 has no later page.")
    }

    /// Asks first (Task 7), through the pool's confirmer.
    func testCloseOtherTabsKeepsFront() async throws {
        try page(2, "https://example.com/", "Example")
        let result = try await call(["action": "close_other_tabs"])
        XCTAssertTrue(result.success, result.text)
        XCTAssertEqual(confirmer.asked, [.closeOtherTabs(count: 1)])
        XCTAssertEqual(pool.tabs.map(\.id), [2])
        XCTAssertEqual(pool.selectedTabId, 2)
        XCTAssertEqual(result.text, "Closed 1 other tabs. Front tab is 2: Example.")
    }

    func testCloseOtherTabsDeclinedKeepsTabs() async throws {
        confirmer.answer = .declined
        let result = try await call(["action": "close_other_tabs"])
        XCTAssertEqual(result.text, BrowserAsk.Outcome.declined)
        XCTAssertFalse(result.success)
        XCTAssertEqual(pool.tabs.map(\.id), [1, 2])
        confirmer.answer = .unanswered
        let unanswered = try await call(["action": "close_other_tabs"])
        XCTAssertEqual(unanswered.text, BrowserAsk.Outcome.unanswered)
        XCTAssertFalse(unanswered.success)
        XCTAssertEqual(pool.tabs.map(\.id), [1, 2])
    }

    /// With no other tab there is nothing to close, so nothing to ask.
    func testCloseOtherTabsAloneDoesNotAsk() async throws {
        _ = pool.closeTab(id: 1)
        let result = try await call(["action": "close_other_tabs"])
        XCTAssertTrue(result.success, result.text)
        XCTAssertTrue(confirmer.asked.isEmpty)
    }

    /// M1: the tabs change while the card is up: it asks once more for what is open now.
    func testCloseOtherTabsAsksAgainWhenTabsChange() async throws {
        var opened = false
        confirmer.onConfirm = { [unowned self] _ in
            guard !opened else { return }
            opened = true
            _ = pool.newTab(url: nil, forAgent: false)
            pool.selectedTabId = 2
        }
        let result = try await call(["action": "close_other_tabs"])
        XCTAssertTrue(result.success, result.text)
        XCTAssertEqual(confirmer.asked, [.closeOtherTabs(count: 1), .closeOtherTabs(count: 2)])
        XCTAssertEqual(pool.tabs.map(\.id), [2])
    }

    /// M1: a second change is declined, and nothing closes.
    func testCloseOtherTabsDeclinesAfterSecondChange() async throws {
        confirmer.onConfirm = { [unowned self] _ in pool.selectedTabId = pool.selectedTabId == 2 ? 1 : 2 }
        let result = try await call(["action": "close_other_tabs"])
        XCTAssertEqual(result.text, BrowserAsk.Outcome.declined)
        XCTAssertFalse(result.success)
        XCTAssertEqual(confirmer.asked, [.closeOtherTabs(count: 1), .closeOtherTabs(count: 1)])
        XCTAssertEqual(pool.tabs.map(\.id), [1, 2], "nothing closed")
    }

    /// I2: only http and https pages open; a javascript: address that slips past the resolver is refused.
    func testNonWebAddressesAreRefused() async throws {
        let script = "javascript:document.forms[0].requestSubmit()//://"
        let opened = try await call(["action": "open", "url_or_query": script])
        XCTAssertEqual(opened.text, BrowserAsk.Refusal.badUrl)
        XCTAssertFalse(opened.success)
        let tab = try await call(["action": "new_tab", "url": script])
        XCTAssertEqual(tab.text, BrowserAsk.Refusal.badUrl)
        XCTAssertEqual(pool.tabs.count, 2, "no tab opened")
        let file = try await call(["action": "open", "url_or_query": "file:///etc/passwd"])
        XCTAssertEqual(file.text, BrowserAsk.Refusal.badUrl)
        let stored = "javascript:void(0)"
        bookmarks.add(url: stored, title: "Bad")
        let favorite = try await call(["action": "open_favorite", "url": stored])
        XCTAssertEqual(favorite.text, BrowserAsk.Refusal.badUrl)
        history.record(url: stored, title: "Bad")
        let visited = try await call(["action": "open_history", "url": stored])
        XCTAssertEqual(visited.text, BrowserAsk.Refusal.badUrl)
        XCTAssertNil(pool.tab(2)?.manager.lastRequestedURL, "nothing was loaded")
        XCTAssertNil(pool.tab(1)?.manager.lastRequestedURL)
    }

    func testClearHistoryAsks() async throws {
        history.record(url: "https://example.com/a", title: "A")
        let result = try await call(["action": "clear_history"])
        XCTAssertEqual(result.text, BrowserAsk.Outcome.clearHistory)
        XCTAssertTrue(result.success)
        XCTAssertEqual(confirmer.asked, [.clearHistory])
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testClearHistoryDeclinedKeepsHistory() async throws {
        history.record(url: "https://example.com/a", title: "A")
        confirmer.answer = .declined
        let result = try await call(["action": "clear_history"])
        XCTAssertEqual(result.text, BrowserAsk.Outcome.declined)
        XCTAssertFalse(result.success)
        XCTAssertEqual(history.entries.map(\.url), ["https://example.com/a"])
    }

    func testClearBrowsingDataAsks() async throws {
        history.record(url: "https://example.com/a", title: "A")
        let result = try await call(["action": "clear_browsing_data"])
        XCTAssertEqual(result.text, BrowserAsk.Outcome.clearBrowsingData)
        XCTAssertTrue(result.success)
        XCTAssertEqual(confirmer.asked, [.clearData])
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testClearBrowsingDataDeclinedKeepsData() async throws {
        history.record(url: "https://example.com/a", title: "A")
        confirmer.answer = .unanswered
        let result = try await call(["action": "clear_browsing_data"])
        XCTAssertEqual(result.text, BrowserAsk.Outcome.unanswered)
        XCTAssertFalse(result.success)
        XCTAssertEqual(history.entries.map(\.url), ["https://example.com/a"])
    }

    func testSwitchAndListTabs() async throws {
        try page(1, "https://example.com/", "Example")
        let switched = try await call(["action": "switch_tab", "id": "1"])
        XCTAssertEqual(switched.text, "Switched to tab 1: Example.")
        XCTAssertEqual(pool.selectedTabId, 1)
        let missing = try await call(["action": "switch_tab"])
        XCTAssertEqual(missing.text, "switch_tab needs id.")
        let list = try await call(["action": "list_tabs"])
        XCTAssertTrue(list.text.hasPrefix("2 open tabs. Front tab 1.\n"), list.text)
        XCTAssertTrue(list.text.contains("Tab 1: Example — https://example.com/"), list.text)
    }

    // MARK: Navigation

    func testOpenResolvesQueryLikeAddressBar() async throws {
        let search = try await call(["action": "open", "url_or_query": "senko browser"])
        XCTAssertTrue(search.success, search.text)
        let expected = try XCTUnwrap(BrowserInputResolver.searchURL(for: "senko browser"))
        XCTAssertEqual(pool.tab(2)?.manager.lastRequestedURL, expected)
        XCTAssertEqual(search.text, "Opened \(expected.absoluteString) in tab 2: google.com.")

        _ = try await call(["action": "open", "url_or_query": "example.com"])
        XCTAssertEqual(pool.tab(2)?.manager.lastRequestedURL?.absoluteString, "https://example.com")
        XCTAssertNil(pool.tab(1)?.manager.lastRequestedURL, "only the front tab navigates")

        let missing = try await call(["action": "open"])
        XCTAssertEqual(missing.text, "open needs url_or_query.")
    }

    // MARK: Favorites and history

    func testFavoritesRoundTrip() async throws {
        try page(2, "https://example.com/a", "Example A")
        let added = try await call(["action": "add_favorite"])
        XCTAssertEqual(added.text, "Added Example A (https://example.com/a) to favorites.")
        XCTAssertEqual(bookmarks.bookmarks.map(\.url), ["https://example.com/a"])

        let list = try await call(["action": "list_favorites"])
        XCTAssertTrue(list.text.hasPrefix("1 favorites.\n"), list.text)
        XCTAssertTrue(list.text.contains("Example A — https://example.com/a"), list.text)

        let words = try await call(["action": "add_favorite", "url": "my favourite recipes"])
        XCTAssertEqual(words.text, BrowserAsk.Refusal.badUrl, "add_favorite takes an address, not search words")
        let byHost = try await call(["action": "add_favorite", "url": "example.org", "title": "Org"])
        XCTAssertEqual(byHost.text, "Added Org (https://example.org) to favorites.")
        _ = try await call(["action": "remove_favorite", "url": "https://example.org/"])

        let unknown = try await call(["action": "remove_favorite", "url": "https://nope.example/"])
        XCTAssertEqual(unknown.text, "Nothing matched https://nope.example/.")
        let removed = try await call(["action": "remove_favorite", "url": "https://example.com/a"])
        XCTAssertEqual(removed.text, "Removed https://example.com/a from favorites.")
        XCTAssertTrue(bookmarks.bookmarks.isEmpty)
    }

    func testSearchHistory() async throws {
        history.record(url: "https://example.com/recipes", title: "Pasta recipes")
        history.record(url: "https://news.example.org/", title: "Morning news")
        XCTAssertEqual(history.search("pasta", days: nil).map(\.title), ["Pasta recipes"])
        XCTAssertEqual(history.search("NEWS example", days: 1).map(\.title), ["Morning news"])

        let result = try await call(["action": "search_history", "query": "pasta"])
        XCTAssertEqual(result.text, "1 history matches.\nPasta recipes — https://example.com/recipes")
        let missing = try await call(["action": "search_history"])
        XCTAssertEqual(missing.text, "search_history needs query.")
    }

    // MARK: Page

    func testFindAndZoomGoToUI() async throws {
        let found = try await call(["action": "find", "text": "hello"])
        XCTAssertEqual(ui.finds, ["hello"])
        XCTAssertEqual(found.text, "Found 0 matches for \"hello\" on the page.")

        let zoomed = try await call(["action": "zoom", "percent": 150])
        XCTAssertEqual(ui.zooms, [150])
        XCTAssertEqual(zoomed.text, "Set zoom to 150% on tab 2.")
    }

    /// Loads `html` into the front tab (2) and waits until that page, not the one before, is up.
    private func loadPage(_ html: String) async throws {
        let webView = try XCTUnwrap(pool.tab(2)?.manager.webView)
        let token = "p" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        webView.loadHTMLString(html + "<p id=\(token)>ready</p>", baseURL: nil)
        var ready = false
        for _ in 0..<100 where !ready {
            try await Task.sleep(nanoseconds: 50_000_000)
            ready = ((try? await webView.evaluateJavaScript("document.getElementById('\(token)') !== null")) as? Bool) == true
        }
        XCTAssertTrue(ready, "the local page loaded")
    }

    private func noteHasForm() async -> Bool {
        await host.contextNote().components(separatedBy: "\n").contains(BrowserAsk.Note.form)
    }

    /// The page scripts on a local page: find counts matches ignoring case.
    func testFindCountsMatches() async throws {
        try await loadPage("<p>Hello hello HELLO there</p>")
        let found = try await call(["action": "find", "text": "hello"])
        XCTAssertEqual(found.text, "Found 3 matches for \"hello\" on the page.")
        let hasForm = await noteHasForm()
        XCTAssertFalse(hasForm)
    }

    /// contextNote `_formRule`: a lone search form isn't a form; two fields, or a password, is.
    func testNoteFormLineSkipsLoneSearch() async throws {
        try await loadPage("<form role=search><input name=q><button>Go</button></form>")
        var hasForm = await noteHasForm()
        XCTAssertFalse(hasForm, "role=search")
        try await loadPage("<form><input type=search name=q></form>")
        hasForm = await noteHasForm()
        XCTAssertFalse(hasForm, "one search field")
        try await loadPage("<form><input name=name><input type=email name=mail></form>")
        hasForm = await noteHasForm()
        XCTAssertTrue(hasForm, "two fields")
        try await loadPage("<form><input type=password name=pw></form>")
        hasForm = await noteHasForm()
        XCTAssertTrue(hasForm, "a password field")
        try await loadPage("<form><input name=card autocomplete='billing cc-number'></form>")
        hasForm = await noteHasForm()
        XCTAssertTrue(hasForm, "a payment field")
    }

    /// results `_fillFormRule`: the fill_form line, then the problems line when a field wasn't filled; never a submit.
    func testFillFormResultLines() async throws {
        try await loadPage("""
            <form onsubmit="document.title='submitted'; return false">
            <label for=e>Email</label><input id=e name=email>
            <label for=p>Password</label><input id=p type=password name=pw>
            <input id=c name=cardnumber placeholder="Card number">
            <button>Send</button></form>
            """)
        let fields = #"[{"field":"Email","value":"ada@example.com"},{"field":"Password","value":"x"},"#
            + #"{"field":"Card number","value":"4242"},{"field":"Phone","value":"555"}]"#
        let result = try await call(["action": "fill_form", "fields": fields])
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.text, """
            Filled 1 fields: Email. Not submitted.
            Not filled: Password is a password field, which I can't fill. Ask the user to type it. \
            Card number is a payment card field, which I can't fill. Ask the user to enter them. No field matched Phone.
            """)
        let webView = try XCTUnwrap(pool.tab(2)?.manager.webView)
        let value = try await webView.evaluateJavaScript("document.getElementById('e').value + '|' + document.title")
        XCTAssertEqual(value as? String, "ada@example.com|")

        let none = try await call(["action": "fill_form", "fields": [["field": "Phone", "value": "555"]]])
        XCTAssertFalse(none.success)
        XCTAssertEqual(none.text, "Filled 0 fields: . Not submitted.\nNot filled: No field matched Phone.")
    }

    /// Final review I2: fill_form runs in the tab's serial gate, so it waits behind an action holding the tab (one
    /// whose card is up) instead of changing that form's fields under the card.
    func testFillFormWaitsBehindHeldGate() async throws {
        try await loadPage("<form><input id=e name=email><input name=other></form>")
        guard case .acquired(let link) = await pool.serialGate.enter(2, waitingUpTo: 1) else {
            return XCTFail("the gate was free")
        }
        let fields = #"[{"field":"email","value":"ada@example.com"}]"#
        let fill = Task { try await self.call(["action": "fill_form", "fields": fields]) }
        try await Task.sleep(nanoseconds: 600_000_000)
        let webView = try XCTUnwrap(pool.tab(2)?.manager.webView)
        let before = try await webView.evaluateJavaScript("document.getElementById('e').value") as? String
        XCTAssertEqual(before, "", "the fill waits while the tab is held")
        pool.serialGate.release(link, tabId: 2)
        let result = try await fill.value
        XCTAssertTrue(result.success, result.text)
        XCTAssertEqual(result.text, "Filled 1 fields: email. Not submitted.")
        let after = try await webView.evaluateJavaScript("document.getElementById('e').value") as? String
        XCTAssertEqual(after, "ada@example.com")
    }

    // MARK: Greptile r1 (P1: a closed panel changes nothing)

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition())
    }

    /// A fill_form waiting behind a held gate, then the panel closes, then the gate opens: the closed answer, nothing
    /// filled.
    func testFillFormReleasedWhileWaitingFillsNothing() async throws {
        try await loadPage("<form><input id=e name=email><input name=other></form>")
        guard case .acquired(let link) = await pool.serialGate.enter(2, waitingUpTo: 1) else {
            return XCTFail("the gate was free")
        }
        let fields = #"[{"field":"email","value":"ada@example.com"}]"#
        let fill = Task { try await self.call(["action": "fill_form", "fields": fields]) }
        try await Task.sleep(nanoseconds: 300_000_000)
        host.release()
        pool.serialGate.release(link, tabId: 2)
        let result = try await fill.value
        XCTAssertEqual(result.text, BrowserAsk.Refusal.closed)
        XCTAssertFalse(result.success)
        let webView = try XCTUnwrap(pool.tab(2)?.manager.webView)
        let after = try await webView.evaluateJavaScript("document.getElementById('e').value") as? String
        XCTAssertEqual(after, "", "nothing was filled")
    }

    /// clear_history with its card up, then the panel closes, then Allow: the closed answer, history kept.
    func testClearHistoryAllowedAfterReleaseClearsNothing() async throws {
        history.record(url: "https://example.com/a", title: "A")
        let gated = GatedBrowserConfirmer()
        pool.confirmer = gated
        let run = Task { try await self.call(["action": "clear_history"]) }
        try await until { gated.isWaiting }
        host.release()
        gated.answer(.allowed)
        let result = try await run.value
        XCTAssertEqual(result.text, BrowserAsk.Refusal.closed)
        XCTAssertFalse(result.success)
        XCTAssertEqual(history.entries.map(\.url), ["https://example.com/a"])
    }

    /// The same for clear_browsing_data: history (cleared first by that action) is kept.
    func testClearBrowsingDataAllowedAfterReleaseClearsNothing() async throws {
        history.record(url: "https://example.com/a", title: "A")
        let gated = GatedBrowserConfirmer()
        pool.confirmer = gated
        let run = Task { try await self.call(["action": "clear_browsing_data"]) }
        try await until { gated.isWaiting }
        host.release()
        gated.answer(.allowed)
        let result = try await run.value
        XCTAssertEqual(result.text, BrowserAsk.Refusal.closed)
        XCTAssertEqual(history.entries.map(\.url), ["https://example.com/a"])
    }

    /// The same for close_other_tabs: every tab stays open.
    func testCloseOtherTabsAllowedAfterReleaseKeepsTabs() async throws {
        let gated = GatedBrowserConfirmer()
        pool.confirmer = gated
        let run = Task { try await self.call(["action": "close_other_tabs"]) }
        try await until { gated.isWaiting }
        host.release()
        gated.answer(.allowed)
        let result = try await run.value
        XCTAssertEqual(result.text, BrowserAsk.Refusal.closed)
        XCTAssertEqual(pool.tabs.map(\.id), [1, 2])
    }

    func testFillFormBadFields() async throws {
        for fields: Any in ["[]", "not json", "{\"field\":\"a\"}", [Any](), [["value": "x"]], 3] {
            let result = try await call(["action": "fill_form", "fields": fields])
            XCTAssertEqual(result.text, BrowserAsk.Refusal.badFields, "\(fields)")
            XCTAssertFalse(result.success)
        }
        let missing = try await call(["action": "fill_form"])
        XCTAssertEqual(missing.text, BrowserAsk.Refusal.badFields)
    }

    func testZoomOutOfRangeRefuses() async throws {
        let result = try await call(["action": "zoom", "percent": 20])
        XCTAssertEqual(result.text, BrowserAsk.Refusal.zoomRange)
        XCTAssertFalse(result.success)
        XCTAssertEqual(ui.zooms, [])
    }

    func testUnknownActionRefuses() async throws {
        for args: [String: Any] in [["action": "dance"], [:]] {
            let result = try await call(args)
            XCTAssertEqual(result.text, BrowserAsk.Refusal.unknownAction)
            XCTAssertFalse(result.success)
        }
    }

    func testSiteModeSwitchesAllTabs() async throws {
        let defaults = SyncDefaultsSnapshot(keys: [BrowserTabPool.profileKey, BrowserTabPool.customUserAgentKey])
        defer { defaults.restore() }
        let result = try await call(["action": "set_site_mode", "mode": "desktop"])
        XCTAssertEqual(result.text, "Switched all tabs to desktop sites and reloaded them.")
        XCTAssertEqual(pool.userAgentProfile, .desktopSafari)
        let bad = try await call(["action": "set_site_mode", "mode": "tv"])
        XCTAssertEqual(bad.text, "set_site_mode needs mode.")
    }

    // MARK: Chat list

    func testStubWhenClosed() {
        EditorDocumentCatalog.reset()
        var opened = 0
        BrowserEditorDocuments.register(openHome: { opened += 1; return true })
        XCTAssertEqual(EditorDocumentCatalog.stubTools(for: "browser").map(\.name), ["senko_browser"])
        XCTAssertEqual(EditorDocumentCatalog.stubText(forTool: "senko_browser"), BrowserAsk.Refusal.closed)
        XCTAssertTrue(EditorDocumentCatalog.open(BrowserEditorHost.documentRef))
        XCTAssertFalse(EditorDocumentCatalog.open(DocumentRef(kind: "browser", id: "other", name: "Browser")))
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(DocumentSessionRow.symbol(for: "browser"), "globe")
        XCTAssertEqual(String(localized: DocumentSessionRow.appName(for: "browser")), String(localized: "Browser"))
    }
}

/// The Browser chat while the browser is closed: the engine's stub path answers `refusals.closed`.
@MainActor
final class BrowserStubToolTests: XCTestCase {
    private var h: AgentLoopHarness!

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        EditorDocumentCatalog.reset()
        BrowserEditorDocuments.register(openHome: { true })
    }

    override func tearDown() async throws {
        EditorDocumentCatalog.reset()
        await h.stop()
        h = nil
    }

    func testClosedBrowserStubAnswersClosed() async {
        h.vm.documentRef = BrowserEditorHost.documentRef
        XCTAssertNil(h.vm.editorHost)
        XCTAssertTrue(h.vm.editorToolNames.contains(BrowserAsk.toolName))
        let result = await h.vm.runEditorTool(name: BrowserAsk.toolName, argumentsJSON: #"{"action":"list_tabs"}"#)
        XCTAssertEqual(result.text, BrowserAsk.Refusal.closed)
        XCTAssertFalse(result.success)
    }
}
