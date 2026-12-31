import Combine
import Foundation
import WebKit

/// Ask Senko's panel in the Browser (spec 2026-11-25 §4.2, §4.5, §4.6): owns the `BrowserEditorHost` and the panel's
/// `EditorChatSession` while the panel is open.
///
/// - `.home`: the Home browser. The panel holds the Browser chat (`BrowserEditorHost.documentRef`) embedded, and that
///   chat borrows the Home pool once it is attached, so its `browser_use` drives the tabs the user sees. Closing gives
///   the pool back (and the tabs its run held, C2) and stops a running turn, like every editor's panel.
/// - `.chat(vm)`: a browser opened from a chat. The host attaches tools-only to that chat (C4): the chat stays a normal
///   chat, its pool is already the visible one, and closing the panel leaves its run going (Review Focus #1).
///
/// Every path that drops the host releases it first (`close()`, the session closing on ✕ or backgrounding). A model
/// dropped while still open (an iPad scene destroyed without `onDisappear`) does the same from its deinit, on the main
/// actor: the session closes, the Home pool goes back and the host is released.
@MainActor
final class BrowserAskModel: ObservableObject {
    enum Target {
        case home
        case chat(AIChatViewModel)

        /// Ask Senko in the browser `vm` opened: lends the browser's tools to that chat, except in an editor's panel
        /// chat (embedded), which already belongs to its editor, or a Code project's conversation wherever it is shown
        /// (the browser's tools are not the project's); then there's no Ask (Android: ChatScreenOverlays).
        @MainActor static func forChat(_ vm: AIChatViewModel) -> Target? {
            vm.isEmbedded || vm.isCodeConversationNow ? nil : .chat(vm)
        }
    }

    let pool: BrowserTabPool
    let target: Target
    /// Strong: the host holds it weakly.
    private let ui: BrowserHostUI
    private let bookmarks: BrowserBookmarkStore
    private let history: BrowserHistoryStore
    /// Where the Browser chat comes from for `.home` (tests pass a scripted one); nil uses the cache.
    private let loadVM: ((DocumentRef) async -> AIChatViewModel)?

    /// Set while the panel shows (from `open()` until a close).
    @Published private(set) var host: BrowserEditorHost?
    @Published private(set) var session: EditorChatSession?
    @Published private(set) var isOpen = false
    /// Minimized (the panel's Minimize, or Back): the panel is hidden, the session stays attached and a run goes on.
    /// The Ask button brings it back (`open()`); a close still ends it.
    @Published private(set) var isMinimized = false
    /// The attached chat is running a turn: the Ask button's ring while the panel is minimized.
    @Published private(set) var isWorking = false

    /// The panel shows: open and not minimized.
    var isShowing: Bool { isOpen && !isMinimized }

    /// The Browser chat borrowing the Home pool, until the close gives it back.
    private var borrower: AIChatViewModel?
    /// Text for the composer once the chat is attached (the address bar's "Ask Senko" row).
    private var pendingDraft: String?
    private var subscriptions: Set<AnyCancellable> = []
    /// What the deinit still has to undo when the model goes without a close.
    private let leftovers = Leftovers()

    init(pool: BrowserTabPool, target: Target, ui: BrowserHostUI, bookmarks: BrowserBookmarkStore = .shared,
         history: BrowserHistoryStore = .shared, loadVM: ((DocumentRef) async -> AIChatViewModel)? = nil) {
        self.pool = pool
        self.target = target
        self.ui = ui
        self.bookmarks = bookmarks
        self.history = history
        self.loadVM = loadVM
    }

    deinit {
        // Nonisolated: hop to the main actor with the handle only, never with self.
        let pending = self.leftovers
        Task { @MainActor in pending.finish() }
    }

    /// Shows the panel and attaches its chat. `draft` goes in the composer once attached. While open, only the draft
    /// changes.
    func open(draft: String? = nil) async {
        if let draft, !draft.isEmpty { pendingDraft = draft }
        isMinimized = false
        if let session {
            if let vm = session.vm, session.isOpen {
                // Back from the page a card opened: the reply that waited there goes on. The tabs stay held.
                if vm.browserTakeoverIsCheckout { vm.resumeFromBrowserTakeover() }
                applyDraft(vm)
            }
            return
        }
        let host = BrowserEditorHost(pool: pool, bookmarks: bookmarks, history: history, ui: ui)
        let session: EditorChatSession
        switch target {
        case .home:
            if let loadVM {
                session = EditorChatSession(ref: BrowserEditorHost.documentRef, host: host, loadVM: loadVM)
            } else {
                session = EditorChatSession(ref: BrowserEditorHost.documentRef, host: host)
            }
        case .chat(let vm):
            // Tools-only on the chat that owns the pool, never a Browser document draft (C4).
            session = EditorChatSession(ref: BrowserEditorHost.documentRef, host: host, mode: .toolsOnly,
                                        loadVM: { _ in vm })
        }
        self.host = host
        self.session = session
        leftovers.hold(session: session, host: host, pool: pool)
        isOpen = true
        // The panel opens the session too (its `.task`); whichever open attaches, the borrow follows it.
        session.$isOpen
            .filter { $0 }
            .sink { [weak self, weak session] _ in
                MainActor.assumeIsolated {
                    guard let self, let session, self.session === session, let vm = session.vm else { return }
                    self.attached(vm)
                }
            }
            .store(in: &subscriptions)
        // ✕, or the app going to the background: the panel goes and the host is released.
        session.closed
            .sink { [weak self, weak session] in
                MainActor.assumeIsolated {
                    guard let self, let session, self.session === session else { return }
                    self.finishClose()
                }
            }
            .store(in: &subscriptions)
        await session.open()
    }

    /// Hides the panel and leaves its chat attached, so Senko keeps working (and the Home pool stays lent). No-op when
    /// closed.
    func minimize() {
        guard isOpen else { return }
        isMinimized = true
    }

    /// Takes the panel away: the session detaches (a Home run stops; a chat's run goes on), the Home pool goes back,
    /// and the host is released. Idempotent.
    func close() {
        guard let session else { return }
        session.close()
        // `closed` fired only if the session was open or loading; finish either way.
        if self.session === session { finishClose() }
    }

    private func attached(_ vm: AIChatViewModel) {
        if case .home = target {
            vm.borrowBrowserPool(pool)
            borrower = vm
            leftovers.borrower = vm
        }
        takeCheckouts(of: vm)
        applyDraft(vm)
        vm.$isProcessing
            .removeDuplicates()
            .sink { [weak self] working in MainActor.assumeIsolated { self?.isWorking = working } }
            .store(in: &subscriptions)
        if let host { Task { await host.refreshSuggestions() } }
    }

    /// A card's "Pay in browser" opens the page in these tabs, and the panel gets out of its way. In a chat's browser the
    /// chat's own screen opens it, while there is one.
    private func takeCheckouts(of vm: AIChatViewModel) {
        guard leftovers.cards == nil else { return }
        let home = if case .home = target { true } else { false }
        leftovers.takeCards(of: vm) { [weak vm] url in
            guard let vm else { return false }
            if !home, let screen = vm.richBlockOpenInBrowser { return screen(url) }
            vm.showCheckout(url)
            return true
        }
        pool.$checkoutTap
            .dropFirst()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.minimize() } }
            .store(in: &subscriptions)
    }

    private func applyDraft(_ vm: AIChatViewModel) {
        guard let draft = pendingDraft else { return }
        pendingDraft = nil
        vm.inputText = ComposerTextMerge.appendingPrompt(draft, to: vm.inputText)
    }

    private func finishClose() {
        leftovers.clear()
        subscriptions.removeAll()
        borrower?.returnBrowserPool(pool)
        borrower = nil
        host?.release()
        host = nil
        session = nil
        pendingDraft = nil
        isOpen = false
        isMinimized = false
        isWorking = false
    }
}

/// An open panel's session, borrow and host, for `BrowserAskModel`'s deinit: `finish()` undoes them like a close.
@MainActor
private final class Leftovers {
    private var session: EditorChatSession?
    private var host: BrowserEditorHost?
    private var pool: BrowserTabPool?
    var borrower: AIChatViewModel?
    /// The chat whose cards open pages here.
    private(set) weak var cards: AIChatViewModel?

    func takeCards(of vm: AIChatViewModel, open: @escaping (URL) -> Bool) {
        cards = vm
        RichBlockActionRouter.register(vm, browserOnly: true)
        vm.richBlockOpenInAsk = open
        vm.richBlockOpenInAskOwner = ObjectIdentifier(self)
    }

    private func dropCards() {
        guard let vm = cards else { return }
        cards = nil
        RichBlockActionRouter.unregister(vm, browserOnly: true)
        // Another window's newer panel keeps its own.
        guard vm.richBlockOpenInAskOwner == ObjectIdentifier(self) else { return }
        vm.richBlockOpenInAsk = nil
        vm.richBlockOpenInAskOwner = nil
    }

    func hold(session: EditorChatSession, host: BrowserEditorHost, pool: BrowserTabPool) {
        self.session = session
        self.host = host
        self.pool = pool
    }

    func clear() {
        dropCards()
        session = nil
        host = nil
        pool = nil
        borrower = nil
    }

    func finish() {
        session?.close()
        if let pool { borrower?.returnBrowserPool(pool) }
        host?.release()
        clear()
    }
}

/// What the browser sheet does for Ask Senko's host (ruling R1): find, zoom and the page selection, on the pool's front
/// tab.
@MainActor
final class BrowserSheetHostUI: BrowserHostUI {
    private weak var pool: BrowserTabPool?

    init(pool: BrowserTabPool) { self.pool = pool }

    private var webView: WKWebView? { pool?.activeManager?.webView }

    func showFind(_ text: String) {
        guard let webView else { return }
        webView.isFindInteractionEnabled = true
        webView.findInteraction?.searchText = text
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func setZoom(_ percent: Int) {
        let value = CGFloat(percent) / 100
        webView?.pageZoom = value
    }

    var pageSelection: String? {
        get async {
            guard let webView else { return nil }
            return try? await webView.evaluateJavaScript("String(window.getSelection ? window.getSelection() : '')") as? String
        }
    }
}
