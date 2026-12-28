import SwiftUI
import WebKit

/// The browser: the selected tab's live web view with an address bar, the Ask
/// Senko button and panel, toolbar, downloads banner, start page and, while the
/// agent works, an overlay that blocks input under the panel (browser-automation
/// spec §8.4; Ask Senko in the Browser spec 2026-11-25 §4.5).
struct BrowserSheetView: View {
    @ObservedObject var pool: BrowserTabPool
    var isAgentBusy: Bool = false
    var showsCloseButton: Bool = false
    /// Whose chat Ask Senko's panel talks to: the Home browser's Browser chat, or the chat that opened this browser.
    /// Nil (Tool Live): no Ask Senko.
    let askTarget: BrowserAskModel.Target?
    var onTakeover: (() -> Void)?
    /// "Chats" in the menu (the Home browser): closes the browser on the chat list.
    var onShowChats: (() -> Void)?
    /// Held here, not by the screen, so the panel outlives a moment with no tab (closing every tab).
    @StateObject private var ask: BrowserAskModel

    init(pool: BrowserTabPool, isAgentBusy: Bool = false, showsCloseButton: Bool = false,
         askTarget: BrowserAskModel.Target? = nil, onTakeover: (() -> Void)? = nil, onShowChats: (() -> Void)? = nil) {
        self.pool = pool
        self.isAgentBusy = isAgentBusy
        self.showsCloseButton = showsCloseButton
        self.askTarget = askTarget
        self.onTakeover = onTakeover
        self.onShowChats = onShowChats
        _ask = StateObject(wrappedValue: BrowserAskModel(pool: pool, target: askTarget ?? .home,
                                                         ui: BrowserSheetHostUI(pool: pool)))
    }

    private var isHome: Bool { if case .home = askTarget { true } else { false } }

    var body: some View {
        Group {
            if let manager = pool.activeManager {
                BrowserScreen(pool: pool, manager: manager, ask: ask, canAsk: askTarget != nil, isAgentBusy: isAgentBusy,
                              showsCloseButton: showsCloseButton, onTakeover: onTakeover, onShowChats: onShowChats,
                              askTarget: askTarget)
            } else {
                SenkoSpinner()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SenkoColor.paper)
                    .onAppear { pool.ensureTabForUI() }
            }
        }
        .onAppear {
            pool.ensureTabForUI()
            // The Browser chat's row in the chat list opened the Home browser for its panel.
            if isHome, BrowserEditorDocuments.takeAskRequest() { Task { await ask.open() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .senkoBrowserOpenAsk)) { _ in
            guard isHome, BrowserEditorDocuments.takeAskRequest() else { return }
            Task { await ask.open() }
        }
        .onDisappear {
            // The browser closing takes the panel with it (spec §4.6): the host is released, the pool given back.
            ask.close()
            for tab in pool.tabs { tab.manager.restoreViewportFrame() }
        }
    }
}

/// The toolbar's open-tabs glyph: the count in a small square.
struct BrowserTabsGlyph: View {
    let count: Int

    var body: some View {
        SenkoRollingCount(count)
            .senkoType(.micro, emphasis: true).lineLimit(1)
            // A glyph: the count stays its size in the 18 box (at most three tabs, one digit).
            .dynamicTypeSize(.large)
            .frame(width: SenkoIconSize.control, height: SenkoIconSize.control)
            // A digit on its way out is not drawn outside the box.
            .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.xs))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xs).stroke(lineWidth: SenkoBorder.strong))
    }
}

// MARK: - Screen

private struct BrowserScreen: View {
    @ObservedObject var pool: BrowserTabPool
    @ObservedObject var manager: BrowserUseManager
    @ObservedObject var ask: BrowserAskModel
    let canAsk: Bool
    let isAgentBusy: Bool
    let showsCloseButton: Bool
    var onTakeover: (() -> Void)?
    var onShowChats: (() -> Void)?
    /// Goes with the browser to a window of its own (`opensInWindow`).
    var askTarget: BrowserAskModel.Target?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @Environment(\.senkoCloseWindow) private var closeWindow
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.windowSize) private var windowSize
    /// The collapsed panel sheet's top (global), so the page and toolbar end above it.
    @State private var askCollapsedTop: CGFloat?
    @State private var screenBottom: CGFloat = 0
    @StateObject private var suggestions = BrowserSuggestionProvider()
    @ObservedObject private var downloads = BrowserDownloadCenter.shared
    @FocusState private var addressFocused: Bool
    @State private var address = ""
    @State private var selection: TextSelection?
    @State private var showTabs = false
    @State private var showMenu = false
    @State private var pendingMenuAction: BrowserMenuAction?
    @State private var showSettings = false
    @State private var showBookmarks = false
    @State private var showHistory = false
    @State private var showZoom = false
    @State private var zoom: CGFloat = 1
    @State private var fullScreen = false
    @State private var confirmFire = false
    @State private var dismissedDownloads: Set<UUID> = []
    /// iPhone Duo's outer display: Close and Ask Senko move to the side rail (see `sideRailActions`).
    @State private var sideRail = WindowMetrics.hasSideRail()

    private var hasPage: Bool { !manager.currentURL.isEmpty && manager.currentURL != "about:blank" }
    private var isHTTPS: Bool { manager.currentURL.lowercased().hasPrefix("https://") }
    private var trimmedAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Ask Senko placement (as OfficeEditorView)

    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: sideRail)
    }

    /// Close (Done in a chat's browser) and Ask Senko are in Duo's side rail, whoever opened the browser (user rule:
    /// every ✕ and top icon goes in the rail).
    private var browserOnRail: Bool { sideRail && !fullScreen }

    /// The side column's width while the panel is open there; 0 otherwise.
    private var askSideWidth: CGFloat {
        guard ask.isShowing, case .side(let width) = askPlacement else { return 0 }
        return width
    }

    /// The phone sheet open: the page and toolbar end at its collapsed top, so nothing hides under it collapsed.
    private var askBottomInset: CGFloat {
        guard ask.isShowing, askPlacement == .sheet, let top = askCollapsedTop else { return 0 }
        return max(0, screenBottom - top)
    }

    /// One rail item and the gap under it (WindowMetrics.sideRailSlot), as OfficeEditorView.
    private var railStep: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + 12
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if !fullScreen { addressRow }
                webArea
                downloadBanner
                if !addressFocused && !fullScreen {
                    if showZoom {
                        BrowserZoomBar(zoom: zoom, onChange: setZoom, onClose: { showZoom = false })
                    }
                    toolbar
                }
            }
            .padding(.trailing, askSideWidth)
            .padding(.bottom, askBottomInset)
            askPanel
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { screenBottom = $0 }
        .onPreferenceChange(EditorChatCollapsedTopKey.self) { askCollapsedTop = $0 }
        .onChange(of: ask.isShowing) { _, shown in if !shown { askCollapsedTop = nil } }
        .background(SenkoColor.paper)
        .tint(SenkoColor.ember)
        .sideRailActions(browserOnRail) {
            closeButton
            // While the panel shows its own model and Minimize take the next slots; minimized, Ask brings it back.
            if canAsk, !ask.isShowing { askButton }
        }
        .tracksSideRail($sideRail)
        .onAppear { refreshAddress() }
        .onChange(of: manager.currentURL) { _, _ in if !addressFocused { refreshAddress() } }
        // While Senko loads a page, the pill shows where it is going.
        .onChange(of: manager.isLoading) { _, _ in if !addressFocused { refreshAddress() } }
        .onChange(of: isAgentBusy) { _, _ in if !addressFocused { refreshAddress() } }
        // Not keyed on the tab: a remount would dismiss the tab switcher
        // while it closes or switches tabs.
        .onChange(of: pool.selectedTabId) { _, _ in
            addressFocused = false
            showZoom = false
            zoom = manager.webView.pageZoom
            refreshAddress()
        }
        .onChange(of: addressFocused) { _, focused in
            if focused {
                address = manager.currentURL == "about:blank" ? "" : manager.currentURL
                selection = TextSelection(range: address.startIndex..<address.endIndex)
            } else {
                suggestions.clear()
                refreshAddress()
            }
        }
        .onChange(of: address) { _, text in
            if addressFocused { suggestions.update(query: text) }
        }
        .sheet(isPresented: $showTabs) {
            BrowserTabSwitcherView(pool: pool)
                .senkoMacSheet(width: 640, height: 560)
        }
        .sheet(isPresented: $showMenu, onDismiss: {
            guard let action = pendingMenuAction else { return }
            pendingMenuAction = nil
            handle(action)
        }) {
            BrowserMenuSheet(manager: manager, pool: pool, showsAskSenko: canAsk, showsChats: onShowChats != nil,
                             canClearData: !isAgentBusy) { action in
                pendingMenuAction = action
                showMenu = false
            }
            .senkoMacSheet(width: 460, height: 540)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { BrowserManagementView(pool: pool) }
                .senkoMacSheet(width: 680, height: 580)
        }
        .sheet(isPresented: $showBookmarks) {
            BrowserBookmarksView { open($0) }
                .senkoMacSheet(width: 580, height: 540)
        }
        .sheet(isPresented: $showHistory) {
            BrowserHistoryView { open($0) }
                .senkoMacSheet(width: 580, height: 540)
        }
        // An alert, not a confirmation dialog: on iPhone the dialog shows as a popover without Cancel.
        .alert("Close all tabs and clear browsing data?", isPresented: $confirmFire) {
            Button("Close tabs and clear data", role: .destructive, action: fire)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This closes your tabs and clears browsing history, cookies, and site data.")
        }
    }

    // MARK: Address row

    private var addressRow: some View {
        HStack(spacing: 8) {
            // In the Duo's side rail, Close and Ask Senko sit beside the clock instead.
            let inRail = browserOnRail
            if showsCloseButton && !inRail && !isStandaloneWindow {
                closeButton.opensInWindow {
                    // This browser's own tabs go with it: the window finds them by a key of its own.
                    let key = UUID().uuidString
                    MacAppWindowBridge.shared.registerChatBrowser(sessionId: key, pool: pool, askTarget: askTarget,
                                                                  onTakeover: onTakeover ?? {})
                    return .chatBrowser(sessionId: key)
                }
            }
            addressPill
            if canAsk, !inRail { askButton }
            if !showsCloseButton, !inRail, !isStandaloneWindow {
                Button { dismiss() } label: { Label("Done", systemImage: "checkmark") }
                    .labelStyle(.titleAndIcon)
                    .senkoType(.body, emphasis: true)
            }
        }
        .padding(.horizontal, SenkoSpace.s12)
        .padding(.vertical, SenkoSpace.s6)
        // The Duo's outer display has no top safe area (the clock lives in the side rail), so the
        // pill would sit against the rounded screen edge.
        .padding(.top, sideRail ? SenkoSpace.s14 : 0)
        .background(SenkoColor.paper)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            SenkoCircleLabel(symbol: "xmark")
        }
        .buttonStyle(.senkoCircle)
        .accessibilityLabel("Close browser")
        #if targetEnvironment(macCatalyst)
        .keyboardShortcut(.escape, modifiers: [])
        #endif
    }

    private var addressPill: some View {
        HStack(spacing: 6) {
            leadingControl
            TextField("Search or enter address", text: $address, selection: $selection)
                .focused($addressFocused)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)
                .senkoType(.headline, plain: true)
                .foregroundStyle(SenkoColor.ink)
                .multilineTextAlignment(addressFocused ? .leading : .center)
                // A search can be Arabic, an address is Latin: the field follows what's typed.
                .contentDirection(of: address, otherwise: layoutDirection)
                .accessibilityIdentifier("browser.address")
                .accessibilityLabel("Website address")
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button { addressFocused = false } label: {
                            Label("Dismiss keyboard", systemImage: "keyboard.chevron.compact.down")
                        }
                    }
                }
            trailingControls
        }
        .padding(.horizontal, SenkoSpace.s8)
        .frame(minHeight: SenkoControl.Field.height)
        .background(SenkoColor.surface, in: Capsule())
        .overlay(Capsule().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .disabled(isAgentBusy)
    }

    @ViewBuilder
    private var leadingControl: some View {
        if addressFocused {
            Button { addressFocused = false } label: {
                Image(systemName: "chevron.backward").senkoIcon(SenkoIconSize.control).frame(width: 32, height: 40)
            }
            .accessibilityLabel("Cancel")
        } else if manager.isLoading {
            SenkoSpinner().frame(width: 32, height: 40)
        } else if hasPage {
            Image(systemName: isHTTPS ? "lock.fill" : "exclamationmark.shield")
                .senkoIcon(SenkoIconSize.control)
                .foregroundStyle(isHTTPS ? SenkoColor.secondary : SenkoColor.error)
                .frame(width: 32, height: 40)
                .accessibilityLabel(isHTTPS ? Text("Secure connection") : Text("Not secure"))
        } else {
            Image(systemName: "magnifyingglass").senkoIcon(SenkoIconSize.control)
                .foregroundStyle(SenkoColor.secondary).frame(width: 32, height: 40)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var trailingControls: some View {
        if addressFocused {
            if !address.isEmpty {
                Button { address = "" } label: {
                    Image(systemName: "xmark.circle.fill").senkoIcon(SenkoIconSize.control)
                        .foregroundStyle(SenkoColor.secondary).frame(width: 36, height: 40)
                }
                .accessibilityLabel("Clear address")
            }
        } else if hasPage {
            Button {
                if manager.isLoading { manager.stopLoading() } else { manager.reload() }
            } label: {
                Image(systemName: manager.isLoading ? "xmark" : "arrow.clockwise").senkoIcon(SenkoIconSize.control)
                    .frame(width: 36, height: 40)
            }
            .accessibilityLabel(manager.isLoading ? Text("Stop loading") : Text("Reload"))
            if let url = URL(string: manager.currentURL) {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up").senkoIcon(SenkoIconSize.control).frame(width: 36, height: 40)
                }
                .accessibilityLabel("Share")
            }
        }
    }

    // MARK: Ask Senko

    /// Opens the panel over (or beside) the page; the browser stays.
    private var askButton: some View {
        Button { openAsk() } label: { askGlyph }
            .buttonStyle(.plain)
            .accessibilityLabel("Ask Senko")
            .accessibilityValue(ask.isMinimized && ask.isWorking ? Text("Working…") : Text(verbatim: ""))
            .accessibilityIdentifier("browser.askSenko")
    }

    private var askGlyph: some View {
        BrowserAskGlyph(working: ask.isMinimized && ask.isWorking)
    }

    private func openAsk(draft: String? = nil) {
        addressFocused = false
        Task { await ask.open(draft: draft) }
    }

    /// Ask Senko's chat panel: the phone's sheet over the page (the agent overlay stays under it) or a side column.
    @ViewBuilder private var askPanel: some View {
        if ask.isShowing, let session = ask.session, let host = ask.host {
            // On Duo's rail, Close keeps the first slot; the panel's model and Minimize go under it. Minimize, not ✕:
            // a second ✕ under the browser's read as one too many, and hiding the panel leaves Senko working.
            EditorChatPanel(session: session, state: host.state, idPrefix: "browser.ask",
                            railTopInset: browserOnRail && askPlacement == .sheet ? railStep : 0,
                            onMinimize: { ask.minimize() }, earlierInChat: true) {
                ask.close()
            }
            .id(ObjectIdentifier(host))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Web area

    private var webArea: some View {
        ZStack {
            BrowserLiveWebView(manager: manager)
            if let error = manager.loadError {
                WebLoadErrorOverlay(error: error) { manager.retryFailedLoad() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SenkoColor.paper)
            } else if !hasPage, !manager.isLoading, !isAgentBusy {
                BrowserStartPage(onOpen: open)
            }
            if addressFocused, !trimmedAddress.isEmpty {
                BrowserSuggestionsView(query: address, suggestions: suggestions.suggestions, showsAsk: canAsk,
                                       onOpen: open, onEdit: { address = $0 },
                                       onAsk: { query in openAsk(draft: query) })
            }
            if isAgentBusy { BrowserAgentOverlay(onTakeover: onTakeover) }
            if fullScreen {
                VStack {
                    HStack {
                        Spacer()
                        Button { fullScreen = false } label: {
                            Label("Exit full screen", systemImage: "arrow.down.right.and.arrow.up.left")
                                .labelStyle(.iconOnly)
                                // style: exception (Camera and media overlays: the glass control over the full-screen page)
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .padding(12)
                    }
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Downloads banner

    @ViewBuilder
    private var downloadBanner: some View {
        let sid = pool.sessionId ?? ""
        let cards = sid.isEmpty ? [] : downloads.downloads(for: sid).filter { !dismissedDownloads.contains($0.id) }
        if !cards.isEmpty {
            VStack(spacing: SenkoSpace.s6) {
                ForEach(cards.suffix(3)) { entry in
                    BrowserDownloadCardRow(entry: entry, onOpen: nil) {
                        dismissedDownloads.insert(entry.id)
                        downloads.dismiss(id: entry.id)
                    }
                }
            }
            .padding(.horizontal, SenkoSpace.s12)
            .padding(.vertical, SenkoSpace.s6)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 0) {
            toolbarButton("Back", icon: "chevron.backward", disabled: isAgentBusy || !manager.canGoBack) {
                manager.goBack()
            }
            toolbarButton("Forward", icon: "chevron.forward", disabled: isAgentBusy || !manager.canGoForward) {
                manager.goForward()
            }
            SenkoIconButton(label: Text("\(pool.tabs.count) open tabs"), fillSlot: true) {
                pool.touchActivity()
                showTabs = true
            } glyph: {
                BrowserTabsGlyph(count: pool.tabs.count)
            }
            .disabled(isAgentBusy)
            .accessibilityIdentifier("browser.tabs")
            toolbarButton("More", icon: "ellipsis.circle", disabled: false) {
                pool.touchActivity()
                showMenu = true
            }
            .accessibilityIdentifier("browser.menu")
        }
        .padding(.horizontal, SenkoSpace.s8)
        .background(SenkoColor.paper)
    }

    /// The whole weighted slot is the target, as before.
    private func toolbarButton(_ label: LocalizedStringKey, icon: String, disabled: Bool,
                               action: @escaping () -> Void) -> some View {
        SenkoIconButton(icon, label: label, fillSlot: true, action: action)
            .disabled(disabled)
    }

    // MARK: Actions

    /// The page's host; while Senko loads a page, the host it is loading (spec §4.5).
    private func refreshAddress() {
        if isAgentBusy, manager.isLoading, let loading = manager.lastRequestedURL?.absoluteString,
           loading != "about:blank" {
            address = BrowserInputResolver.displayHost(loading)
            return
        }
        address = hasPage ? BrowserInputResolver.displayHost(manager.currentURL) : ""
    }

    private func submit() {
        guard let url = BrowserInputResolver.resolve(address) else { return }
        open(url.absoluteString)
    }

    private func open(_ text: String) {
        addressFocused = false
        suggestions.clear()
        pool.touchActivity()
        let target = BrowserInputResolver.resolve(text)?.absoluteString ?? text
        manager.loadURL(target)
        address = BrowserInputResolver.displayHost(target)
    }

    private func setZoom(_ value: CGFloat) {
        zoom = value
        manager.webView.pageZoom = value
    }

    private func handle(_ action: BrowserMenuAction) {
        switch action {
        case .newTab:
            pool.touchActivity()
            _ = pool.newTab(forAgent: false)
        case .askSenko: openAsk()
        case .chats:
            onShowChats?()
            if let closeWindow { closeWindow() } else { dismiss() }
        case .settings: showSettings = true
        case .toggleBookmark:
            BrowserBookmarkStore.shared.toggle(url: manager.currentURL, title: manager.pageTitle)
        case .find:
            manager.webView.isFindInteractionEnabled = true
            manager.webView.findInteraction?.presentFindNavigator(showingReplace: false)
        case .zoom:
            zoom = manager.webView.pageZoom
            showZoom = true
        case .toggleDesktop:
            pool.setUserAgentProfile(pool.userAgentProfile == .desktopSafari ? .mobileSafari : .desktopSafari)
        case .fullScreen: fullScreen = true
        case .bookmarks: showBookmarks = true
        case .history: showHistory = true
        case .clearData: confirmFire = true
        }
    }

    /// Closes every tab, opens a fresh one, clears history and website data.
    private func fire() {
        for tab in pool.tabs { _ = pool.closeTab(id: tab.id) }
        pool.ensureTabForUI()
        BrowserHistoryStore.shared.clearAll()
        BrowserWebsiteData.clearAll()
    }
}

// MARK: - Live web view

/// Hosts the manager's current web view; keyed on its identity so a rebuilt
/// web view (UA or viewport change) remounts.
private struct BrowserLiveWebView: View {
    @ObservedObject var manager: BrowserUseManager

    var body: some View {
        BrowserWebView(manager: manager)
            .id(ObjectIdentifier(manager.webView))
    }
}

// MARK: - Agent overlay

/// While the agent browses: a light dim that swallows touches, and a card
/// saying so with an optional Take control button.
struct BrowserAgentOverlay: View {
    var onTakeover: (() -> Void)?

    var body: some View {
        ZStack(alignment: .bottom) {
            SenkoColor.scrim
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)
            HStack(spacing: SenkoSpace.s12) {
                SenkoSpinner()
                Text("Senko is browsing").senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                Spacer(minLength: SenkoSpace.s8)
                if let onTakeover {
                    Button(action: onTakeover) { Label("Take control", systemImage: "hand.raised") }
                        .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
                }
            }
            .padding(SenkoSpace.s14)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous))
            .shadow(color: SenkoColor.shadow, radius: SenkoElevation.menu, y: SenkoSpace.s4)
            .padding(SenkoSpace.s16)
        }
    }
}

// MARK: - Start page

/// The blank-tab page: the Senko mark, favourite bookmarks and frequently
/// visited sites.
struct BrowserStartPage: View {
    var onOpen: (String) -> Void
    @ObservedObject private var bookmarks = BrowserBookmarkStore.shared
    @ObservedObject private var history = BrowserHistoryStore.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    /// Up to 8 web hosts by visit count (ties by name), `www.` stripped; each
    /// opens the scheme and host of its newest entry. Only http(s) counts: a
    /// `senko://workspace/app/index.html` visit has no site root to open, and
    /// `senko://workspace` is a folder the browser cannot load.
    static func frequentSites(_ entries: [BrowserHistoryEntry], limit: Int = 8) -> [(host: String, url: String)] {
        var counts: [String: Int] = [:]
        var newest: [String: (Date, String)] = [:]
        for entry in entries {
            guard let url = URL(string: entry.url), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", let rawHost = url.host, !rawHost.isEmpty
            else { continue }
            let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
            counts[host, default: 0] += 1
            if newest[host].map({ entry.timestamp > $0.0 }) ?? true {
                newest[host] = (entry.timestamp, "\(scheme)://\(rawHost)")
            }
        }
        return counts.keys
            .sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : $0 < $1 }
            .prefix(limit)
            .map { ($0, newest[$0]!.1) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    SenkoMark.image(size: .lockup)
                        .foregroundStyle(SenkoColor.ember)
                        .accessibilityHidden(true)
                    Text(verbatim: "Senko")
                        // style: exception (Brand marks and mascot: the "Senko" wordmark under the mark, its drawn size and weight)
                        .font(.custom("Manrope-Bold", size: 34, relativeTo: .largeTitle))
                        .foregroundStyle(SenkoColor.ink)
                }
                .padding(.top, 36)
                let favorites = Array(bookmarks.bookmarks.prefix(8))
                if !favorites.isEmpty {
                    section("Favorites") {
                        ForEach(favorites) { tile(title: $0.title.isEmpty ? $0.domain : $0.title, domain: $0.domain, url: $0.url) }
                    }
                }
                let frequent = Self.frequentSites(history.entries)
                if !frequent.isEmpty {
                    section("Frequently Visited") {
                        ForEach(frequent, id: \.host) { tile(title: $0.host, domain: $0.host, url: $0.url) }
                    }
                }
                if favorites.isEmpty && frequent.isEmpty {
                    Text("Search or type an address above. Your favorites and the sites you visit most will show here.")
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 300)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(SenkoColor.paper)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).senkoType(.headline).foregroundStyle(SenkoColor.ink)
            LazyVGrid(columns: columns, spacing: 16) { content() }
        }
    }

    private func tile(title: String, domain: String, url: String) -> some View {
        Button { onOpen(url) } label: {
            VStack(spacing: 6) {
                BrowserSiteTile(domain: domain, size: 52)
                Text(title).senkoType(.caption).foregroundStyle(SenkoColor.ink).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 80)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Ask Senko's mark: a bare glyph in the bar, the rail's glass circle (as Close above it) on iPhone Duo's side rail.
/// While Senko works with the panel minimized, an ember ring turns around it.
private struct BrowserAskGlyph: View {
    var working = false
    @Environment(\.isInSideRail) private var inSideRail
    var body: some View {
        if inSideRail {
            AskSenkoGlyph().sideRailCircle()
                .overlay { if working { AskSenkoWorkingRing(lineWidth: SenkoControl.Spinner.stroke) } }
        } else {
            AskSenkoGlyph()
                .foregroundStyle(SenkoColor.ember)
                .frame(width: 44, height: 44)
                .overlay { if working { AskSenkoWorkingRing(lineWidth: SenkoControl.Spinner.stroke).padding(5) } }
                .contentShape(Rectangle())
        }
    }
}
