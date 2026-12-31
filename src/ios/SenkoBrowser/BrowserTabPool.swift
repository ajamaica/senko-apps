import Combine
import UIKit
import WebKit

/// Up to three browser tabs for one chat session (or the home screen's manual
/// browser): routes actions to tabs, serialises work per tab, bounds every
/// action, evicts idle tabs and remembers tab URLs per session
/// (browser-automation spec §5).
@MainActor
final class BrowserTabPool: ObservableObject {

    // MARK: Limits

    static let maxTabs = 3
    /// A tab not in use for this long is evicted (seconds).
    static let idleTimeout: TimeInterval = 900
    /// How often idle tabs are looked for (seconds).
    static let idleCheckInterval: TimeInterval = 60
    /// A tab stays "in use" this long after an action (seconds).
    static let postActionGraceSeconds: TimeInterval = 15
    /// Longest wait for the actions ahead on one tab (seconds).
    static let serialWaitSeconds: TimeInterval = 60
    /// An action running longer than this is declared dead (seconds).
    static let actionDeadTimeout: TimeInterval = 300
    /// Debug override for the dead ceiling.
    static var actionDeadTimeoutOverride: TimeInterval?

    /// The most recently created pool (debug JSON-RPC only).
    static weak var debugInstance: BrowserTabPool?

    // MARK: Tabs

    struct Tab: Identifiable {
        let id: Int
        let manager: BrowserUseManager
        var inUse: Bool
        var graceTask: Task<Void, Never>?
        var lastActivity: Date

        /// The latest of the tab's own activity and the person's taps on its page.
        @MainActor var lastUsed: Date { max(lastActivity, manager.taps.lastTap ?? lastActivity) }
    }

    @Published var tabs: [Tab] = []
    @Published var selectedTabId: Int = 0 {
        didSet { if selectedTabId != oldValue { bindSelectedLoading() } }
    }
    /// The selected tab's loading flag.
    @Published private(set) var isBrowserLoading: Bool = false
    /// Set while a visible browser lends this pool to Ask Senko: a `navigate`
    /// with no `tab_id` drives the front tab (like the shell's `singleTab`)
    /// instead of picking or opening an agent tab.
    var followsVisibleTab = false
    /// Asks the user before an action that submits, pays, signs in, runs a script or writes over the network
    /// (`BrowserActionGuard`). Every caller of `execute` goes through it; tests inject a fake.
    var confirmer: BrowserActionConfirmer = OffloadBrowserActionConfirmer.shared
    /// Whether a script may run in a chat outside the Browser's own, for the chat session given: the "Website scripts"
    /// permission row (`BrowserActionGuard.scriptPermission`). Tests stub it.
    var scriptPermission: @MainActor (String?) async -> PermissionResult = {
        await OffloadPermissionManager.shared.checkPermission(for: BrowserActionGuard.scriptPermission, sessionId: $0)
    }
    /// Reads whether a click or Enter would submit (the page's submit-intent script); tests stub it.
    var submitIntentReader: @MainActor (BrowserUseManager, BrowserActionInput) async -> BrowserSubmitIntent? = {
        await $0.submitIntent(for: $1)
    }

    /// The chat session whose tab URLs are saved; setting a new value loads
    /// that session's saved state.
    var sessionId: String? {
        didSet { if sessionId != oldValue { loadPersistedState() } }
    }

    // MARK: Identity and viewport settings

    @Published private(set) var userAgentProfile: UserAgentProfile
    @Published var customUserAgentString: String
    @Published private(set) var customViewportWidth: Int
    @Published private(set) var customViewportHeight: Int
    /// `set_viewport` override for this session (both > 0 when set).
    private(set) var sessionViewportWidth: Int?
    private(set) var sessionViewportHeight: Int?

    static let profileKey = "BrowserUserAgentProfile"
    static let customUserAgentKey = "BrowserCustomUserAgentString"
    static let viewportWidthKey = "BrowserCustomViewportWidth"
    static let viewportHeightKey = "BrowserCustomViewportHeight"

    // MARK: Internal state

    /// URLs of tabs that are not live (evicted, preempted or loaded from
    /// disk), restored when a tab with that id is created.
    var savedURLs: [Int: String] = [:]
    /// Tabs taken away while in use; the next action naming one gets a
    /// one-shot "reclaimed" error.
    var preemptedTabIds: Set<Int> = []
    let serialGate = BrowserSerialGate()
    /// How often the person took the browser over; an action that began before the latest one no longer starts.
    private(set) var takeovers = 0
    /// The action running on each tab now (its grace period not included).
    var runningActions: [Int: BrowserAction] = [:]
    /// From a "Pay in browser" tap until the person's next message goes out in a chat using these tabs: no agent uses or
    /// sees them (`CheckoutHold`). Here and not on the chat, as the Home browser's pages outlive the chat that opened one.
    /// Set by `noteCheckoutTap`, ended only by `endCheckoutHold`.
    private(set) var checkoutHold = false
    /// The latest "Pay in browser" tap on these tabs, 0 before the first. No two pools share a tap's number, so a message
    /// that answers one pool's checkout never matches another's.
    @Published private(set) var checkoutTap = 0
    private static var lastCheckoutTap = 0
    private var idleTimer: Timer?
    private var loadingSubscription: AnyCancellable?

    init() {
        let defaults = UserDefaults.standard
        userAgentProfile = defaults.string(forKey: Self.profileKey).flatMap(UserAgentProfile.init(rawValue:)) ?? .mobileSafari
        customUserAgentString = defaults.string(forKey: Self.customUserAgentKey) ?? ""
        customViewportWidth = max(defaults.integer(forKey: Self.viewportWidthKey), 0)
        customViewportHeight = max(defaults.integer(forKey: Self.viewportHeightKey), 0)
        let timer = Timer(timeInterval: Self.idleCheckInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evictIdleTabs() }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
        BrowserTabPoolRegistry.shared.register(self)
        #if DEBUG
        Self.debugInstance = self
        #endif
    }

    deinit {
        idleTimer?.invalidate()
    }

    func noteCheckoutTap() {
        Self.lastCheckoutTap += 1
        checkoutHold = true
        checkoutTap = Self.lastCheckoutTap
    }

    /// The person's message went out. `tap` is the latest one when they wrote it, nil when it is not theirs: a message
    /// from before the tap says nothing about that payment.
    func endCheckoutHold(answering tap: Int?) {
        if tap == checkoutTap { checkoutHold = false }
    }

    // MARK: - Derived state

    var activeManager: BrowserUseManager? { tab(selectedTabId)?.manager }
    var isAgentBrowsing: Bool { tabs.contains(where: \.inUse) }
    var hasLoadingTab: Bool { tabs.contains { $0.manager.isLoading } }

    func tab(_ id: Int) -> Tab? { tabs.first { $0.id == id } }
    func index(of id: Int) -> Int? { tabs.firstIndex { $0.id == id } }

    private func bindSelectedLoading() {
        guard let manager = activeManager else {
            loadingSubscription = nil
            isBrowserLoading = false
            return
        }
        loadingSubscription = manager.$isLoading.sink { [weak self] loading in
            MainActor.assumeIsolated {
                if self?.isBrowserLoading != loading { self?.isBrowserLoading = loading }
            }
        }
    }

    /// Marks an action of Senko's on the front tab, and at its end on the tab it brought to the front, if any: showing
    /// or hiding a page sends it events too.
    func beginFrontAgentAction() -> () -> Void {
        let front = activeManager
        let end = front?.beginAgentAction()
        return { [weak self] in
            end?()
            if let now = self?.activeManager, now !== front { now.beginAgentAction()() }
        }
    }

    // MARK: - Resolved settings (§3.1, §3.2, §5.7)

    /// The custom string for `custom` (nil when empty); otherwise the
    /// profile's string.
    func resolvedUserAgentString() -> String? {
        if userAgentProfile == .custom { return customUserAgentString.isEmpty ? nil : customUserAgentString }
        return userAgentProfile.userAgentString
    }

    /// Session override, else the global custom viewport, else the profile
    /// default (each only when both sides are positive).
    func resolvedViewportSize() -> CGSize {
        if let w = sessionViewportWidth, let h = sessionViewportHeight, w > 0, h > 0 {
            return CGSize(width: w, height: h)
        }
        if customViewportWidth > 0, customViewportHeight > 0 {
            return CGSize(width: customViewportWidth, height: customViewportHeight)
        }
        return BrowserUseManager.defaultViewport(userAgentProfile)
    }

    /// The custom UA a manager should get: only for the custom profile (a
    /// non-empty custom string would otherwise override the profile).
    private var managerCustomUA: String? {
        userAgentProfile == .custom && !customUserAgentString.isEmpty ? customUserAgentString : nil
    }

    func setUserAgentProfile(_ profile: UserAgentProfile, persist: Bool = true) {
        userAgentProfile = profile
        if persist {
            UserDefaults.standard.set(profile.rawValue, forKey: Self.profileKey)
            UserDefaults.standard.set(customUserAgentString, forKey: Self.customUserAgentKey)
        }
        rebuildAllTabs()
    }

    func setGlobalViewport(width: Int, height: Int) {
        customViewportWidth = max(width, 0)
        customViewportHeight = max(height, 0)
        UserDefaults.standard.set(customViewportWidth, forKey: Self.viewportWidthKey)
        UserDefaults.standard.set(customViewportHeight, forKey: Self.viewportHeightKey)
        rebuildAllTabs()
    }

    /// One rebuild per tab with the current identity and viewport (R7: a UA
    /// switch used to rebuild, and reload, every tab twice).
    func rebuildAllTabs() {
        let size = resolvedViewportSize()
        for t in tabs {
            t.manager.setViewport(width: Int(size.width), height: Int(size.height), profile: userAgentProfile,
                                  customUA: managerCustomUA)
        }
    }

    // MARK: - Creating tabs (§5.3)

    /// A new manager for tab `id`, wired and appended; the saved URL for that
    /// id is loaded when `restore` is set.
    @discardableResult
    func createTab(id: Int? = nil, inUse: Bool, restore: Bool, configuration: WKWebViewConfiguration? = nil) -> Tab {
        let newId = id ?? ((tabs.map(\.id).max() ?? -1) + 1)
        let size = resolvedViewportSize()
        let manager = BrowserUseManager(profile: userAgentProfile, customString: managerCustomUA,
                                        configuration: configuration, viewportWidth: Int(size.width),
                                        viewportHeight: Int(size.height))
        wire(manager)
        // A tab the tool opens starts out as its work.
        if inUse { manager.beginAgentAction()() }
        let tab = Tab(id: newId, manager: manager, inUse: inUse, graceTask: nil, lastActivity: Date())
        tabs.append(tab)
        if restore { restoreSavedURL(for: newId, into: manager) }
        if newId == selectedTabId { bindSelectedLoading() }
        return tab
    }

    private func wire(_ manager: BrowserUseManager) {
        manager.newWindowHandler = { [weak self] configuration, url in
            self?.openWithConfiguration(configuration, url: url)
        }
        manager.closeHandler = { [weak self] webView in
            _ = self?.closeWebView(webView)
        }
        manager.sessionIdProvider = { [weak self] in self?.sessionId }
        manager.tabIdProvider = { [weak self, weak manager] in
            guard let self, let manager else { return nil }
            return self.tabs.first { $0.manager === manager }?.id
        }
        manager.isAgentDriving = { [weak self, weak manager] in
            guard let self, let manager, self.tabs.contains(where: { $0.manager === manager }) else { return true }
            return BrowserOutsideLinkPolicy.agentDriving(
                running: manager.agentWork.running > 0, lastEnded: manager.agentWork.lastEnded,
                lastTouch: manager.taps.lastTap, grace: Self.postActionGraceSeconds, now: Date())
        }
    }

    /// The saved entry stays until the tab is closed or evicted again, so a
    /// persist while the restore is still loading does not drop the URL.
    private func restoreSavedURL(for id: Int, into manager: BrowserUseManager) {
        guard let saved = savedURLs[id], let url = URL(string: saved) else { return }
        manager.load(url, in: manager.webView)
    }

    /// The default tab (0) for the agent: marked in use; created (even when
    /// the registry denies a slot), selected and restored if missing.
    @discardableResult
    func acquireTab() -> BrowserUseManager {
        if let i = index(of: 0) {
            tabs[i].inUse = true
            tabs[i].lastActivity = Date()
            return tabs[i].manager
        }
        _ = BrowserTabPoolRegistry.shared.requestSlot(for: self)
        let tab = createTab(id: 0, inUse: true, restore: true)
        selectedTabId = 0
        return tab.manager
    }

    /// A tab for the browser UI (not in use) when there is none, even when the registry denies a slot: without one the
    /// person would see a spinner that never ends.
    func ensureTabForUI() {
        guard tabs.isEmpty else { return }
        _ = BrowserTabPoolRegistry.shared.requestSlot(for: self)
        createTab(id: 0, inUse: false, restore: true)
        selectedTabId = 0
        persist()
    }

    /// The default tab, created when missing (routing fallback).
    func ensureDefaultTab() -> Int {
        if tab(0) != nil { return 0 }
        _ = BrowserTabPoolRegistry.shared.requestSlot(for: self)
        createTab(id: 0, inUse: false, restore: true)
        return 0
    }

    func newTab(url: String? = nil, forAgent: Bool = true) -> BrowserActionResult {
        newTab(url: url, forAgent: forAgent, restoreSaved: true)
    }

    /// `restoreSaved` false opens a blank tab even when its id has a saved URL
    /// (the replacement for a hung tab must not reload the hung page).
    func newTab(url: String?, forAgent: Bool, restoreSaved: Bool) -> BrowserActionResult {
        guard tabs.count < Self.maxTabs else {
            return .error("Maximum of \(Self.maxTabs) tabs reached. Close a tab first with close_tab.")
        }
        // The person's first tab opens anyway (`ensureTabForUI`).
        guard BrowserTabPoolRegistry.shared.requestSlot(for: self) || (tabs.isEmpty && !forAgent) else {
            return .error("Cannot open a new tab: all \(BrowserTabPoolRegistry.globalTabCap) browser tabs allowed "
                          + "across all sessions are busy. Close a tab first with close_tab, or retry later.")
        }
        let target = url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tab = createTab(inUse: forAgent, restore: target.isEmpty && restoreSaved)
        selectedTabId = tab.id
        if !target.isEmpty { tab.manager.loadURL(target) }
        persist()
        let at = target.isEmpty ? "" : " at \(target)"
        var result = BrowserActionResult(
            text: "Opened new tab \(tab.id)\(at). You now have \(tabs.count) tab(s). Use tab_id: \(tab.id) to target this tab.")
        result.tabId = tab.id
        return result
    }

    /// `window.open` / `target=_blank` (§3.4): a tab on WebKit's
    /// configuration, or nil (the popup loads in the active tab instead) at
    /// the tab cap or when no slot is free.
    func openWithConfiguration(_ configuration: WKWebViewConfiguration, url: URL?) -> WKWebView? {
        guard tabs.count < Self.maxTabs, BrowserTabPoolRegistry.shared.requestSlot(for: self) else {
            if let url, let manager = activeManager { manager.load(url, in: manager.webView) }
            return nil
        }
        let tab = createTab(inUse: false, restore: false, configuration: configuration)
        selectedTabId = tab.id
        return tab.manager.webView
    }

    // MARK: - Close, release, eviction (§5.5, §5.6)

    func closeTab(id: Int) -> BrowserActionResult {
        guard tab(id) != nil else { return .error("No tab with id \(id)") }
        savedURLs[id] = nil
        removeTab(id)
        persist()
        return BrowserActionResult(text: "Closed tab \(id). \(tabs.count) tab(s) remaining.")
    }

    /// Closes the tab showing `webView` (`window.close()`).
    @discardableResult
    func closeWebView(_ webView: WKWebView) -> BrowserActionResult? {
        guard let t = tabs.first(where: { $0.manager.webView === webView }) else { return nil }
        return closeTab(id: t.id)
    }

    /// Drops a tab and moves the selection to the first remaining tab (or 0).
    func removeTab(_ id: Int) {
        guard let i = index(of: id) else { return }
        let removed = tabs.remove(at: i)
        removed.graceTask?.cancel()
        removed.manager.stopLoading()
        removed.manager.webView.removeFromSuperview()
        if tab(selectedTabId) == nil { selectedTabId = tabs.first?.id ?? 0 }
        bindSelectedLoading()
    }

    /// Remembers a live tab's URL so a later tab with its id can restore it.
    private func saveURL(of id: Int) {
        guard let t = tab(id) else { return }
        let url = t.manager.currentURL
        if !url.isEmpty, url != "about:blank" { savedURLs[id] = url }
    }

    /// Chat lifecycle: the agent is done with every tab.
    func releaseAllTabs() {
        for i in tabs.indices {
            tabs[i].graceTask?.cancel()
            tabs[i].graceTask = nil
            tabs[i].inUse = false
            tabs[i].lastActivity = Date()
        }
        persist()
    }

    /// The person takes the browser from the agent: no tab is in use, and actions still waiting on one are refused. An
    /// action already running on its page ends there.
    func takeOver() {
        takeovers += 1
        // An action really running on a page still drives it until it ends.
        for tab in tabs where runningActions[tab.id] == nil { tab.manager.handOverFromAgent() }
        releaseAllTabs()
    }

    /// A borrower is done with `ids` (C2): they stop being in use now, without waiting out the grace period.
    func releaseTabs(ids: Set<Int>) {
        for i in tabs.indices where ids.contains(tabs[i].id) {
            tabs[i].graceTask?.cancel()
            tabs[i].graceTask = nil
            tabs[i].inUse = false
            tabs[i].lastActivity = Date()
        }
        persist()
    }

    /// A UI interaction on the selected tab.
    func touchActivity() {
        touch(selectedTabId)
    }

    func touch(_ id: Int) {
        guard let i = index(of: id) else { return }
        tabs[i].lastActivity = Date()
    }

    /// Stops every loading tab; a hung `navigate` fails at once. Returns how
    /// many were loading.
    /// `inUseOnly`: only the tabs the agent holds (a borrowed pool, whose other tabs are the user's).
    @discardableResult
    func stopAllLoading(inUseOnly: Bool = false) -> Int {
        let loading = tabs.filter { $0.manager.isLoading && (!inUseOnly || $0.inUse) }
        loading.forEach { $0.manager.stopLoading() }
        return loading.count
    }

    /// The person needs this tab: its page is on screen, or they are paying in this pool (`checkoutHold`), perhaps from
    /// their bank's app. Then every tab counts, as the shop's page may wait behind the bank's popup. Such a tab is never
    /// closed to free memory or a slot.
    func isPersonOn(_ tab: Tab) -> Bool {
        checkoutHold || tab.manager.webView.window != nil
    }

    /// Timer: removes tabs not in use and idle for `idleTimeout`.
    func evictIdleTabs(now: Date = Date()) {
        let stale = tabs.filter {
            !$0.inUse && !isPersonOn($0) && now.timeIntervalSince($0.lastUsed) >= Self.idleTimeout
        }.map(\.id)
        guard !stale.isEmpty else { return }
        for id in stale { saveURL(of: id); removeTab(id) }
        persist()
    }

    /// Registry: frees a slot by closing an idle tab (its URL is kept).
    func evictIdleTab(id: Int) {
        saveURL(of: id)
        removeTab(id)
        persist()
    }

    /// Registry: takes a tab in use. Its URL is kept, and the next action on
    /// its id gets a one-shot "reclaimed" error.
    func preemptTab(id: Int) {
        guard tab(id) != nil else { return }
        saveURL(of: id)
        preemptedTabIds.insert(id)
        removeTab(id)
        persist()
    }

    /// Memory warning: removes every tab not in use that the person is not on, keeping URLs.
    @discardableResult
    func evictAllIdleForMemoryWarning() -> Int {
        let idle = tabs.filter { !$0.inUse && !isPersonOn($0) }.map(\.id)
        for id in idle { saveURL(of: id); removeTab(id) }
        if !idle.isEmpty { persist() }
        return idle.count
    }

    // MARK: - Persistence (§5.8)

    static func deletePersistedData(for sessionId: String) {
        BrowserTabStore.delete(sessionId)
    }

    /// Saved URLs overwritten by every live tab's URL; deletes the file when
    /// there is nothing to keep.
    func persist() {
        guard let sessionId else { return }
        var urls: [String: String] = [:]
        for (id, url) in savedURLs { urls[String(id)] = url }
        for t in tabs {
            let url = t.manager.currentURL
            if !url.isEmpty, url != "about:blank" { urls[String(t.id)] = url }
        }
        let state = BrowserTabState(tabURLs: urls, selectedTabId: selectedTabId,
                                    sessionViewportWidth: sessionViewportWidth, sessionViewportHeight: sessionViewportHeight)
        BrowserTabStore.save(state, for: sessionId)
    }

    /// Adopts the new session's saved state. What the previous session left
    /// (saved URLs, reuse notes, its viewport override) is dropped first, so
    /// it can never be written into the new session's file.
    private func loadPersistedState() {
        savedURLs = [:]
        let hadOverride = sessionViewportWidth != nil || sessionViewportHeight != nil
        sessionViewportWidth = nil
        sessionViewportHeight = nil
        defer { if hadOverride, sessionViewportWidth == nil, !tabs.isEmpty { rebuildAllTabs() } }
        guard let sessionId, let state = BrowserTabStore.load(sessionId) else { return }
        for (key, url) in state.tabURLs {
            guard let id = Int(key), id >= 0, tab(id) == nil, !url.isEmpty else { continue }
            savedURLs[id] = url
        }
        if tab(state.selectedTabId) == nil, state.selectedTabId >= 0 { selectedTabId = state.selectedTabId }
        if let w = state.sessionViewportWidth, let h = state.sessionViewportHeight, w > 0, h > 0 {
            let cap = BrowserInputField.maxViewportSide
            sessionViewportWidth = min(w, cap)
            sessionViewportHeight = min(h, cap)
            if !tabs.isEmpty { rebuildAllTabs() }
        }
    }

    /// Sets or clears the session viewport override, rebuilds and persists.
    func setSessionViewport(width: Int?, height: Int?) {
        sessionViewportWidth = width
        sessionViewportHeight = height
        rebuildAllTabs()
        persist()
    }
}
