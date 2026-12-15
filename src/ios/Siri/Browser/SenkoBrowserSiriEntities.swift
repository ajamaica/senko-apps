import AppIntents
import Foundation

// Home's browser in Siri's browser vocabulary: its tabs (up to three) and its bookmarks. It has one
// window, no private tabs, no tab groups and no reading list, so those parts of the schema stay out.
// The tabs an agent drives inside a chat belong to that chat and are not listed.

@AppEntity(schema: .browser.tab)
struct SenkoBrowserTabEntity {
    static let defaultQuery = SenkoBrowserTabEntityQuery()

    let id: String

    var name: String
    var url: URL?
    var isPrivate: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(url.map { BrowserInputResolver.displayHost($0.absoluteString) } ?? "")",
                              image: .init(systemName: "globe"))
    }

    @MainActor
    init(tab: BrowserTabPool.Tab) {
        id = SenkoBrowserTabIdentity.identity(of: tab)
        let address = tab.manager.currentURL
        let page = address.isEmpty || address == "about:blank" ? nil : URL(string: address)
        let title = tab.manager.pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        name = !title.isEmpty ? title : page.map { BrowserInputResolver.displayHost($0.absoluteString) } ?? AppLocalized("New Tab")
        url = page
        isPrivate = false
    }

    /// The pool's tab this entity still names; nil once that tab has closed, even if its number was given out again.
    @MainActor
    func tab(in pool: BrowserTabPool) -> BrowserTabPool.Tab? {
        pool.tabs.first { SenkoBrowserTabIdentity.identity(of: $0) == id }
    }
}

/// A lasting name for each open tab. The pool numbers tabs from the lowest free number, so a number comes back
/// after its tab closes; a saved entity must then report "closed", not act on the new tab that took the number.
@MainActor
enum SenkoBrowserTabIdentity {
    /// Keyed weakly by the tab's page object, which lives exactly as long as the tab.
    private static let names = NSMapTable<BrowserUseManager, NSString>(keyOptions: .weakMemory, valueOptions: .strongMemory)

    static func identity(of tab: BrowserTabPool.Tab) -> String {
        if let known = names.object(forKey: tab.manager) { return known as String }
        let fresh = UUID().uuidString
        names.setObject(fresh as NSString, forKey: tab.manager)
        return fresh
    }
}

struct SenkoBrowserTabEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SenkoBrowserTabEntity] {
        let tabs = SenkoBrowserSiri.tabs()
        return identifiers.compactMap { id in tabs.first { $0.id == id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [SenkoBrowserTabEntity] { SenkoBrowserSiri.tabs() }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoBrowserTabEntity] {
        SenkoBrowserSiri.tabs().filter {
            $0.name.localizedCaseInsensitiveContains(string) || ($0.url?.absoluteString.localizedCaseInsensitiveContains(string) ?? false)
        }
    }
}

@AppEntity(schema: .browser.bookmark)
struct SenkoBrowserBookmarkEntity {
    static let defaultQuery = SenkoBrowserBookmarkEntityQuery()

    let id: String

    var name: String
    var url: URL

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(BrowserInputResolver.displayHost(url.absoluteString))",
                              image: .init(systemName: "bookmark"))
    }

    init?(bookmark: BrowserBookmark) {
        guard let address = URL(string: bookmark.url) else { return nil }
        id = bookmark.id.uuidString
        name = bookmark.title.isEmpty ? bookmark.domain : bookmark.title
        url = address
    }
}

struct SenkoBrowserBookmarkEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SenkoBrowserBookmarkEntity] {
        let bookmarks = SenkoBrowserSiri.bookmarks()
        return identifiers.compactMap { id in bookmarks.first { $0.id == id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [SenkoBrowserBookmarkEntity] { SenkoBrowserSiri.bookmarks() }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoBrowserBookmarkEntity] {
        SenkoBrowserSiri.bookmarks().filter {
            $0.name.localizedCaseInsensitiveContains(string) || $0.url.absoluteString.localizedCaseInsensitiveContains(string)
        }
    }
}

enum SenkoBrowserSiriError: LocalizedError {
    case unavailable, noPrivateTabs, tabLimit, tabClosed, agentBusy, notBookmarkable

    var errorDescription: String? {
        switch self {
        case .unavailable: AppLocalized("Senko's browser isn't ready yet. Open Senko and try again.")
        case .noPrivateTabs: AppLocalized("Senko's browser has no private tabs.")
        case .tabLimit: String(format: AppLocalized("Senko's browser holds up to %lld tabs. Close a tab first."), Int64(BrowserTabPool.maxTabs))
        case .tabClosed: AppLocalized("That tab is no longer open.")
        case .agentBusy: AppLocalized("Senko is using the browser right now. Try again when it has finished.")
        case .notBookmarkable: AppLocalized("There's no page to bookmark.")
        }
    }
}

/// Home's browser pool and the bookmark store, as Siri's intents reach them.
@MainActor
enum SenkoBrowserSiri {
    /// The open tabs; empty while Senko is locked or before a window has made the browser.
    static func tabs() -> [SenkoBrowserTabEntity] {
        guard SenkoSuiteSiriAccess.isOpen, let pool = SenkoSuiteSiriNavigation.shared.browserPool else { return [] }
        return pool.tabs.map(SenkoBrowserTabEntity.init(tab:))
    }

    static func bookmarks() -> [SenkoBrowserBookmarkEntity] {
        guard SenkoSuiteSiriAccess.isOpen else { return [] }
        return BrowserBookmarkStore.shared.bookmarks.compactMap(SenkoBrowserBookmarkEntity.init(bookmark:))
    }

    static func pool() async throws -> BrowserTabPool {
        try SenkoSuiteSiriAccess.admit()
        return try await SenkoSuiteSiriNavigation.shared.awaitBrowserPool()
    }

    /// The live tab behind an entity. A tab the agent is driving is left alone, as the browser's own overlay does.
    static func tab(_ entity: SenkoBrowserTabEntity, in pool: BrowserTabPool) throws -> BrowserTabPool.Tab {
        guard let tab = entity.tab(in: pool) else { throw SenkoBrowserSiriError.tabClosed }
        guard !tab.inUse else { throw SenkoBrowserSiriError.agentBusy }
        return tab
    }

    /// A new tab selects itself and saves the tab list, so not while the agent is driving this browser.
    static func newTab(in pool: BrowserTabPool, url: URL? = nil) throws -> BrowserTabPool.Tab {
        guard !pool.isAgentBrowsing else { throw SenkoBrowserSiriError.agentBusy }
        guard pool.tabs.count < BrowserTabPool.maxTabs else { throw SenkoBrowserSiriError.tabLimit }
        let result = pool.newTab(url: url?.absoluteString, forAgent: false, restoreSaved: false)
        guard result.success, let id = result.tabId, let tab = pool.tab(id) else { throw SenkoBrowserSiriError.unavailable }
        return tab
    }

    /// The tab a search or a bookmark loads in: the selected one, else a new one. Refused while the agent is
    /// driving this browser, as its own overlay blocks the address bar then.
    static func tabForNavigation(in pool: BrowserTabPool) throws -> BrowserTabPool.Tab {
        guard !pool.isAgentBrowsing else { throw SenkoBrowserSiriError.agentBusy }
        pool.ensureTabForUI()
        if let selected = pool.tab(pool.selectedTabId) ?? pool.tabs.first { return selected }
        return try newTab(in: pool)
    }

    /// Loads `url` in `tab`, selects it and brings the browser up.
    static func show(_ tab: BrowserTabPool.Tab, in pool: BrowserTabPool, loading url: URL? = nil) {
        pool.selectedTabId = tab.id
        pool.touch(tab.id)
        if let url {
            tab.manager.load(url, in: tab.manager.webView)
            pool.persist()
        }
        SenkoSuiteSiriNavigation.shared.showBrowser()
    }
}
