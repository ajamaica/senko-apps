import Combine
import SwiftUI
import UIKit
import WebKit

/// One browser tab: owns one `WKWebView`, runs `browser_use` actions on it,
/// publishes page state for the UI and handles navigation policy, popups,
/// print, downloads and WebContent process death (browser-automation spec
/// §1, §3, §4, §6, §10).
///
/// The `webView` property changes identity when the user agent or viewport is
/// rebuilt; observers must not cache it.
@MainActor
final class BrowserUseManager: NSObject, ObservableObject {

    // MARK: Shared WebKit objects

    /// Every tab (and the chat web preview) shares one process pool, so they
    /// share session state.
    nonisolated static let sharedProcessPool = WKProcessPool()
    /// The chat a tab's `senko://` handler reads for: the owning chat, read on each request.
    final class SchemeOwner: @unchecked Sendable {
        var session: () -> String? = { nil }
    }
    let schemeOwner: SchemeOwner

    // MARK: Limits (seconds)

    /// Read actions (§4 "read-bounded").
    static var readDeadline: TimeInterval = 10
    /// `navigate` wait; the timer does not fail the action.
    static var navigationTimeout: TimeInterval = 30
    /// How long `navigate` waits for a site's first response. A site that
    /// sends nothing by then was not reached, and `navigate` fails.
    static var responseTimeout: TimeInterval = 15
    /// Where a search goes when its engine cannot be reached; nil for any other address.
    static var searchFallback: (URL) -> URL? = BrowserSearchFallback.alternative(for:)
    /// `execute_js`, and the heavier page reads and `scroll`.
    static var executeJSDeadline: TimeInterval = 45
    /// In-page `fetch`.
    static var fetchDeadline: TimeInterval = 120
    /// `scroll_and_collect` and `wait_for_dom_stable` (both stay under the
    /// pool's 300 s dead ceiling).
    static var longActionDeadline: TimeInterval = 240
    /// Pause between the post-action settle's DOM polls, in milliseconds.
    static var settlePollMilliseconds = 500
    /// Tallest full-page screenshot, in CSS px.
    static let fullPageHeightCap = 32_768
    /// Schemes a web view may navigate to; anything else is cancelled (§3.7).
    /// `senko` is not among them: see `allowsSenkoNavigation`.
    nonisolated static let allowedSchemes: Set<String> = ["http", "https", "about", "blob"]
    /// Opens another app's link (tests record).
    static var systemOpen: (URL, @escaping @MainActor @Sendable (Bool) -> Void) -> Void = {
        UIApplication.shared.open($0, options: [:], completionHandler: $1)
    }

    /// A `senko://` navigation is allowed only when the app starts it (the
    /// navigate tool, a reload: the URL `load` was just given, in the main
    /// frame), or when the page that starts it is itself a `senko://` page of
    /// the same chat (an agent-built app's own links). A web page, a redirect
    /// from one, an iframe or `window.open` from one never reaches the scheme.
    static func allowsSenkoNavigation(to url: URL, appTarget: URL?, isMainFrame: Bool, sourceProtocol: String?) -> Bool {
        if isMainFrame, let appTarget, appTarget == url { return true }
        return sourceProtocol?.lowercased() == "senko"
    }

    // MARK: Published page state

    @Published private(set) var webView: WKWebView
    @Published var currentURL: String = ""
    @Published var pageTitle: String = ""
    @Published var isLoading: Bool = false
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var loadError: WebLoadError?
    /// The last screenshot or post-action snapshot (UI only).
    @Published var lastScreenshot: UIImage?

    // MARK: Configuration

    private(set) var profile: UserAgentProfile
    private(set) var customUserAgent: String?
    /// The effective viewport in CSS px.
    private(set) var viewportSize: CGSize

    /// The owning chat session (downloads, cookie env files).
    var sessionIdProvider: (() -> String?)?
    /// The URL the app itself last asked this tab to load (`allowsSenkoNavigation`).
    private var appNavigationTarget: URL?
    /// This tab's id in its pool (diagnostics).
    var tabIdProvider: (() -> Int?)?
    /// Builds a tab for `window.open` / `target=_blank` around WebKit's
    /// configuration and returns its web view (§3.4).
    var newWindowHandler: ((WKWebViewConfiguration, URL?) -> WKWebView?)?
    /// Called when the page runs `window.close()`.
    var closeHandler: ((WKWebView) -> Void)?
    /// Whether the browser tool is driving this tab; links then never open another app
    /// (`BrowserOutsideLinkPolicy`). True until a pool says otherwise.
    var isAgentDriving: () -> Bool = { true }

    // MARK: Internal state

    /// The last URL the user or agent asked to load (retry, error overlay).
    private(set) var lastRequestedURL: URL?
    /// The address of the page this tab shows, from when WebKit commits it; nil before the first one. A load that is
    /// only on its way, or failed, is not here.
    var committedURL: URL?
    /// A script the agent wrote ran in the page this tab shows: what it left there (a timer, a listener) still runs.
    private(set) var agentScriptRan = false
    /// The same for any page of this web view so far.
    private var agentScriptEverRan = false
    /// The latest main-frame navigation goes back or forward: WebKit may show that page as it was left, not load it.
    private var isGoingThroughHistory = false
    /// Waiter for the current `navigate`.
    var pendingNavigation: BrowserOnce<NavigationOutcome>?
    /// Navigations that started after the current `navigate` began; only
    /// these may resolve it.
    var pendingNavigationFamily: Set<ObjectIdentifier> = []
    /// Whether the site answered the current `navigate` (WebKit committed a page).
    var pendingNavigationAnswered = false
    /// Counts loads, so a watch started for one load cannot act on a later one.
    private var loadSerial = 0
    /// The search load, started outside `navigate`, that has had no answer yet.
    private var searchAwaitingAnswer: Int?
    /// The engine a search was just moved away from, until its replacement answers.
    private var searchMovedFrom: String?
    /// Downloads WebKit handed to this tab, until they finish or fail.
    var downloads: [ObjectIdentifier: TrackedDownload] = [:]
    private var observations: [NSKeyValueObservation] = []
    /// The person's last touch on the current web view; a rebuilt one starts without any.
    private(set) var taps = UserTapTracker()
    /// What Senko's tools do on this tab (`beginAgentAction`).
    private(set) var agentWork = BrowserAgentWork()
    /// The link behind the error shown when no app opened it.
    private var unopenedLink: URL?
    /// False for popups built on WebKit's configuration (shared with the opener).
    private var ownsConfiguration: Bool

    enum NavigationOutcome: Equatable {
        case finished
        case download
        case timedOut
        /// The site sent nothing within `responseTimeout`.
        case noResponse
    }

    struct TrackedDownload {
        let download: WKDownload
        var destination: URL?
        /// Where WebKit writes until the download finishes, outside the folders pages read.
        var partial: URL?
        var centerId: UUID?
        var sessionId: String?
        var filename: String?
    }

    /// True while a download this tab adopted has not finished, including the
    /// moment before its file name is known.
    var hasInflightDownloads: Bool { !downloads.isEmpty }

    // MARK: - Init

    /// A tab web view for `profile`. Non-positive viewport sides = the
    /// profile's default. `configuration` is WebKit's configuration for a
    /// popup; it is used as is so the child shares the opener's session.
    init(profile: UserAgentProfile = .mobileSafari, customString: String? = nil,
         configuration: WKWebViewConfiguration? = nil, viewportWidth: Int = 0, viewportHeight: Int = 0) {
        let size = Self.viewport(width: viewportWidth, height: viewportHeight, profile: profile)
        self.profile = profile
        self.customUserAgent = customString
        self.viewportSize = size
        self.ownsConfiguration = configuration == nil
        let owner = SchemeOwner()
        self.schemeOwner = owner
        self.webView = Self.makeWebView(profile: profile, customUserAgent: customString, viewport: size,
                                        configuration: configuration, schemeOwner: owner)
        super.init()
        owner.session = { [weak self] in MainActor.assumeIsolated { self?.sessionIdProvider?() } }
        wire(webView)
    }

    // MARK: - Web view factory (§3.3)

    /// `width`×`height` when both are positive (clamped to the input
    /// parser's limit), else the profile's default.
    static func viewport(width: Int, height: Int, profile: UserAgentProfile) -> CGSize {
        guard width > 0, height > 0 else { return defaultViewport(profile) }
        let cap = BrowserInputField.maxViewportSide
        return CGSize(width: min(width, cap), height: min(height, cap))
    }

    static func defaultViewport(_ profile: UserAgentProfile) -> CGSize {
        CGSize(width: profile.viewportSize.width, height: profile.viewportSize.height)
    }

    /// Desktop content mode: the desktop profile, or a custom viewport at
    /// least 1024 wide.
    static func prefersDesktop(profile: UserAgentProfile, viewport: CGSize) -> Bool {
        if profile.isDesktop { return true }
        return viewport != defaultViewport(profile) && viewport.width >= 1024
    }

    static func makeWebView(profile: UserAgentProfile, customUserAgent: String?, viewport: CGSize,
                            configuration: WKWebViewConfiguration?, schemeOwner: SchemeOwner) -> WKWebView {
        let config: WKWebViewConfiguration
        if let configuration {
            config = configuration
        } else {
            config = WKWebViewConfiguration()
            config.processPool = sharedProcessPool
            config.websiteDataStore = .default()
            config.defaultWebpagePreferences.allowsContentJavaScript = true
            // A popup's configuration comes from its opener, with the opener's handler.
            config.setURLSchemeHandler(SenkoURLSchemeHandler(session: { schemeOwner.session() }), forURLScheme: "senko")
            config.userContentController.addUserScript(printBridgeScript())
            let customViewport = viewport != defaultViewport(profile)
            if profile.isDesktop || customViewport {
                config.userContentController.addUserScript(WKUserScript(
                    source: BrowserUseJS.viewportMetaUserScript(width: Int(viewport.width)),
                    injectionTime: .atDocumentStart, forMainFrameOnly: false))
            }
            config.defaultWebpagePreferences.preferredContentMode =
                prefersDesktop(profile: profile, viewport: viewport) ? .desktop : .mobile
        }
        let webView = WKWebView(frame: CGRect(origin: .zero, size: viewport), configuration: config)
        webView.customUserAgent = profile.effectiveUserAgent(custom: customUserAgent)
        webView.allowsBackForwardNavigationGestures = true
        return webView
    }

    /// Delegates, the print handler (own configurations only) and state
    /// observation.
    private func wire(_ webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        taps = UserTapTracker()
        taps.attach(to: webView)
        if ownsConfiguration {
            let controller = webView.configuration.userContentController
            controller.removeScriptMessageHandler(forName: Self.printMessageHandlerName)
            controller.add(BrowserPrintMessageHandler.shared, name: Self.printMessageHandlerName)
        }
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.titleChanged(in: view) }
            },
        ]
    }

    private func unwire(_ webView: WKWebView) {
        observations.forEach { $0.invalidate() }
        observations = []
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        // The print handler stays: popups opened from this web view share its
        // content controller and must still be able to print after a rebuild.
    }

    private func titleChanged(in view: WKWebView) {
        guard view === webView, let title = view.title else { return }
        if title != pageTitle { pageTitle = title }
    }

    // MARK: - Rebuild (§3.11)

    /// Switches the user agent; the viewport stays.
    func setUserAgent(profile: UserAgentProfile, customString: String? = nil) {
        rebuild(profile: profile, customUserAgent: customString, viewport: viewportSize)
    }

    /// Switches identity and viewport together (non-positive sides = the
    /// profile's default).
    func setViewport(width: Int, height: Int, profile: UserAgentProfile, customUA: String?) {
        rebuild(profile: profile, customUserAgent: customUA,
                viewport: Self.viewport(width: width, height: height, profile: profile))
    }

    /// Replaces the web view with a new one for the given identity and
    /// viewport, and loads `url`, or the old URL again if there was one.
    func rebuild(profile: UserAgentProfile, customUserAgent: String?, viewport: CGSize, loading url: URL? = nil) {
        let old = webView
        let nextURL = url ?? old.url.flatMap { $0.absoluteString == "about:blank" ? nil : $0 }
        failPendingNavigation(Self.navigationError(
            -3003, "The tab was reconfigured (user agent or viewport change) while navigating. Retry the navigation."))
        old.stopLoading()
        unwire(old)
        old.removeFromSuperview()
        self.profile = profile
        self.customUserAgent = customUserAgent
        self.viewportSize = viewport
        // A rebuilt web view always gets a configuration of its own.
        ownsConfiguration = true
        let fresh = Self.makeWebView(profile: profile, customUserAgent: customUserAgent, viewport: viewport,
                                     configuration: nil, schemeOwner: schemeOwner)
        webView = fresh
        committedURL = nil
        agentScriptRan = false
        agentScriptEverRan = false
        wire(fresh)
        isLoading = false
        canGoBack = false
        canGoForward = false
        if let nextURL { load(nextURL, in: fresh) }
    }

    /// Opens `url` in a new web view of the same kind. Nothing of the old page lives on, as it would after a plain load
    /// that fails or only changes the fragment.
    func startOver(at url: URL) {
        let old = webView
        rebuild(profile: profile, customUserAgent: customUserAgent, viewport: viewportSize, loading: url)
        // An action still waiting on the old page would keep it, and its scripts, alive.
        old.loadHTMLString("", baseURL: nil)
    }

    /// The agent's own script is about to run in `view`.
    func noteAgentScript(in view: WKWebView) {
        guard view === webView else { return }
        agentScriptRan = true
        agentScriptEverRan = true
    }

    // MARK: - Agent actions

    /// Marks an action of Senko's (`browser_use` or `senko_browser`) on this tab until the returned closure runs. Every
    /// action that can load a page or send it events goes through here: `isAgentDriving` knows of no other.
    func beginAgentAction() -> () -> Void {
        agentWork.began()
        let handOvers = agentWork.handOvers
        return { if self.agentWork.handOvers == handOvers { self.agentWork.ended() } }
    }

    /// The person took this tab while Senko's actions only waited on it (`BrowserTabPool.takeOver`).
    func handOverFromAgent() { agentWork.handOver() }

    // MARK: - User navigation (§3.9)

    func goBack() {
        guard webView.canGoBack else { return }
        webView.goBack()
    }

    func goForward() {
        guard webView.canGoForward else { return }
        webView.goForward()
    }

    func reload() { webView.reload() }

    /// Stops the page; a `navigate` waiting on it fails at once.
    func stopLoading() {
        webView.stopLoading()
        isLoading = false
        failPendingNavigation(Self.navigationError(-3004, "Navigation was stopped before the page finished loading."))
    }

    /// Loads typed text (`https://` added when there is no scheme) without
    /// waiting.
    func loadURL(_ text: String) {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        if !address.contains("://") { address = "https://" + address }
        guard let url = URL(string: address) else { return }
        load(url, in: webView)
    }

    /// Reloads the last requested URL, or the page. After a link no app opened, only uncovers the page: it is
    /// still loaded, and reloading could lose a checkout.
    func retryFailedLoad() {
        if let link = unopenedLink, loadError?.failedURL == link {
            unopenedLink = nil
            loadError = nil
            return
        }
        if let url = lastRequestedURL { load(url, in: webView) } else { webView.reload() }
    }

    /// Starts a load: ignore the local cache, 30 s request timeout. Returns
    /// WebKit's navigation handle.
    @discardableResult
    func load(_ url: URL, in view: WKWebView, movesSearch: Bool = true) -> WKNavigation? {
        var url = url
        loadSerial += 1
        searchAwaitingAnswer = nil
        searchMovedFrom = nil
        if movesSearch, let other = Self.searchFallback(url) {
            if let host = url.host, BrowserSearchFallback.isKnownUnreachable(host) {
                // This network was just found not to carry the engine: go straight to the other one.
                url = other
            } else {
                let serial = loadSerial
                searchAwaitingAnswer = serial
                BrowserClock.after(Self.responseTimeout) { [weak self, weak view] in
                    guard let self, let view, self.searchAwaitingAnswer == serial, view === self.webView, view.isLoading else { return }
                    self.moveSearch(from: url, in: view)
                }
            }
        }
        lastRequestedURL = url
        appNavigationTarget = url
        loadError = nil
        isLoading = true
        let timeout = Self.navigationTimeout.isFinite ? max(Self.navigationTimeout, 1) : 30
        return view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout))
    }

    /// Runs a search the engine did not answer on the fallback engine. `navigate` does this itself and reports it;
    /// this is for every other load: the address bar, a new tab, Siri. False when `url` is not a search.
    @discardableResult
    private func moveSearch(from url: URL, in view: WKWebView) -> Bool {
        searchAwaitingAnswer = nil
        guard let other = Self.searchFallback(url) else { return false }
        load(other, in: view, movesSearch: false)
        searchMovedFrom = url.host
        return true
    }

    // MARK: - Viewport frame and keyboard (§3.10)

    /// Puts the web view back at the viewport size (the browser sheet
    /// stretches it) and releases the keyboard.
    func restoreViewportFrame() {
        releaseWebViewKeyboard()
        let frame = webView.frame
        if abs(frame.width - viewportSize.width) > 0.5 || abs(frame.height - viewportSize.height) > 0.5 {
            webView.frame = CGRect(origin: frame.origin, size: viewportSize)
            webView.layoutIfNeeded()
            webView.evaluateJavaScript(BrowserUseJS.dispatchResize(), completionHandler: nil)
        }
    }

    /// Blurs the focused element and ends editing, so an offscreen web view
    /// does not leave a phantom keyboard inset across the app.
    func releaseWebViewKeyboard() {
        webView.evaluateJavaScript(BrowserUseJS.releaseKeyboard(), completionHandler: nil)
        webView.endEditing(true)
    }

    // MARK: - execute_js helpers kept for tests (§4.11)

    static func wrapExecuteJSReturn(_ script: String) -> String { BrowserJSReturn.wrap(script) }
    static func stringifyJSReturn(_ value: Any?) -> String { BrowserJSReturn.stringify(value) }

    // MARK: - Pending navigation

    static func navigationError(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "BrowserUse", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    func resolvePendingNavigation(_ outcome: NavigationOutcome) {
        pendingNavigation?.finish(.success(outcome))
        pendingNavigation = nil
        pendingNavigationFamily = []
    }

    func failPendingNavigation(_ error: Error) {
        pendingNavigation?.finish(.failure(error))
        pendingNavigation = nil
        pendingNavigationFamily = []
    }

    /// Whether a delegate event for `navigation` may settle the waiting
    /// `navigate`: one that started after it (a nil handle is accepted).
    func belongsToPendingNavigation(_ navigation: WKNavigation?) -> Bool {
        guard pendingNavigation != nil else { return false }
        guard let navigation else { return true }
        return pendingNavigationFamily.contains(ObjectIdentifier(navigation))
    }

    func refreshPageState(from view: WKWebView) {
        currentURL = view.url?.absoluteString ?? currentURL
        pageTitle = view.title ?? pageTitle
        canGoBack = view.canGoBack
        canGoForward = view.canGoForward
    }
}

// MARK: - Navigation delegate (§3.7, §3.8)

extension BrowserUseManager: WKNavigationDelegate {

    /// "Allow without trying universal links": an undocumented policy value
    /// (WebKit's private `_WKNavigationActionPolicyAllowWithoutTryingAppLink`,
    /// allow + 2). Kept here only (R4); falls back to plain allow.
    static var allowWithoutAppLinks: WKNavigationActionPolicy {
        WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download, preferences)
            return
        }
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        let mainFrameTarget = navigationAction.targetFrame?.isMainFrame ?? true
        var allowed = Self.allowedSchemes.contains(scheme)
        if scheme == "senko", let url = navigationAction.request.url {
            // `sourceFrame` can be missing for the app's own loads; read it without trusting the annotation.
            let source = navigationAction.perform(#selector(getter: WKNavigationAction.sourceFrame))?.takeUnretainedValue() as? WKFrameInfo
            allowed = Self.allowsSenkoNavigation(to: url, appTarget: appNavigationTarget, isMainFrame: mainFrameTarget,
                                                 sourceProtocol: source?.securityOrigin.protocol)
        }
        if mainFrameTarget {
            appNavigationTarget = nil
            if webView === self.webView { isGoingThroughHistory = navigationAction.navigationType == .backForward }
        }
        if !scheme.isEmpty, !allowed {
            decisionHandler(.cancel, preferences)
            let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if webView === self.webView, mainFrame {
                if let url = navigationAction.request.url,
                   BrowserOutsideLinkPolicy.opensApp(
                       scheme: scheme, isMainFrame: mainFrame,
                       recentTap: taps.isRecent(within: BrowserOutsideLinkPolicy.tapWindow), agentDriving: isAgentDriving()) {
                    openOutside(url, from: webView)
                } else {
                    failPendingNavigation(Self.unsupportedLink(scheme))
                }
                refreshPageState(from: webView)
                isLoading = false
            }
            return
        }
        let desktop = profile.isDesktop || viewportSize.width >= 1024
        preferences.preferredContentMode = desktop ? .desktop : .mobile
        decisionHandler(Self.allowWithoutAppLinks, preferences)
    }

    private static func unsupportedLink(_ scheme: String) -> NSError {
        navigationError(-3002, "Unsupported URL: the page tried to open a '\(scheme):' link, which the browser cannot load.")
    }

    /// Hands `url` to the app for its scheme. When there is none, the link fails like any other unsupported address
    /// and the person sees the browser's error, unless the page or the waiting `navigate` changed meanwhile.
    private func openOutside(_ url: URL, from view: WKWebView) {
        let page = view.url
        let waiting = pendingNavigation
        Self.systemOpen(url) { [weak self, weak view] opened in
            guard !opened, let self, let view, view === self.webView else { return }
            if let waiting, waiting === self.pendingNavigation {
                self.failPendingNavigation(Self.unsupportedLink(url.scheme?.lowercased() ?? ""))
            }
            guard view.url == page else { return }
            self.unopenedLink = url
            self.loadError = WebLoadError(error: URLError(.unsupportedURL), failedURL: url)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().contains("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        if pendingNavigation != nil, let navigation { pendingNavigationFamily.insert(ObjectIdentifier(navigation)) }
        isLoading = true
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        committedURL = webView.url
        agentScriptRan = isGoingThroughHistory && agentScriptEverRan
        searchAwaitingAnswer = nil
        // The replacement engine answered where the first did not: remember that for the next search.
        if let engine = searchMovedFrom { BrowserSearchFallback.noteUnreachable(engine) }
        searchMovedFrom = nil
        if belongsToPendingNavigation(navigation) { pendingNavigationAnswered = true }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        isLoading = false
        loadError = nil
        refreshPageState(from: webView)
        if let url = webView.url?.absoluteString {
            BrowserHistoryStore.shared.record(url: url, title: webView.title ?? "")
        }
        if belongsToPendingNavigation(navigation) { resolvePendingNavigation(.finished) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadFailed(webView, navigation, error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadFailed(webView, navigation, error)
    }

    /// Cancelled loads (superseded by a newer one, policy-cancelled, turned
    /// into a download) are not failures: the newer load, the policy or the
    /// download settles the waiting `navigate` instead.
    private func loadFailed(_ webView: WKWebView, _ navigation: WKNavigation?, _ error: Error) {
        guard webView === self.webView else { return }
        let ns = error as NSError
        let benign = (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled)
            || (ns.domain == WKError.errorDomain && ns.code == 102)
        if benign { return }
        // A search whose engine could not be connected to moves to the fallback engine instead of showing the error.
        let offline = ns.domain == NSURLErrorDomain && ns.code == NSURLErrorNotConnectedToInternet
        if searchAwaitingAnswer != nil, ns.domain == NSURLErrorDomain, !offline,
           let failed = lastRequestedURL, moveSearch(from: failed, in: webView) { return }
        searchAwaitingAnswer = nil
        searchMovedFrom = nil
        isLoading = false
        loadError = WebLoadError(error: error, failedURL: lastRequestedURL)
        if belongsToPendingNavigation(navigation) { failPendingNavigation(error) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        BrowserResourceMonitor.shared.webContentProcessDidTerminate(tabId: tabIdProvider?(), url: currentURL)
        isLoading = false
        loadError = WebLoadError(
            title: AppLocalized("Page Stopped"),
            message: AppLocalized("The system terminated this page’s web content process, most likely to free memory or because the app was in the background. Retry to load it again."),
            systemImage: "exclamationmark.triangle",
            failedURL: webView.url ?? lastRequestedURL)
        failPendingNavigation(Self.navigationError(
            -3001, "The web content process was terminated by the system (likely memory pressure or background suspension). Retry the action; the page will reload."))
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        becameDownload(webView, download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        becameDownload(webView, download)
    }

    private func becameDownload(_ webView: WKWebView, _ download: WKDownload) {
        adopt(download)
        guard webView === self.webView else { return }
        isLoading = false
        if pendingNavigation != nil { resolvePendingNavigation(.download) }
    }
}

// MARK: - UI delegate (§3.4)

extension BrowserUseManager: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let newWindowHandler { return newWindowHandler(configuration, navigationAction.request.url) }
        if navigationAction.request.url != nil { webView.load(navigationAction.request) }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        closeHandler?(webView)
    }
}

// MARK: - Print bridge messages (§3.5)

/// Prints the web view that posted `senkoPrint`. It holds no reference to a
/// manager, so content controllers never retain one, and the route keeps
/// working for popups (which share the opener's controller) after the opener
/// is rebuilt or closed.
final class BrowserPrintMessageHandler: NSObject, WKScriptMessageHandler {
    static let shared = BrowserPrintMessageHandler()

    /// The print presenter; tests replace it.
    var present: @MainActor (WKWebView) -> Void = { view in
        PrintHelper.printWebView(view, jobName: view.title ?? "")
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == BrowserUseManager.printMessageHandlerName, let sender = message.webView else { return }
        present(sender)
    }
}

// MARK: - Load error for process death

extension WebLoadError {
    /// A load error with explicit copy (WebContent process death has no
    /// `NSError` to map).
    init(title: String, message: String, systemImage: String, failedURL: URL?) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.failedURL = failedURL
    }
}

// MARK: - Host view (§8.4)

/// Shows a manager's web view as is. The browser sheet keys this view on the
/// web view's identity, so a rebuilt web view remounts.
struct BrowserWebView: UIViewRepresentable {
    let manager: BrowserUseManager

    func makeUIView(context: Context) -> WKWebView { manager.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
