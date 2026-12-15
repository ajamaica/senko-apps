import AppIntents
import Foundation
import WebKit

/// "Open a new tab in Senko", with or without an address.
@AppIntent(schema: .browser.createTab)
struct SenkoCreateBrowserTabIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var url: URL?
    var isPrivate: Bool

    @MainActor
    func perform() async throws -> some ReturnsValue<SenkoBrowserTabEntity> {
        // Opening an ordinary tab for a private request would keep history the person asked not to keep.
        guard !isPrivate else { throw SenkoBrowserSiriError.noPrivateTabs }
        let pool = try await SenkoBrowserSiri.pool()
        let tab = try SenkoBrowserSiri.newTab(in: pool, url: url)
        SenkoBrowserSiri.show(tab, in: pool)
        return .result(value: SenkoBrowserTabEntity(tab: pool.tab(tab.id) ?? tab))
    }
}

@AppIntent(schema: .browser.closeTabs)
struct SenkoCloseBrowserTabsIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: [SenkoBrowserTabEntity]

    @MainActor
    func perform() async throws -> some IntentResult {
        let pool = try await SenkoBrowserSiri.pool()
        for entity in target {
            let tab = try SenkoBrowserSiri.tab(entity, in: pool)
            _ = pool.closeTab(id: tab.id)
        }
        return .result()
    }
}

@AppIntent(schema: .browser.switchTab)
struct SenkoSwitchBrowserTabIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoBrowserTabEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        let pool = try await SenkoBrowserSiri.pool()
        guard let tab = target.tab(in: pool) else { throw SenkoBrowserSiriError.tabClosed }
        SenkoBrowserSiri.show(tab, in: pool)
        return .result()
    }
}

@AppIntent(schema: .browser.openURLInTab)
struct SenkoLoadURLInBrowserTabIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var url: URL
    var tab: SenkoBrowserTabEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        let pool = try await SenkoBrowserSiri.pool()
        SenkoBrowserSiri.show(try SenkoBrowserSiri.tab(tab, in: pool), in: pool, loading: url)
        return .result()
    }
}

/// "Search the web for … in Senko": the address bar's own search, in the current tab.
@AppIntent(schema: .browser.search)
struct SenkoSearchWebIntent: ShowInAppSearchResultsIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground
    static let searchScopes: [StringSearchScope] = [.general]

    var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        let pool = try await SenkoBrowserSiri.pool()
        guard let url = BrowserInputResolver.searchURL(for: criteria.term) else { throw SenkoBrowserSiriError.unavailable }
        SenkoBrowserSiri.show(try SenkoBrowserSiri.tabForNavigation(in: pool), in: pool, loading: url)
        return .result()
    }
}

/// "Find … on this page": the browser's Find on Page bar with the phrase filled in.
@AppIntent(schema: .browser.findOnPage)
struct SenkoFindOnBrowserPageIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var searchPhrase: String
    var tab: SenkoBrowserTabEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        let pool = try await SenkoBrowserSiri.pool()
        let live = try SenkoBrowserSiri.tab(tab, in: pool)
        SenkoBrowserSiri.show(live, in: pool)
        // The find bar needs the web view on screen; the browser's cover is still coming up.
        let webView = live.manager.webView
        for _ in 0..<40 where webView.window == nil { try await Task.sleep(for: .milliseconds(100)) }
        guard webView.window != nil else { throw SenkoBrowserSiriError.unavailable }
        webView.isFindInteractionEnabled = true
        webView.findInteraction?.searchText = searchPhrase
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
        return .result()
    }
}

@AppIntent(schema: .browser.bookmarkTab)
struct SenkoBookmarkBrowserTabIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var tab: SenkoBrowserTabEntity
    var name: String?

    @MainActor
    func perform() async throws -> some ReturnsValue<SenkoBrowserBookmarkEntity> {
        try SenkoSuiteSiriAccess.admit()
        guard let url = tab.url else { throw SenkoBrowserSiriError.notBookmarkable }
        return .result(value: try SenkoBrowserBookmarking.add(url, name: name ?? tab.name))
    }
}

@AppIntent(schema: .browser.bookmarkURL)
struct SenkoBookmarkURLIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var url: URL
    var name: String?

    @MainActor
    func perform() async throws -> some ReturnsValue<SenkoBrowserBookmarkEntity> {
        try SenkoSuiteSiriAccess.admit()
        return .result(value: try SenkoBrowserBookmarking.add(url, name: name ?? BrowserInputResolver.displayHost(url.absoluteString)))
    }
}

/// Removes bookmarks, after asking.
@AppIntent(schema: .browser.deleteBookmarks)
struct SenkoDeleteBrowserBookmarksIntent: DeleteIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var entities: [SenkoBrowserBookmarkEntity]

    @MainActor
    func perform() async throws -> some IntentResult {
        try SenkoSuiteSiriAccess.admit()
        guard !entities.isEmpty else { return .result() }
        let count = entities.count
        try await requestConfirmation(
            actionName: SenkoSuiteSiriAccess.deleteAction,
            dialog: count == 1 ? "Delete the bookmark “\(entities[0].name)” from Senko's browser?"
                               : "Delete \(count) bookmarks from Senko's browser?")
        // The answer can take a while: the app may have locked since the question. A bookmark gone meanwhile is skipped.
        try SenkoSuiteSiriAccess.admit()
        let store = BrowserBookmarkStore.shared
        for entity in entities {
            // The store removes by address, and holds one bookmark per address.
            if let bookmark = store.bookmarks.first(where: { $0.id.uuidString == entity.id }) { store.remove(url: bookmark.url) }
        }
        return .result()
    }
}

@AppIntent(schema: .browser.openBookmark)
struct SenkoOpenBrowserBookmarkIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoBrowserBookmarkEntity
    var tab: SenkoBrowserTabEntity?

    @MainActor
    func perform() async throws -> some IntentResult {
        let pool = try await SenkoBrowserSiri.pool()
        let destination = try tab.map { try SenkoBrowserSiri.tab($0, in: pool) } ?? SenkoBrowserSiri.tabForNavigation(in: pool)
        SenkoBrowserSiri.show(destination, in: pool, loading: target.url)
        return .result()
    }
}

@MainActor
enum SenkoBrowserBookmarking {
    /// The bookmark for `url`: the one already kept for that address, else a new one.
    static func add(_ url: URL, name: String) throws -> SenkoBrowserBookmarkEntity {
        let store = BrowserBookmarkStore.shared
        let address = url.absoluteString
        store.add(url: address, title: name)
        guard let saved = store.bookmarks.first(where: { $0.url == address }),
              let entity = SenkoBrowserBookmarkEntity(bookmark: saved) else { throw SenkoBrowserSiriError.notBookmarkable }
        return entity
    }
}
