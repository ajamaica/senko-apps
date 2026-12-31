import Foundation

/// What opening a checkout page does to the tabs.
enum CheckoutTabChoice: Equatable {
    /// The selected tab is on the shop: it stays as it is, with whatever is filled in.
    case keep(Int)
    /// The first other tab on the shop comes to the front.
    case select(Int)
    /// This tab is on the shop, but its page is not one to pay on (`CheckoutTab`): the card's page loads there.
    case load(Int)
    case openNew
    /// No tab is free: the page loads in the selected one.
    case loadInSelected
}

/// A tab as `checkoutTab` sees it: where it is or is heading, and the page it shows now, if any.
struct CheckoutTab {
    let id: Int
    let address: String
    let shown: URL?

    func isOn(_ host: String) -> Bool { Self.host(URL(string: address)) == host.lowercased() }

    /// The shop's page is there and came over https, and the tab stays on https: a first load that failed or is still
    /// on its way, or a plain http page, is not one to pay on.
    func canPay(at host: String) -> Bool {
        isOn(host) && Self.host(shown) == host.lowercased()
            && [shown, URL(string: address)].allSatisfy { $0?.scheme?.lowercased() == "https" }
    }

    private static func host(_ url: URL?) -> String? { url?.host()?.lowercased() }
}

/// What the agent is told while the person pays (`BrowserTabPool.checkoutHold`). Never anything of the page: its
/// address alone can carry an order token. Model-only text.
enum CheckoutHold {
    static let instruction = "the person is paying on the shop's page. Ask whether they paid; you can use the browser "
        + "again after they answer."
    /// The answer to a browser action.
    static let notRun = "Not run: " + instruction
    /// The answer to an action that was already running at the tap.
    static let leftOut = "Result left out: " + instruction
    /// The note a paused turn resumes with, and the Browser chat's note about its front tab.
    static let resumed = "[Browser takeover] No picture or text of the page is given: " + instruction
}

/// Taken when an agent's action or wait starts on `pool`: whether what it brings back may be of a page the person pays on.
@MainActor
struct CheckoutWatch {
    private let pool: BrowserTabPool
    private let held: Bool
    private let tap: Int

    /// `takeover`: a checkout page is still open in the person's hands, even after they wrote again.
    init(_ pool: BrowserTabPool, takeover: Bool = false) {
        self.pool = pool
        held = pool.checkoutHold || takeover
        tap = pool.checkoutTap
    }

    /// Held at the start, or a tap came since.
    var covered: Bool { held || pool.checkoutTap != tap }
}

/// A card's `openInBrowser` (src/shared/blocks/README.md, "Card actions").
extension BrowserTabPool {
    /// Hosts compare without case or port.
    static func checkoutTab(host: String, selected: Int?, tabs: [CheckoutTab], canOpenTab: Bool) -> CheckoutTabChoice {
        let ready = tabs.filter { $0.canPay(at: host) }
        if let selected, ready.contains(where: { $0.id == selected }) { return .keep(selected) }
        if let first = ready.first { return .select(first.id) }
        let onShop = tabs.filter { $0.isOn(host) }
        if let tab = onShop.first(where: { $0.id == selected }) ?? onShop.first { return .load(tab.id) }
        return canOpenTab ? .openNew : .loadInSelected
    }

    /// The address a tab is on or on its way to. `current` is the last page that finished, so during a load it is empty or
    /// the page being left; `live` (the web view's) is the page being loaded. `requested` covers a first load that failed.
    static func checkoutAddress(live: URL?, requested: URL?, current: String) -> String {
        [live, requested].compactMap { $0?.absoluteString }.first { $0 != "about:blank" } ?? current
    }

    /// Brings the shop's page to the front for the person to pay on; the tab is theirs, not the agent's.
    func showCheckout(_ url: URL) {
        // Evicted tabs (`savedURLs`) don't count: their page is gone, so the card's own address loads as well as theirs.
        // The limit across all chats is `newTab`'s to check: asking for a slot takes one from another chat.
        let choice = Self.checkoutTab(host: url.host() ?? "", selected: tab(selectedTabId)?.id,
                                      tabs: tabs.map { tab in
                                          CheckoutTab(id: tab.id, address: Self.checkoutAddress(
                                              live: tab.manager.webView.url, requested: tab.manager.lastRequestedURL,
                                              current: tab.manager.currentURL), shown: tab.manager.committedURL)
                                      }, canOpenTab: tabs.count < Self.maxTabs)
        switch choice {
        case .keep(let id):
            touch(id)
            endScript(on: id, loading: url)
        case .select(let id):
            selectedTabId = id
            touch(id)
            endScript(on: id, loading: url)
            persist()
        case .load(let id):
            selectedTabId = id
            loadInSelectedTab(url)
            persist()
        case .openNew:
            if !newTab(url: url.absoluteString, forAgent: false).success { loadInSelectedTab(url) }
        case .loadInSelected:
            loadInSelectedTab(url)
        }
    }

    /// A script of the agent's that still runs, or left something running in the page, would go on under the person,
    /// reading what they type. The other actions have already done to the page what they do.
    private func endScript(on id: Int, loading url: URL) {
        guard let manager = tab(id)?.manager else { return }
        let running = runningActions[id].map { [.executeJS, .scrollAndCollect].contains($0) } ?? false
        if running || manager.agentScriptRan { manager.startOver(at: url) }
    }

    private func loadInSelectedTab(_ url: URL) {
        if activeManager == nil, let first = tabs.first { selectedTabId = first.id }
        touch(selectedTabId)
        guard let manager = activeManager else { return }
        if manager.agentScriptRan { return manager.startOver(at: url) }
        // A `navigate` waiting on this tab fails now; at its time limit it would stop the shop's page instead.
        manager.stopLoading()
        manager.loadURL(url.absoluteString)
    }
}
