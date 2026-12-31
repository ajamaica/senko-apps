import Combine
import Foundation

private let logger = AppLogger(category: "BrowserEditorHost")

/// What the browser sheet does for the host: the find bar, the zoom and the user's text selection on the page.
/// `BrowserSheetView` implements it.
@MainActor
protocol BrowserHostUI: AnyObject {
    /// Shows the find bar with `text` and highlights the matches.
    func showFind(_ text: String)
    /// Sets the front tab's zoom (50 to 300).
    func setZoom(_ percent: Int)
    /// The text the user selected on the front page, if any.
    var pageSelection: String? { get async }
}

/// Ask Senko in the Browser (spec 2026-11-25 §4.1, §4.3): an open browser as a `ChatEditorHost`. It offers
/// `senko_browser`, the prompt section and a per-request note naming the front tab (read when the note is made, so a tab
/// the user switched to between messages is the one meant), and runs each action on the pool's tabs, the bookmark store
/// and the history store. While a host is attached its pool follows the visible tab (`followsVisibleTab`), so
/// `browser_use` drives the tab the user sees; `release()` gives that back.
///
/// `clear_history`, `clear_browsing_data` and `close_other_tabs` ask first through the pool's confirmer, like the
/// pool's own guarded actions (spec §4.4); `fill_form` never submits, so it doesn't ask.
/// Android twin: browser/ask/BrowserEditorHost.kt.
@MainActor
final class BrowserEditorHost: ChatEditorHost {
    static let documentRef = DocumentRef(kind: "browser", id: "home", name: "Browser")

    /// What the Ask Senko panel shows: "Browsing example.com".
    let state: EditorPanelState
    private weak var pool: BrowserTabPool?
    private let bookmarks: BrowserBookmarkStore
    private let history: BrowserHistoryStore
    private weak var ui: BrowserHostUI?
    /// `release()` ran: the host answers as a closed browser and never touches the pool again.
    private(set) var released = false
    /// `released`, for the nonisolated deinit's check only.
    nonisolated(unsafe) private var releasedForDeinit = false
    private var subscriptions: Set<AnyCancellable> = []

    /// The host each pool follows the visible tab for, so an older host's release can't turn it off under a newer one.
    private static var followers: [ObjectIdentifier: ObjectIdentifier] = [:]

    static let scriptDeadline = TimeInterval(BrowserAsk.Limits.scriptDeadlineSeconds)
    /// How long fill_form waits for the tab's serial gate: as long as a `browser_use` action does.
    static let fillGateWait: TimeInterval = BrowserTabPool.serialWaitSeconds

    init(pool: BrowserTabPool, bookmarks: BrowserBookmarkStore = .shared, history: BrowserHistoryStore = .shared,
         ui: BrowserHostUI) {
        self.pool = pool
        self.bookmarks = bookmarks
        self.history = history
        self.ui = ui
        state = EditorPanelState()
        pool.followsVisibleTab = true
        Self.followers[ObjectIdentifier(pool)] = ObjectIdentifier(self)
        observeFrontTab(pool)
        observeSuggestions(pool)
    }

    /// The panel is going away: the pool stops following the visible tab (unless a newer host took it), and every later
    /// call, note and message start or end is a safe no-op or the closed answer. Safe to call more than once.
    func release() {
        guard !released else { return }
        released = true
        releasedForDeinit = true
        subscriptions.removeAll()
        if let pool, Self.followers[ObjectIdentifier(pool)] == ObjectIdentifier(self) {
            pool.followsVisibleTab = false
            Self.followers[ObjectIdentifier(pool)] = nil
        }
    }

    /// The owner (the browser sheet, Task 9) must call `release()` first: otherwise the pool keeps following the visible
    /// tab after the panel is gone.
    deinit {
        guard !releasedForDeinit else { return }
        logger.error("BrowserEditorHost deallocated without release(); the pool still follows the visible tab")
        #if DEBUG
        assertionFailure("BrowserEditorHost deallocated without release()")
        #endif
    }

    /// The live pool, or nil once released or gone.
    private var livePool: BrowserTabPool? { released ? nil : pool }

    // MARK: ChatEditorHost

    var documentRef: DocumentRef { Self.documentRef }
    var tools: [AgentToolDefinition] { [BrowserAsk.tool] }
    var promptSection: String { BrowserAsk.promptSection }

    /// Front, tabs, form, then selection, one per line; read now, never stored.
    func contextNote() async -> String {
        guard let pool = livePool else { return BrowserAsk.Note.closed }
        refreshContextLine()
        var lines: [String] = []
        let front = pool.tab(pool.selectedTabId)?.manager
        if let front {
            lines.append(BrowserAsk.fill(BrowserAsk.Note.front, [
                "id": String(pool.selectedTabId), "title": title(front), "url": address(front),
                "loading": front.isLoading ? BrowserAsk.Note.loading : "",
            ]))
        }
        let entries = pool.tabs.prefix(BrowserAsk.Limits.tabsCap).map { "\($0.id) \(host(address($0.manager)))" }
        let more = pool.tabs.count > BrowserAsk.Limits.tabsCap ? BrowserAsk.Note.moreTabs : ""
        lines.append(BrowserAsk.fill(BrowserAsk.Note.tabs, [
            "count": String(pool.tabs.count), "list": entries.joined(separator: ", ") + more,
        ]))
        if let front, await hasForm(front) { lines.append(BrowserAsk.Note.form) }
        if let selection = await ui?.pageSelection?.trimmingCharacters(in: .whitespacesAndNewlines), !selection.isEmpty {
            let quoted = BrowserAsk.prefixUTF16(selection, BrowserAsk.Limits.selectionCap)
            lines.append(BrowserAsk.fill(BrowserAsk.Note.selection, ["text": quoted]))
        }
        return lines.joined(separator: "\n")
    }

    /// Nothing to hold or squash per message yet; safe at any time, also after `release()` (the engine keeps the host
    /// for its run's end).
    func beginMessage() {}
    func endMessage(_ outcome: EditorMessageOutcome) {}

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        guard name == BrowserAsk.toolName else { return refuse(BrowserAsk.Refusal.unknownAction) }
        guard let pool = livePool else { return refuse(BrowserAsk.Refusal.closed) }
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8))) as? [String: Any] ?? [:]
        let action = string(args["action"]) ?? ""
        guard !Self.storeActions.contains(action) else { return await perform(action, args, pool) }
        let end = pool.beginFrontAgentAction()
        defer { end() }
        return await perform(action, args, pool)
    }

    /// The actions that only read the tabs or work on the favorites and history. Every other one, also a later
    /// addition, is marked as Senko's on the front tab (`BrowserUseManager.beginAgentAction`).
    private static let storeActions: Set<String> = [
        "list_tabs", "list_favorites", "add_favorite", "remove_favorite", "search_history", "clear_history",
    ]

    private func perform(_ action: String, _ args: [String: Any], _ pool: BrowserTabPool) async -> EditorHostToolResult {
        switch action {
        case "list_tabs": return listTabs(pool)
        case "switch_tab": return switchTab(pool, args)
        case "new_tab": return newTab(pool, args)
        case "close_tab": return closeTab(pool, args)
        case "close_other_tabs": return await closeOtherTabs(pool)
        case "open": return open(pool, args)
        case "back", "forward": return step(pool, back: action == "back")
        case "reload":
            guard let (id, front) = front(pool) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
            front.reload()
            return done(BrowserAsk.Outcome.reload, ["id": String(id), "title": title(front)])
        case "stop":
            guard let (id, front) = front(pool) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
            front.stopLoading()
            return done(BrowserAsk.Outcome.stop, ["id": String(id)])
        case "list_favorites": return listFavorites()
        case "add_favorite": return addFavorite(pool, args)
        case "remove_favorite": return removeFavorite(args)
        case "open_favorite": return openFavorite(pool, args)
        case "search_history": return searchHistory(args)
        case "open_history": return openHistory(pool, args)
        case "clear_history":
            if let refused = await ask(.clearHistory, pool) { return refused }
            history.clearAll()
            return done(BrowserAsk.Outcome.clearHistory, [:])
        case "find": return await find(pool, args)
        case "zoom": return zoom(pool, args)
        case "set_site_mode": return setSiteMode(pool, args)
        case "fill_form": return await fillForm(pool, args)
        case "clear_browsing_data":
            if let refused = await ask(.clearData, pool) { return refused }
            history.clearAll()
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                BrowserWebsiteData.clearAll { done.resume() }
            }
            return done(BrowserAsk.Outcome.clearBrowsingData, [:])
        default:
            return refuse(BrowserAsk.Refusal.unknownAction)
        }
    }

    // MARK: Tabs

    private func listTabs(_ pool: BrowserTabPool) -> EditorHostToolResult {
        let list = pool.tabs.map { tab in
            BrowserAsk.fill(BrowserAsk.Outcome.tabLine, [
                "id": String(tab.id), "title": title(tab.manager), "url": address(tab.manager),
                "loading": tab.manager.isLoading ? BrowserAsk.Note.loading : "",
            ])
        }
        return done(BrowserAsk.Outcome.listTabs, [
            "count": String(pool.tabs.count), "frontId": String(pool.selectedTabId), "list": list.joined(separator: "\n"),
        ])
    }

    private func switchTab(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        guard let id = int(args["id"]) else { return missing("switch_tab", "id") }
        guard let tab = pool.tab(id) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        pool.selectedTabId = id
        pool.touch(id)
        return done(BrowserAsk.Outcome.switchTab, ["id": String(id), "title": title(tab.manager)])
    }

    private func newTab(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        var target: URL?
        if let text = string(args["url"]) {
            guard let url = BrowserInputResolver.resolve(text), Self.isWeb(url) else { return refuse(BrowserAsk.Refusal.badUrl) }
            target = url
        }
        let opened = pool.newTab(url: target?.absoluteString, forAgent: false)
        guard opened.success, let id = opened.tabId, let tab = pool.tab(id) else { return refuse(BrowserAsk.Refusal.tooManyTabs) }
        let shown = target.map { host($0.absoluteString) } ?? title(tab.manager)
        return done(BrowserAsk.Outcome.newTab, ["id": String(id), "title": shown])
    }

    private func closeTab(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        let id = int(args["id"]) ?? pool.selectedTabId
        guard pool.tab(id) != nil else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        _ = pool.closeTab(id: id)
        guard let (frontId, front) = front(pool) else { return done(BrowserAsk.Outcome.closeTabLast, ["id": String(id)]) }
        return done(BrowserAsk.Outcome.closeTab, ["id": String(id), "frontId": String(frontId), "frontTitle": title(front)])
    }

    /// Asks first when there is another tab to close. If the front tab or the other tabs changed while the card was up,
    /// it asks once more for what is open now; a second change is declined, so it never closes tabs nobody saw counted.
    /// A panel closed while the card was up answers closed (`ask`) and closes nothing.
    private func closeOtherTabs(_ pool: BrowserTabPool) async -> EditorHostToolResult {
        func snapshot() -> (front: Int, others: [Int])? {
            guard livePool != nil, let (frontId, _) = front(pool) else { return nil }
            return (frontId, pool.tabs.map(\.id).filter { $0 != frontId })
        }
        guard var seen = snapshot() else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        var asks = 0
        while !seen.others.isEmpty {
            guard asks < 2 else { return refuse(BrowserAsk.Outcome.declined) }
            asks += 1
            if let refused = await ask(.closeOtherTabs(count: seen.others.count), pool) { return refused }
            guard let now = snapshot() else { return refuse(BrowserAsk.Refusal.noSuchTab) }
            if now.front == seen.front, now.others == seen.others { break }
            seen = now
        }
        guard let (frontId, front) = front(pool) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        for id in seen.others { _ = pool.closeTab(id: id) }
        pool.selectedTabId = frontId
        return done(BrowserAsk.Outcome.closeOtherTabs, [
            "count": String(seen.others.count), "frontId": String(frontId), "frontTitle": title(front),
        ])
    }

    /// Nil when the user allowed `reason`; else the declined or unanswered result. A panel closed while the card was up
    /// (the chat's run goes on) answers closed, even after a late Allow, so nothing is cleared or closed for it.
    private func ask(_ reason: BrowserConfirmationReason, _ pool: BrowserTabPool) async -> EditorHostToolResult? {
        let answer = await pool.confirmer.confirm(reason)
        guard livePool === pool else { return refuse(BrowserAsk.Refusal.closed) }
        guard let refused = BrowserActionGuard.refusal(answer) else { return nil }
        return refuse(refused.text)
    }

    // MARK: Navigation

    private func open(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        guard let text = string(args["url_or_query"]) else { return missing("open", "url_or_query") }
        guard let url = BrowserInputResolver.resolve(text), Self.isWeb(url) else { return refuse(BrowserAsk.Refusal.badUrl) }
        switch load(url, in: pool, newTab: false) {
        case .failure(let refusal): return refusal.result
        case .success(let id):
            return done(BrowserAsk.Outcome.open, ["url": url.absoluteString, "id": String(id), "title": host(url.absoluteString)])
        }
    }

    /// Senko opens web pages only: a `javascript:` or other non-http(s) address the resolver let through (any text with
    /// "://" counts as an address there) would run as script or leave the web, so it is refused as `badUrl`.
    static func isWeb(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "http" || scheme == "https"
    }

    /// Loads `url` in the front tab (a new one when asked, or when no tab is open): the tab's id, or the refusal.
    private func load(_ url: URL, in pool: BrowserTabPool, newTab: Bool) -> Swift.Result<Int, RefusalBox> {
        if !newTab, let (id, front) = front(pool) {
            pool.touch(id)
            front.load(url, in: front.webView)
            return .success(id)
        }
        let opened = pool.newTab(url: url.absoluteString, forAgent: false)
        guard opened.success, let id = opened.tabId else { return .failure(RefusalBox(refuse(BrowserAsk.Refusal.tooManyTabs))) }
        return .success(id)
    }

    private func step(_ pool: BrowserTabPool, back: Bool) -> EditorHostToolResult {
        guard let (id, front) = front(pool) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        let list = front.webView.backForwardList
        guard let item = back ? list.backItem : list.forwardItem else {
            return refuse(BrowserAsk.fill(back ? BrowserAsk.Refusal.noEarlierPage : BrowserAsk.Refusal.noLaterPage, ["id": String(id)]))
        }
        if back { front.goBack() } else { front.goForward() }
        let url = item.url.absoluteString
        let shown = item.title.flatMap { $0.isEmpty ? nil : $0 } ?? host(url)
        return done(back ? BrowserAsk.Outcome.back : BrowserAsk.Outcome.forward, ["url": url, "id": String(id), "title": shown])
    }

    // MARK: Favorites and history

    private func listFavorites() -> EditorHostToolResult {
        let all = bookmarks.bookmarks
        let list = all.prefix(BrowserAsk.Limits.listCap).map { listLine($0.title, $0.url) }
        return done(BrowserAsk.Outcome.listFavorites, ["count": String(all.count), "list": list.joined(separator: "\n")])
    }

    private func addFavorite(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        let front = front(pool)?.1
        let url: String
        if let given = string(args["url"]) {
            // An address, never search words (refusals `_badUrlRule`).
            let isAddress = given.contains("://") || BrowserInputResolver.looksLikeHost(given)
            guard isAddress, let resolved = BrowserInputResolver.resolve(given) else { return refuse(BrowserAsk.Refusal.badUrl) }
            url = given.contains("://") ? given : resolved.absoluteString
        } else if let front, !front.currentURL.isEmpty, front.currentURL != "about:blank" {
            url = front.currentURL
        } else {
            return missing("add_favorite", "url")
        }
        let name = string(args["title"])
            ?? (front.map { $0.currentURL == url && !$0.pageTitle.isEmpty ? $0.pageTitle : "" }.flatMap { $0.isEmpty ? nil : $0 })
            ?? host(url)
        bookmarks.add(url: url, title: name)
        return done(BrowserAsk.Outcome.addFavorite, ["title": name, "url": url])
    }

    private func removeFavorite(_ args: [String: Any]) -> EditorHostToolResult {
        guard let given = string(args["url"]) else { return missing("remove_favorite", "url") }
        guard let match = Self.match(given, in: bookmarks.bookmarks.map(\.url)) else {
            return refuse(BrowserAsk.fill(BrowserAsk.Refusal.notFound, ["what": given]))
        }
        bookmarks.remove(url: match)
        return done(BrowserAsk.Outcome.removeFavorite, ["url": match])
    }

    private func openFavorite(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        guard let given = string(args["url"]) else { return missing("open_favorite", "url") }
        guard let match = Self.match(given, in: bookmarks.bookmarks.map(\.url)),
              let favorite = bookmarks.bookmarks.first(where: { $0.url == match }), let url = URL(string: match) else {
            return refuse(BrowserAsk.fill(BrowserAsk.Refusal.notFound, ["what": given]))
        }
        guard Self.isWeb(url) else { return refuse(BrowserAsk.Refusal.badUrl) }
        switch load(url, in: pool, newTab: bool(args["new_tab"])) {
        case .failure(let refusal): return refusal.result
        case .success(let id):
            return done(BrowserAsk.Outcome.openFavorite, ["url": match, "id": String(id), "title": label(favorite.title, match)])
        }
    }

    private func searchHistory(_ args: [String: Any]) -> EditorHostToolResult {
        guard let query = string(args["query"]) else { return missing("search_history", "query") }
        let matches = history.search(query, days: int(args["days"]))
        let list = matches.prefix(BrowserAsk.Limits.listCap).map { listLine($0.title, $0.url) }
        return done(BrowserAsk.Outcome.searchHistory, ["count": String(matches.count), "list": list.joined(separator: "\n")])
    }

    private func openHistory(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        guard let given = string(args["url"]) else { return missing("open_history", "url") }
        guard let match = Self.match(given, in: history.entries.map(\.url)),
              let entry = history.entries.first(where: { $0.url == match }), let url = URL(string: match) else {
            return refuse(BrowserAsk.fill(BrowserAsk.Refusal.notFound, ["what": given]))
        }
        guard Self.isWeb(url) else { return refuse(BrowserAsk.Refusal.badUrl) }
        switch load(url, in: pool, newTab: bool(args["new_tab"])) {
        case .failure(let refusal): return refusal.result
        case .success(let id):
            return done(BrowserAsk.Outcome.openHistory, ["url": match, "id": String(id), "title": label(entry.title, match)])
        }
    }

    /// The stored address `given` names: the same text, or the same once resolved like the address bar, or with or
    /// without a trailing slash.
    static func match(_ given: String, in urls: [String]) -> String? {
        let text = given.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = urls.first(where: { $0 == text }) { return exact }
        func key(_ s: String) -> String { s.hasSuffix("/") ? String(s.dropLast()) : s }
        let wanted = Set([key(text), BrowserInputResolver.resolve(text).map { key($0.absoluteString) }].compactMap { $0 })
        return urls.first { wanted.contains(key($0)) }
    }

    // MARK: Page

    private func find(_ pool: BrowserTabPool, _ args: [String: Any]) async -> EditorHostToolResult {
        guard let text = string(args["text"]) else { return missing("find", "text") }
        guard let (_, front) = front(pool) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        ui?.showFind(text)
        var count = 0
        if let value = try? await BrowserScript.evaluate(BrowserUseJS.findCount(text: text), in: front.webView,
                                                         deadline: Self.scriptDeadline) as? String,
           let object = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String: Any] {
            count = (object["count"] as? NSNumber)?.intValue ?? 0
        }
        return done(BrowserAsk.Outcome.find, ["count": String(count), "text": text])
    }

    private func zoom(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        guard let percent = int(args["percent"]), BrowserAsk.zoomRange.contains(percent) else {
            return refuse(BrowserAsk.Refusal.zoomRange)
        }
        guard let (id, _) = front(pool) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        ui?.setZoom(percent)
        return done(BrowserAsk.Outcome.zoom, ["percent": String(percent), "id": String(id)])
    }

    private func setSiteMode(_ pool: BrowserTabPool, _ args: [String: Any]) -> EditorHostToolResult {
        guard let mode = string(args["mode"]), mode == "desktop" || mode == "mobile" else { return missing("set_site_mode", "mode") }
        // The pool has one user agent for every tab: all of them switch and reload.
        pool.setUserAgentProfile(mode == "desktop" ? .desktopSafari : .mobileSafari)
        return done(BrowserAsk.Outcome.setSiteMode, ["mode": mode])
    }

    /// Fills the front page's fields (results `_fillFormRule`); never submits. A page that doesn't answer in time
    /// leaves every field not found. Runs in the tab's serial gate, like every `browser_use` action: a fill can't change
    /// the fields of a form whose submit waits on a card. A tab still busy after the gate's wait counts as a page that
    /// didn't answer. A panel closed during the wait answers closed and fills nothing.
    private func fillForm(_ pool: BrowserTabPool, _ args: [String: Any]) async -> EditorHostToolResult {
        guard let fields = BrowserAsk.fillFields(args["fields"]) else { return refuse(BrowserAsk.Refusal.badFields) }
        guard let (id, asked) = front(pool) else { return refuse(BrowserAsk.Refusal.noSuchTab) }
        var value: String?
        let control = pool.takeovers
        let entry = await pool.serialGate.enter(id, waitingUpTo: Self.fillGateWait)
        if case .acquired(let link) = entry {
            defer { pool.serialGate.release(link, tabId: id) }
            guard livePool === pool else { return refuse(BrowserAsk.Refusal.closed) }
            // The person took the browser over while this waited: their page is not filled in.
            guard control == pool.takeovers else { return refuse(BrowserTabPool.takenOver.text) }
            // The tab the fill was asked for: it may have closed while waiting, and another one taken its id.
            if let manager = pool.tab(id)?.manager, manager === asked {
                value = try? await BrowserScript.evaluate(BrowserUseJS.fillFormScript(fields: fields), in: manager.webView,
                                                          deadline: Self.scriptDeadline) as? String
            }
        } else if livePool !== pool {
            return refuse(BrowserAsk.Refusal.closed)
        }
        let results = BrowserFillResult.decode(value)
            ?? fields.map { BrowserFillResult(field: $0.field, result: BrowserFillResult.notFound, value: nil) }
        let text = BrowserAsk.fillFormText(results)
        return EditorHostToolResult(text: text, success: results.contains { $0.result == BrowserFillResult.filled }, imagePNG: nil)
    }

    private func hasForm(_ manager: BrowserUseManager) async -> Bool {
        guard let value = try? await BrowserScript.evaluate(BrowserUseJS.hasForm(), in: manager.webView,
                                                            deadline: Self.scriptDeadline) as? String,
              let object = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String: Any] else { return false }
        return (object["form"] as? Bool) ?? false
    }

    // MARK: Front tab and panel line

    /// The selected tab, read now.
    private func front(_ pool: BrowserTabPool) -> (Int, BrowserUseManager)? {
        pool.tab(pool.selectedTabId).map { ($0.id, $0.manager) }
    }

    /// The tab's address: its page, the one it is loading, or about:blank.
    private func address(_ manager: BrowserUseManager) -> String {
        if !manager.currentURL.isEmpty { return manager.currentURL }
        return manager.lastRequestedURL?.absoluteString ?? "about:blank"
    }

    /// The page's title, or its host when the title is empty (a page still loading).
    private func title(_ manager: BrowserUseManager) -> String { label(manager.pageTitle, address(manager)) }

    private func listLine(_ title: String, _ url: String) -> String {
        BrowserAsk.fill(BrowserAsk.Outcome.listLine, ["title": label(title, url), "url": url])
    }

    private func label(_ title: String, _ url: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? host(url) : trimmed
    }

    private func host(_ url: String) -> String { BrowserInputResolver.displayHost(url) }

    /// Keeps "Browsing {host}" on the front tab's page as tabs switch and pages load.
    private func observeFrontTab(_ pool: BrowserTabPool) {
        pool.$selectedTabId.combineLatest(pool.$tabs)
            .map { id, tabs in tabs.first { $0.id == id }?.manager }
            .removeDuplicates { $0 === $1 }
            .map { manager -> AnyPublisher<String, Never> in
                guard let manager else { return Just("").eraseToAnyPublisher() }
                return manager.$currentURL.eraseToAnyPublisher()
            }
            .switchToLatest()
            .sink { [weak self] url in MainActor.assumeIsolated { self?.setContextLine(url: url) } }
            .store(in: &subscriptions)
    }

    private func refreshContextLine() {
        guard let pool = livePool else { return }
        setContextLine(url: front(pool).map { address($0.1) } ?? "")
    }

    private func setContextLine(url: String) {
        let site = url.isEmpty || url == "about:blank" ? "" : host(url)
        let line = site.isEmpty ? "" : AppLocalized("Browsing \(site)")
        if state.contextLine != line { state.contextLine = line }
    }

    // MARK: Suggestions

    /// Bumped by each refresh: an older one that finishes later doesn't overwrite it.
    private var suggestionsGeneration = 0

    /// The panel's empty-state rows for the front page now (spec §4.5): only the ones that fit.
    func refreshSuggestions() async {
        suggestionsGeneration += 1
        let mine = suggestionsGeneration
        guard let pool = livePool else {
            if !state.suggestions.isEmpty { state.suggestions = [] }
            return
        }
        let front = front(pool)?.1
        let url = front.map { address($0) } ?? ""
        let hasPage = !url.isEmpty && url != "about:blank"
        var form = false
        if hasPage, let front { form = await hasForm(front) }
        guard mine == suggestionsGeneration, let pool = livePool else { return }
        let list = Self.suggestions(hasPage: hasPage, hasForm: form, isFavorite: hasPage && bookmarks.contains(url: url),
                                    tabCount: pool.tabs.count)
        if state.suggestions != list { state.suggestions = list }
    }

    /// Summarize, Fill this form (a form on the page), Add to favorites (not one yet), Find, Close the other tabs (two
    /// or more). With no page, only Close the other tabs can fit.
    static func suggestions(hasPage: Bool, hasForm: Bool, isFavorite: Bool, tabCount: Int) -> [EditorPanelSuggestion] {
        func make(_ id: String, _ label: LocalizedStringResource, _ symbol: String, sends: Bool = true,
                  prompt: LocalizedStringResource? = nil) -> EditorPanelSuggestion {
            EditorPanelSuggestion(id: id, label: label, symbol: symbol, prompt: AppLocalized(prompt ?? label), sends: sends)
        }
        var list: [EditorPanelSuggestion] = []
        if hasPage { list.append(make("summarize", "Summarize this page", "doc.text.magnifyingglass")) }
        if hasPage, hasForm { list.append(make("fillForm", "Fill this form", "pencil.and.list.clipboard")) }
        if hasPage, !isFavorite { list.append(make("addFavorite", "Add to favorites", "star")) }
        // Needs the search term: the composer gets "Find on this page: " to finish.
        if hasPage { list.append(make("find", "Find on this page", "magnifyingglass", sends: false,
                                      prompt: "Find on this page: ")) }
        if tabCount >= 2 { list.append(make("closeOtherTabs", "Close the other tabs", "xmark.square")) }
        return list
    }

    /// Refreshes the rows as the front tab, its page, the tab count or the favorites change.
    private func observeSuggestions(_ pool: BrowserTabPool) {
        let page = pool.$selectedTabId.combineLatest(pool.$tabs)
            .map { id, tabs in tabs.first { $0.id == id }?.manager }
            .removeDuplicates { $0 === $1 }
            .map { manager -> AnyPublisher<String, Never> in
                guard let manager else { return Just("").eraseToAnyPublisher() }
                return manager.$currentURL.combineLatest(manager.$isLoading).map { "\($0)|\($1)" }.eraseToAnyPublisher()
            }
            .switchToLatest()
        page.combineLatest(pool.$tabs.map(\.count).removeDuplicates(), bookmarks.$bookmarks.map(\.count))
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.released else { return }
                    Task { await self.refreshSuggestions() }
                }
            }
            .store(in: &subscriptions)
    }

    // MARK: Arguments and results

    private struct RefusalBox: Error {
        let result: EditorHostToolResult
        init(_ result: EditorHostToolResult) { self.result = result }
    }

    private func string(_ value: Any?) -> String? {
        let text: String?
        switch value {
        case let s as String: text = s
        case let n as NSNumber: text = n.stringValue
        default: text = nil
        }
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// An integer the model sent as a number or as text ("2", 2, 2.0).
    private func int(_ value: Any?) -> Int? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            let d = n.doubleValue
            return d.rounded() == d && abs(d) < 1e9 ? Int(d) : nil
        }
        guard let text = string(value) else { return nil }
        return Int(text) ?? Double(text).flatMap { $0.rounded() == $0 && abs($0) < 1e9 ? Int($0) : nil }
    }

    private func bool(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        return string(value).map { ["true", "yes", "1"].contains($0.lowercased()) } ?? false
    }

    private func done(_ template: String, _ values: [String: String]) -> EditorHostToolResult {
        let text = BrowserAsk.fill(template, values).trimmingCharacters(in: .whitespacesAndNewlines)
        return EditorHostToolResult(text: text, success: true, imagePNG: nil)
    }

    private func refuse(_ text: String) -> EditorHostToolResult {
        EditorHostToolResult(text: text, success: false, imagePNG: nil)
    }

    private func missing(_ action: String, _ param: String) -> EditorHostToolResult {
        refuse(BrowserAsk.fill(BrowserAsk.Refusal.missingParam, ["action": action, "param": param]))
    }
}
