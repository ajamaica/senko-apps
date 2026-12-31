import SwiftUI
import WebKit
import os.log

private let logger = AppLogger(category: "BrowserChrome")

// MARK: - Address input

/// Turns what the user typed in the address bar into a URL: a full URL as is,
/// something that looks like a host gets https://, anything else is a search.
enum BrowserInputResolver {
    static let searchBase = "https://www.google.com/search?q="

    static func resolve(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if hasScheme(text), let url = URL(string: text) { return url }
        if looksLikeHost(text), let url = URL(string: "https://\(text)") { return url }
        return searchURL(for: text)
    }

    static func searchURL(for query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: searchBase + encoded)
    }

    /// `example.com`, `localhost:8080/x`, `192.168.0.1`, `sub.example.co.uk/path?q=1`.
    static func looksLikeHost(_ input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return false }
        let hostPart = text.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? text
        guard !hostPart.isEmpty else { return false }
        let host: String
        if let colon = hostPart.lastIndex(of: ":") {
            let port = hostPart[hostPart.index(after: colon)...]
            guard !port.isEmpty, port.allSatisfy(\.isNumber) else { return false }
            host = String(hostPart[..<colon])
        } else {
            host = hostPart
        }
        let lower = host.lowercased()
        if lower == "localhost" { return true }
        let labels = lower.split(separator: ".", omittingEmptySubsequences: false)
        if labels.count == 4, labels.allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) { return true }
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        guard labels.allSatisfy({ $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return false }
        guard let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) else { return false }
        return true
    }

    private static func hasScheme(_ text: String) -> Bool {
        if text.contains("://") { return true }
        let lower = text.lowercased()
        return ["about:", "data:", "mailto:", "tel:"].contains { lower.hasPrefix($0) }
    }

    /// Host without a leading www., for display and matching.
    static func displayHost(_ urlString: String) -> String {
        let host = URL(string: urlString)?.host ?? urlString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

// MARK: - Search suggestions

/// Query suggestions from Google's suggest endpoint (Bing's while Google is unreachable), debounced. Failures leave the list empty.
@MainActor
final class BrowserSuggestionProvider: ObservableObject {
    @Published private(set) var suggestions: [String] = []
    private var task: Task<Void, Never>?

    func update(query: String) {
        task?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            suggestions = []
            return
        }
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let result = await Self.fetch(trimmed)
            guard !Task.isCancelled else { return }
            self?.suggestions = result
        }
    }

    func clear() {
        task?.cancel()
        suggestions = []
    }

    nonisolated static func requestURL(for query: String) -> URL? {
        // Bing answers in the same shape, for networks that do not carry Google.
        if BrowserSearchFallback.defaultEngineIsUnreachable {
            var components = URLComponents(string: "https://api.bing.com/osjson.aspx")
            components?.queryItems = [URLQueryItem(name: "query", value: query)]
            return components?.url
        }
        var components = URLComponents(string: "https://suggestqueries.google.com/complete/search")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "firefox"),
            URLQueryItem(name: "ie", value: "utf-8"),
            URLQueryItem(name: "oe", value: "utf-8"),
            URLQueryItem(name: "q", value: query),
        ]
        return components?.url
    }

    nonisolated static func fetch(_ query: String) async -> [String] {
        guard let url = requestURL(for: query) else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            return parse(data)
        } catch {
            return []
        }
    }

    /// Parses `["query", ["suggestion", ...], ...]`.
    nonisolated static func parse(_ data: Data, limit: Int = 5) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              root.count > 1, let list = root[1] as? [Any] else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        for case let item as String in list {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
            if result.count == limit { break }
        }
        return result
    }
}

// MARK: - Bookmarks

struct BrowserBookmark: Identifiable, Codable, Equatable {
    let id: UUID
    let url: String
    var title: String
    let createdAt: Date

    init(url: String, title: String, createdAt: Date = Date()) {
        self.id = UUID()
        self.url = url
        self.title = title
        self.createdAt = createdAt
    }

    var domain: String { BrowserInputResolver.displayHost(url) }
}

@MainActor
final class BrowserBookmarkStore: ObservableObject {
    static let shared = BrowserBookmarkStore(fileURL: BrowserBookmarkStore.defaultURL)

    @Published private(set) var bookmarks: [BrowserBookmark] = []
    private let fileURL: URL

    static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SenkoChat", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("browser_bookmarks.json")
    }

    init(fileURL: URL) {
        self.fileURL = fileURL
        load()
    }

    func contains(url: String) -> Bool {
        bookmarks.contains { $0.url == url }
    }

    func add(url: String, title: String) {
        guard !url.isEmpty, url != "about:blank", !contains(url: url) else { return }
        bookmarks.insert(BrowserBookmark(url: url, title: title), at: 0)
        save()
    }

    func remove(url: String) {
        bookmarks.removeAll { $0.url == url }
        save()
    }

    func remove(atOffsets offsets: IndexSet) {
        bookmarks.remove(atOffsets: offsets)
        save()
    }

    func toggle(url: String, title: String) {
        if contains(url: url) { remove(url: url) } else { add(url: url, title: title) }
    }

    private func save() {
        do {
            try JSONEncoder().encode(bookmarks).write(to: fileURL, options: .atomic)
        } catch {
            logger.error("Failed to save bookmarks: \(error.localizedDescription)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            bookmarks = try JSONDecoder().decode([BrowserBookmark].self, from: data)
        } catch {
            logger.error("Failed to load bookmarks: \(error.localizedDescription)")
        }
    }
}

// MARK: - Website data

enum BrowserWebsiteData {
    /// Removes all cookies and website data from the browser's store and its cookie backup.
    @MainActor
    static func clearAll(completion: (() -> Void)? = nil) {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) {
            // Also wipe the anti-ITP backup so nothing is restored on next sync.
            Task { await CookieBackupStore.shared.forgetAll() }
            completion?()
        }
    }
}

// MARK: - Ask Senko glyph

/// The Senko mark (ring and dot) in ember: the entry point for asking Senko.
/// Senko's own actions use the mark, never sparkles
/// (docs/design/senko-interface.md). Sized from the surrounding font.
struct AskSenkoGlyph: View {
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 22

    var body: some View {
        Image("SenkoMark")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
            .foregroundStyle(SenkoColor.ember)
            .accessibilityHidden(true)
    }
}

/// Around an Ask Senko button while Senko works with the panel minimized (every app with the panel): a quarter-open ember arc turning once every `motion.loop.cycle` (still with Reduce Motion: then a full faint ring).
struct AskSenkoWorkingRing: View {
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        Group {
            if reduceMotion {
                Circle().strokeBorder(SenkoColor.ember, lineWidth: lineWidth)
            } else {
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(SenkoColor.ember, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .padding(lineWidth / 2)
                    .rotationEffect(.degrees(turning ? 360 : 0))
                    // Shown only without Reduce Motion (the branch above).
                    .animation(SenkoMotion.loop(.cycle, reduceMotion: reduceMotion), value: turning)
                    .onAppear { turning = true }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// An editor's Ask Senko mark while Senko works with the panel minimized: `AskSenkoWorkingRing` around it, `inset`
    /// from its edges (negative: outside a small mark). The button carries `askSenkoWorkingValue`.
    func askSenkoWorkingRing(_ working: Bool, lineWidth: CGFloat = 2, inset: CGFloat = 0) -> some View {
        overlay { if working { AskSenkoWorkingRing(lineWidth: lineWidth).padding(inset) } }
    }

    /// VoiceOver's "Working…" on an Ask Senko button while Senko works with the panel minimized.
    func askSenkoWorkingValue(_ working: Bool) -> some View {
        accessibilityValue(working ? Text("Working…") : Text(verbatim: ""))
    }
}

// MARK: - Suggestions

struct BrowserSuggestionsView: View {
    let query: String
    let suggestions: [String]
    var historyStore: BrowserHistoryStore = .shared
    var showsAsk: Bool
    var onOpen: (String) -> Void
    var onEdit: (String) -> Void
    var onAsk: (String) -> Void

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The typed host, or the most recent visited domain starting with what was typed.
    private var siteSuggestion: String? {
        if BrowserInputResolver.looksLikeHost(trimmed) { return trimmed.lowercased() }
        let lower = trimmed.lowercased()
        guard !lower.contains(" ") else { return nil }
        return historyStore.entries
            .lazy
            .map { BrowserInputResolver.displayHost($0.url) }
            .first { $0.hasPrefix(lower) }
    }

    /// Google often echoes the typed host back; the site row already covers it.
    private var searchSuggestions: [String] {
        let site = siteSuggestion
        return suggestions.filter { $0.lowercased() != site }
    }

    var body: some View {
        let searchSuggestions = searchSuggestions
        ScrollView {
            VStack(spacing: 12) {
                if let site = siteSuggestion {
                    card {
                        row(icon: "globe", title: site) { onOpen(site) }
                    }
                }
                if !searchSuggestions.isEmpty {
                    card {
                        ForEach(Array(searchSuggestions.enumerated()), id: \.element) { index, suggestion in
                            HStack(spacing: 0) {
                                row(icon: "magnifyingglass", title: suggestion, bold: true) { onOpen(suggestion) }
                                Button { onEdit(suggestion) } label: {
                                    Image(systemName: "arrow.up.backward.circle")
                                        .senkoIcon(SenkoIconSize.control)
                                        .foregroundStyle(SenkoColor.secondary)
                                        .frame(width: SenkoControl.hitArea, height: 52)
                                }
                                .accessibilityLabel("Edit search")
                            }
                            if index < searchSuggestions.count - 1 {
                                Divider().padding(.leading, 52)
                            }
                        }
                    }
                }
                if showsAsk {
                    card {
                        Button { onAsk(trimmed) } label: {
                            HStack(spacing: 14) {
                                AskSenkoGlyph()
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(trimmed)
                                        .senkoType(.headline, plain: true)
                                        .foregroundStyle(SenkoColor.ink)
                                        .lineLimit(2)
                                    Text("Ask Senko")
                                        .senkoType(.body)
                                        .foregroundStyle(SenkoColor.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 60)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("browser.suggestion.ask")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(SenkoColor.paper)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .senkoCard(large: true, border: false)
    }

    private func row(icon: String, title: String, bold: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: SenkoSpace.s14) {
                SenkoRowGlyph(icon, size: SenkoIconSize.control, width: .large)
                    .foregroundStyle(SenkoColor.secondary)
                highlighted(title, bold: bold)
                    .senkoType(.headline, plain: true)
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 14)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Suggestion text with the completion (the part not typed) in bold, like a search engine.
    private func highlighted(_ text: String, bold: Bool) -> Text {
        var attributed = AttributedString(text)
        guard bold, !trimmed.isEmpty, text.lowercased().hasPrefix(trimmed.lowercased()) else {
            return Text(attributed)
        }
        let start = attributed.index(attributed.startIndex, offsetByCharacters: trimmed.count)
        attributed[start...].inlinePresentationIntent = .stronglyEmphasized
        return Text(attributed)
    }
}

// MARK: - Tab switcher

struct BrowserTabSwitcherView: View {
    @ObservedObject var pool: BrowserTabPool
    @Environment(\.dismiss) private var dismiss
    /// iPhone Duo's side rail (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    @Environment(\.senkoReduceMotion) private var reduceMotion
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 12)], spacing: 16) {
                    ForEach(pool.tabs) { tab in
                        BrowserTabCard(manager: tab.manager, isSelected: tab.id == pool.selectedTabId,
                            senkoActive: tab.inUse, enabled: !pool.isAgentBrowsing,
                            onSelect: { pool.selectedTabId = tab.id; dismiss() },
                            onClose: { close(tab.id) },
                            closeIdentifier: "browser.closeTab.\(tab.id)")
                            .senkoRowTransition()
                    }
                }.padding(18).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background(SenkoColor.paper)
            .senkoNavigationTitle(Text("Tabs"))
            .toolbar {
                // Both move to iPhone Duo's side rail while it shows (see `sideRailActions`).
                ToolbarItem(placement: .topBarLeading) {
                    if !sideRail { closeButton }
                }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    if !sideRail { newTabButton }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) { closeButton; newTabButton }
            .tracksSideRail($sideRail)
        }.tint(SenkoColor.ember)
    }

    private func close(_ id: Int) {
        withSenkoRowChange(reduceMotion: reduceMotion) {
            _ = pool.closeTab(id: id)
            pool.ensureTabForUI()
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }.buttonStyle(.senkoCircle).accessibilityLabel("Close")
    }

    private var newTabButton: some View {
        Button { pool.touchActivity(); _ = pool.newTab(forAgent: false); dismiss() }
            label: { SenkoCircleLabel(symbol: "plus") }.buttonStyle(.senkoCircle)
            .disabled(pool.isAgentBrowsing || pool.tabs.count >= BrowserTabPool.maxTabs).accessibilityLabel("New tab")
    }
}

private struct BrowserTabCard: View {
    @ObservedObject var manager: BrowserUseManager
    let isSelected: Bool
    /// Senko is on this tab (spec 2026-11-25 §4.5): a Senko mark badge over the preview.
    var senkoActive = false
    let enabled: Bool
    var onSelect: () -> Void
    var onClose: () -> Void
    let closeIdentifier: String
    @State private var preview: UIImage?
    private var hasPage: Bool { !manager.currentURL.isEmpty && manager.currentURL != "about:blank" }
    private var host: String { hasPage ? BrowserInputResolver.displayHost(manager.currentURL) : "" }
    private var title: String { manager.pageTitle.isEmpty || manager.pageTitle == "about:blank" ? (hasPage ? host : AppLocalized("New Tab")) : manager.pageTitle }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(SenkoColor.raised).aspectRatio(1, contentMode: .fit)
                        .overlay(alignment: .top) {
                            if let preview { Image(uiImage: preview).resizable().scaledToFill() }
                            else { VStack { Spacer(); BrowserSiteTile(domain: host, size: 40); Spacer() }.frame(maxWidth: .infinity) }
                        }.clipped().accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).senkoType(.footnote, emphasis: true).lineLimit(2)
                        Text(host.isEmpty ? AppLocalized("New Tab") : host).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    }.padding(SenkoSpace.s10)
                }.foregroundStyle(SenkoColor.ink).background(SenkoColor.surface)
            }.buttonStyle(.plain).disabled(!enabled).accessibilityAddTraits(isSelected ? [.isSelected] : [])
                .accessibilityValue(senkoActive ? Text("Senko is using this tab") : Text(verbatim: ""))
                .overlay(alignment: .topLeading) {
                    if senkoActive {
                        Label { Text("Senko").senkoType(.micro) } icon: {
                            SenkoMark.image(size: .small)
                        }
                        .foregroundStyle(SenkoColor.ember)
                        .padding(.horizontal, SenkoSpace.s8).padding(.vertical, SenkoSpace.s4)
                        .background(SenkoColor.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                        .padding(SenkoSpace.s6)
                        .accessibilityHidden(true)
                    }
                }
            Button(action: onClose) { SenkoCircleLabel(symbol: "xmark") }.buttonStyle(.senkoCircle).padding(SenkoSpace.s4)
                .disabled(!enabled).accessibilityLabel("Close \(title)").accessibilityIdentifier(closeIdentifier)
        }
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md)
            .strokeBorder(isSelected ? SenkoColor.ember : SenkoColor.line, lineWidth: isSelected ? SenkoBorder.strong : SenkoBorder.regular))
        .task(id: "\(manager.currentURL)|\(manager.isLoading)") {
            preview = nil
            guard hasPage, !manager.isLoading, manager.webView.bounds.width > 0 else { return }
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = 320
            let image: UIImage? = await withCheckedContinuation { continuation in
                manager.webView.takeSnapshot(with: config) { image, _ in continuation.resume(returning: image) }
            }
            guard !Task.isCancelled else { return }
            preview = image
        }
    }
}

// MARK: - Menu

enum BrowserMenuAction {
    case newTab, askSenko, settings, toggleBookmark, find, zoom, toggleDesktop, fullScreen, bookmarks, history, clearData
    /// The chat list (the Home browser): the browser closes on it.
    case chats
}

// style: exception (Style composition: composes SenkoCloseButton, SenkoRowGlyph, Style type and senkoCard tiles and groups; its own values are layout only (80 tile and 52 row minimum heights; tile, mark and divider inset are tokens))
struct BrowserMenuSheet: View {
    @ObservedObject var manager: BrowserUseManager
    @ObservedObject var pool: BrowserTabPool
    @ObservedObject var bookmarks: BrowserBookmarkStore = .shared
    var showsAskSenko: Bool
    /// "Chats" (the Home browser only).
    var showsChats = false
    /// Off while Senko is browsing: clearing would close the tab it is using.
    var canClearData = true
    var onAction: (BrowserMenuAction) -> Void
    @Environment(\.dismiss) private var dismiss

    private var hasPage: Bool { !manager.currentURL.isEmpty && manager.currentURL != "about:blank" }
    private var host: String { BrowserInputResolver.displayHost(manager.currentURL) }
    private var isBookmarked: Bool { bookmarks.contains(url: manager.currentURL) }
    private var isDesktop: Bool { pool.userAgentProfile == .desktopSafari }

    var body: some View {
        ScrollView {
            VStack(spacing: SenkoSpace.s16) {
                header
                HStack(spacing: SenkoSpace.s12) {
                    tile("New Tab", icon: "plus", disabled: pool.tabs.count >= BrowserTabPool.maxTabs) { onAction(.newTab) }
                    if showsAskSenko {
                        Button { onAction(.askSenko) } label: {
                            VStack(spacing: SenkoSpace.s8) {
                                SenkoMark.image(size: .large).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                                Text("Ask Senko").senkoType(.body).multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, SenkoSpace.s8)
                            .frame(maxWidth: .infinity, minHeight: 80)
                            .senkoCard(large: true, border: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("browser.menu.askSenko")
                    }
                    tile("Settings", icon: "gearshape") { onAction(.settings) }
                        .accessibilityIdentifier("browser.settings")
                }
                if hasPage {
                    group {
                        row(isBookmarked ? "Remove Bookmark" : "Add Bookmark",
                            icon: isBookmarked ? "bookmark.fill" : "bookmark") { onAction(.toggleBookmark) }
                        if let url = URL(string: manager.currentURL) {
                            divider
                            ShareLink(item: url) {
                                rowLabel("Share", icon: "square.and.arrow.up")
                            }
                            .buttonStyle(.plain)
                        }
                        divider
                        row("Find in Page", icon: "doc.text.magnifyingglass") { onAction(.find) }
                        divider
                        row("Zoom", icon: "textformat.size") { onAction(.zoom) }
                        divider
                        row(isDesktop ? "Mobile Site" : "Desktop Site",
                            icon: isDesktop ? "iphone" : "desktopcomputer") { onAction(.toggleDesktop) }
                        divider
                        row("Full Screen", icon: "arrow.up.left.and.arrow.down.right") { onAction(.fullScreen) }
                    }
                } else {
                    group {
                        row(isDesktop ? "Mobile Site" : "Desktop Site",
                            icon: isDesktop ? "iphone" : "desktopcomputer") { onAction(.toggleDesktop) }
                    }
                }
                group {
                    row("Bookmarks", icon: "book") { onAction(.bookmarks) }
                    divider
                    row("History", icon: "clock.arrow.circlepath") { onAction(.history) }
                    if showsChats {
                        divider
                        row("Chats", icon: "bubble.left.and.bubble.right") { onAction(.chats) }
                            .accessibilityIdentifier("browser.menu.chats")
                    }
                }
                // Destructive and rare, so it lives at the end of the menu rather than in the toolbar.
                group {
                    Button { onAction(.clearData) } label: {
                        rowLabel("Close tabs and clear data", icon: "trash", color: SenkoColor.error)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canClearData)
                    .opacity(canClearData ? 1 : SenkoOpacity.disabled)
                    .accessibilityIdentifier("browser.clearData")
                }
            }
            .padding(SenkoSpace.s16)
        }
        .background(SenkoColor.paper)
        .tint(SenkoColor.ember)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("browser.menuSheet")
    }

    private var header: some View {
        HStack(spacing: SenkoSpace.s12) {
            if hasPage {
                BrowserSiteTile(domain: host, size: SenkoControl.Circle.diameter)
            } else {
                // The full-colour mark (not the ember template), as before.
                Image(SenkoMark.name).resizable().frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(hasPage ? (manager.pageTitle.isEmpty ? host : manager.pageTitle) : String(localized: "New Tab"))
                    .senkoType(.headline)
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(1)
                if hasPage {
                    Text(host)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            SenkoCloseButton { dismiss() }
        }
    }

    private func tile(_ title: LocalizedStringKey, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: SenkoSpace.s8) {
                Image(systemName: icon).senkoIcon(SenkoIconSize.large)
                Text(title).senkoType(.body).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, SenkoSpace.s8)
            .frame(maxWidth: .infinity, minHeight: 80)
            .senkoCard(large: true, border: false)
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? SenkoColor.secondary.opacity(SenkoOpacity.disabled) : SenkoColor.ink)
        .disabled(disabled)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .senkoCard(large: true, border: false)
    }

    /// Under the row's title: the row's 16 inset, its 24 glyph column and the 16 gap.
    private var divider: some View { Divider().padding(.leading, SenkoSpace.s16 + SenkoIconSize.large + SenkoSpace.s16) }

    private func row(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { rowLabel(title, icon: icon) }
            .buttonStyle(.plain)
    }

    private func rowLabel(_ title: LocalizedStringKey, icon: String, color: Color = SenkoColor.ink) -> some View {
        HStack(spacing: SenkoSpace.s16) {
            SenkoRowGlyph(icon, size: SenkoIconSize.control, width: .large)
            Text(title).senkoType(.headline, plain: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, SenkoSpace.s16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

// MARK: - Bookmarks list

struct BrowserBookmarksView: View {
    @ObservedObject var store: BrowserBookmarkStore = .shared
    var onOpen: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if store.bookmarks.isEmpty {
                    SenkoSectionEmpty("No bookmarks yet", systemImage: "bookmark",
                                      message: "Add a page from the browser menu to find it here.")
                        .frame(maxHeight: .infinity)
                } else {
                    List {
                        ForEach(store.bookmarks) { bookmark in
                            Button {
                                onOpen(bookmark.url)
                                dismiss()
                            } label: {
                                HStack(spacing: SenkoSpace.s12) {
                                    BrowserSiteTile(domain: bookmark.domain, size: 32)
                                    VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                                        Text(bookmark.title.isEmpty ? bookmark.domain : bookmark.title)
                                            .senkoType(.body)
                                            .foregroundStyle(SenkoColor.ink)
                                            .lineLimit(1)
                                        Text(bookmark.domain)
                                            .senkoType(.caption)
                                            .foregroundStyle(SenkoColor.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(minHeight: SenkoControl.hitArea)
                            }
                            .listRowBackground(SenkoColor.surface)
                        }
                        .onDelete { store.remove(atOffsets: $0) }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(SenkoColor.paper)
            .senkoNavigationTitle(Text("Bookmarks"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", systemImage: "checkmark") }
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        .tint(SenkoColor.ember)
    }
}

// MARK: - Zoom

enum BrowserZoom {
    static let steps: [CGFloat] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    static func next(after value: CGFloat) -> CGFloat {
        steps.first { $0 > value + 0.001 } ?? steps.last!
    }

    static func previous(before value: CGFloat) -> CGFloat {
        steps.last { $0 < value - 0.001 } ?? steps.first!
    }
}

struct BrowserZoomBar: View {
    let zoom: CGFloat
    var onChange: (CGFloat) -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: SenkoSpace.s4) {
            SenkoIconButton("minus", label: "Zoom out") { onChange(BrowserZoom.previous(before: zoom)) }
                .disabled(zoom <= BrowserZoom.steps.first! + 0.001)
            SenkoChip(value: zoom.formatted(FloatingPointFormatStyle<CGFloat>.Percent().precision(.fractionLength(0))), isSelected: false) { onChange(1) }
                .monospacedDigit()
                .frame(minWidth: 72)
                .accessibilityLabel("Reset zoom")
                .accessibilityValue(Text(zoom, format: .percent.precision(.fractionLength(0))))
            SenkoIconButton("plus", label: "Zoom in") { onChange(BrowserZoom.next(after: zoom)) }
                .disabled(zoom >= BrowserZoom.steps.last! - 0.001)
            Spacer(minLength: 0)
            SenkoIconButton("xmark", label: "Close zoom", action: onClose)
        }
        .padding(.horizontal, SenkoSpace.s8)
        .background(SenkoColor.surface)
    }
}
