import Foundation

/// What opening a checkout page does to the tabs.
enum CheckoutTabChoice: Equatable {
    /// The selected tab is on the shop: it stays as it is, with whatever is filled in.
    case keep(Int)
    /// The first other tab on the shop comes to the front.
    case select(Int)
    case openNew
    /// No tab is free: the page loads in the selected one.
    case loadInSelected
}

/// A card's `openInBrowser` (src/shared/blocks/README.md, "Card actions").
extension BrowserTabPool {
    /// Hosts compare without case or port.
    static func checkoutTab(host: String, selected: Int?, tabs: [(id: Int, url: String)], canOpenTab: Bool) -> CheckoutTabChoice {
        let onShop = tabs.filter { URL(string: $0.url)?.host()?.lowercased() == host.lowercased() }
        if let selected, onShop.contains(where: { $0.id == selected }) { return .keep(selected) }
        if let first = onShop.first { return .select(first.id) }
        return canOpenTab ? .openNew : .loadInSelected
    }

    /// Brings the shop's page to the front for the person to pay on; the tab is theirs, not the agent's.
    func showCheckout(_ url: URL) {
        // The limit across all chats is `newTab`'s to check: asking for a slot takes one from another chat.
        let choice = Self.checkoutTab(host: url.host() ?? "", selected: tab(selectedTabId)?.id,
                                      tabs: tabs.map { ($0.id, $0.manager.currentURL) }, canOpenTab: tabs.count < Self.maxTabs)
        switch choice {
        case .keep(let id):
            touch(id)
        case .select(let id):
            selectedTabId = id
            touch(id)
            persist()
        case .openNew:
            if !newTab(url: url.absoluteString, forAgent: false).success { loadInSelectedTab(url) }
        case .loadInSelected:
            loadInSelectedTab(url)
        }
    }

    private func loadInSelectedTab(_ url: URL) {
        if activeManager == nil, let first = tabs.first { selectedTabId = first.id }
        touch(selectedTabId)
        activeManager?.loadURL(url.absoluteString)
    }
}
