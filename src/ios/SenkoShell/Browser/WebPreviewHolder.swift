import SwiftUI
import UIKit
import WebKit

/// Where a preview's navigations may go.
///
/// - Web schemes (`http`, `https`, `about`, `blob`) load, except that a chat
///   page's own top level never goes to `http` or `https`: the user is asked to
///   open that address in the browser instead.
/// - `senko:` loads only from a page that itself has a `senko://` address (not
///   a local file outside the chat's folders, which has a `file:` grant instead).
/// - `file:` loads only inside the page's own read grant (its folder).
/// - Any other scheme (another app, a phone number, the app's own deep links
///   through the system) is opened only for a web page the user opened by
///   tapping a link, for a main-frame link the user tapped: WebKit reports the
///   navigation as `.linkActivated` and a real touch ended on the web view
///   within the last second (`UserTapTracker`). `.linkActivated` alone is not
///   enough: a script's `a.click()` reports it too. The touch window narrows
///   that to a script running right after a real tap, which this cannot tell
///   apart. Pages the agent opened (records) and pages from a chat's folders
///   never open anything outside.
enum PreviewNavigationPolicy {
    enum Page: Equatable { case chatFile(grant: URL?), webTapped, webRecord }
    enum Decision: Equatable { case allow, cancel, openOutside, askToOpen, blocked }

    static let webSchemes: Set<String> = ["http", "https", "about", "blob"]

    /// Every scheme the app itself registers (its URL types: the bundle id, `senko`,
    /// the sign-in callbacks), plus `file`: a web page must never hand one to the
    /// system, which would route it back into the app (a fake callback into a
    /// pending sign-in).
    static let ownSchemes: Set<String> = {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        var schemes = Set(types.flatMap { ($0["CFBundleURLSchemes"] as? [String]) ?? [] }.map { $0.lowercased() })
        schemes.formUnion(["senko", "file", (Bundle.main.bundleIdentifier ?? "").lowercased()])
        schemes.remove("")
        return schemes
    }()

    static func decide(_ url: URL?, page: Page, isMainFrame: Bool, isLinkActivated: Bool, recentTap: Bool) -> Decision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .allow }
        // A chat page never takes its top level to a website: the chat's store is
        // for the chat's own pages. For a link the user really tapped they are
        // asked to open the address in the browser (`OpenInBrowserConfirmation`);
        // a script, a refresh, a form or a timer is only stopped (`.blocked`), so
        // the page cannot raise the confirmation when it likes.
        if case .chatFile = page, isMainFrame, scheme == "http" || scheme == "https" {
            return isLinkActivated && recentTap ? .askToOpen : .blocked
        }
        if webSchemes.contains(scheme) { return .allow }
        switch (scheme, page) {
        // Only a page that itself has a senko:// address (served by its chat's handler).
        case ("senko", .chatFile(let grant)): return grant == nil ? .allow : .cancel
        case ("file", .chatFile(let grant)):
            guard let grant else { return .cancel }
            let folder = grant.standardizedFileURL.path + "/"
            return url.standardizedFileURL.path.hasPrefix(folder) ? .allow : .cancel
        case (_, .webTapped) where !ownSchemes.contains(scheme):
            return isMainFrame && isLinkActivated && recentTap ? .openOutside : .cancel
        default: return .cancel
        }
    }
}

/// When a real touch last ended on a web view: a tap recogniser that never
/// takes the touches from the page.
final class UserTapTracker: NSObject, UIGestureRecognizerDelegate {
    private(set) var lastTap: Date?
    static let window: TimeInterval = 1

    func attach(to view: UIView) {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }
    @objc private func tapped() { lastTap = Date() }
    var isRecent: Bool { isRecent(within: Self.window) }
    /// A tap from the future (the device clock moved back) is not recent: its age is unknown.
    func isRecent(within seconds: TimeInterval, now: Date = Date()) -> Bool {
        lastTap.map { (0...seconds).contains(now.timeIntervalSince($0)) } ?? false
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// What a page's attempt to leave for a website becomes: the confirmation for
/// a link the user tapped, a note in the bar otherwise. After the user cancels
/// the confirmation, the same page cannot raise it again for
/// `quietAfterCancel` seconds (it gets the note instead), so a page cannot
/// bring it back in a loop.
@MainActor
struct LeavingPageGate {
    static let quietAfterCancel: TimeInterval = 10
    enum Outcome: Equatable { case ask(URL), note(String) }
    private var quietUntil: TimeInterval = 0

    /// `now`: uptime in seconds.
    func route(_ url: URL, tapped: Bool, now: TimeInterval) -> Outcome {
        tapped && now >= quietUntil ? .ask(url) : .note(OpenInBrowserConfirmation.shownHost(url))
    }

    mutating func cancelled(now: TimeInterval) { quietUntil = now + Self.quietAfterCancel }
}

/// The navigation delegate of the terminal's file preview: a chat page's rules.
final class LocalPageNavigationDelegate: NSObject, WKNavigationDelegate {
    let grant: URL?
    /// A website the page tried to take its top level to, and whether the user
    /// tapped a link for it: the host asks or shows a note (`LeavingPageGate`).
    var onLeave: ((URL, Bool) -> Void)?
    let taps = UserTapTracker()
    init(grant: URL?) { self.grant = grant }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let decision = PreviewNavigationPolicy.decide(navigationAction.request.url, page: .chatFile(grant: grant),
            isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
            isLinkActivated: navigationAction.navigationType == .linkActivated, recentTap: taps.isRecent)
        decisionHandler(decision == .allow ? .allow : .cancel)
        guard let url = navigationAction.request.url else { return }
        if decision == .askToOpen { onLeave?(url, true) } else if decision == .blocked { onLeave?(url, false) }
    }
}

/// What a page a guest record opened may not reach: it cannot ask for the
/// camera, the microphone or motion (refused without a prompt), cannot see a
/// location API (no prompt can follow), and its `window.print()` does nothing,
/// so it cannot raise the print sheet with no tap. It opens no new window
/// (no `createWebViewWith`).
@MainActor
final class PrivatePageGuard: NSObject, WKUIDelegate {
    nonisolated static let mediaDecision: WKPermissionDecision = .deny

    /// Hides the location API. iOS offers no public WebKit delegate answer for
    /// location (only for camera, microphone and motion), so it is hidden from
    /// script instead: in every frame that loads a document (the script runs in
    /// all frames), and in a frame's window reached through the frame element
    /// (`contentWindow`, `contentDocument`), which covers a fresh frame's
    /// `about:blank` that user scripts do not reach. A frame window reached
    /// only by index (`window.frames[0]`) is not covered.
    nonisolated static var locationScript: WKUserScript { WKUserScript(source: """
        (function () {
          function hide(w) {
            try { Object.defineProperty(w.Navigator.prototype, 'geolocation', { get: function () { return undefined }, configurable: false }); } catch (e) {}
          }
          hide(window);
          try {
            var win = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, 'contentWindow');
            Object.defineProperty(HTMLIFrameElement.prototype, 'contentWindow', {
              get: function () { var w = win.get.call(this); if (w) { hide(w); } return w; }, configurable: false });
            var doc = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, 'contentDocument');
            Object.defineProperty(HTMLIFrameElement.prototype, 'contentDocument', {
              get: function () { var d = doc.get.call(this); if (d && d.defaultView) { hide(d.defaultView); } return d; }, configurable: false });
          } catch (e) {}
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false) }

    /// `window.print()` does nothing, so the page cannot raise the print sheet.
    nonisolated static var printScript: WKUserScript { WKUserScript(source: """
        (function () { try { window.print = function () {}; } catch (e) {} })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false) }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(Self.mediaDecision)
    }

    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

@MainActor
final class WebViewHolder: NSObject, ObservableObject {
    let webView: WKWebView
    @Published var pageTitle = ""
    @Published var currentURL = ""
    @Published var isLoading = false
    @Published var loadError: WebLoadError?
    /// A website a chat page's tapped link tried to take its top level to; the
    /// view asks the user (`openInBrowserFlow`) and clears it.
    @Published var browserRequest: URL?
    /// The host of the last website the page tried to go to by itself (or while
    /// quiet after a Cancel): shown as a note in the bar, never a prompt.
    @Published var blockedHost: String?
    private var leaving = LeavingPageGate()

    private let originalURL: URL
    private let localFile: Bool
    /// A chat page's `senko://` address, served by the confined handler; nil for
    /// a web page or a local file outside the chat's folders (that one loads as
    /// `file://` with read access to its folder only).
    private let pageAddress: URL?
    private let pageChat: String?
    private var started = false
    private var startTask: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    /// Local pages only: a web page in the preview keeps WebKit's default answers.
    private let dialogs = WebPageDialogs()
    /// Private pages only: camera, microphone and motion are refused.
    private let privateGuard = PrivatePageGuard()

    /// Only a web page the user opened by tapping a link may hand a tapped link to another app.
    private let allowsOtherApps: Bool
    private let taps = UserTapTracker()
    /// A web page a guest record opened: it has a store of its own that is
    /// never written to disk, so it gets none of the browser's cookies, storage
    /// or credentials, and what it sets is gone when it closes.
    let isPrivate: Bool

    init(url: URL, localFile: Bool, allowsOtherApps: Bool = false, privateData: Bool = false) {
        originalURL = url
        self.localFile = localFile
        self.allowsOtherApps = allowsOtherApps && !localFile && !privateData
        isPrivate = privateData && !localFile
        pageAddress = localFile ? SenkoWebResource.address(of: url) : nil
        pageChat = localFile ? SenkoWebResource.owningChat(of: url) : nil
        let configuration = WKWebViewConfiguration()
        configuration.processPool = BrowserUseManager.sharedProcessPool
        // A tapped web page keeps the browser's data; a local page and a
        // recorded web page never get it.
        configuration.websiteDataStore = localFile ? PreviewDataStore.store(forPageAt: url)
            : privateData ? .nonPersistent() : .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // A private page cannot cover its bar and the "Private preview" marker.
        configuration.preferences.isElementFullscreenEnabled = !isPrivate
        // A chat file's page reads only its own chat's files; a web page none.
        configuration.setURLSchemeHandler(SenkoURLSchemeHandler(sessionID: pageChat), forURLScheme: "senko")
        // A private page gets no print bridge (it could raise the print sheet with
        // no tap); the user still prints from the menu. Private pages and chat
        // pages see no location API.
        configuration.userContentController.addUserScript(isPrivate ? PrivatePageGuard.printScript
                                                                    : BrowserUseManager.printBridgeScript())
        if isPrivate || localFile { configuration.userContentController.addUserScript(PrivatePageGuard.locationScript) }
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = true
        if !localFile { webView.customUserAgent = Self.configuredUserAgent() }
        webView.navigationDelegate = self
        taps.attach(to: webView)
        if localFile { webView.uiDelegate = dialogs }
        if isPrivate { webView.uiDelegate = privateGuard }
        else { configuration.userContentController.add(WeakScriptMessageHandler(self), name: BrowserUseManager.printMessageHandlerName) }
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] _, change in
                let title = change.newValue ?? nil
                Task { @MainActor [weak self] in
                    if let title, !title.isEmpty { self?.pageTitle = title }
                }
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, change in
                let url = change.newValue ?? nil
                Task { @MainActor [weak self] in self?.currentURL = url?.absoluteString ?? "" }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, change in
                let loading = change.newValue ?? false
                Task { @MainActor [weak self] in self?.isLoading = loading }
            },
        ]
    }

    deinit { startTask?.cancel() }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        startTask = Task { @MainActor [weak self] in
            for _ in 0..<40 {
                guard let view = self?.webView, !Task.isCancelled else { return }
                if view.window != nil { break }
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            loadOriginal()
        }
    }

    private func loadOriginal() {
        loadError = nil
        if let pageAddress { webView.load(URLRequest(url: pageAddress, cachePolicy: .reloadIgnoringLocalCacheData)) }
        else if localFile { loadFile(originalURL) }
        else { webView.load(URLRequest(url: originalURL)) }
    }

    private func loadFile(_ url: URL) {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        webView.loadFileRequest(request, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    /// The page tried to take its top level to `url`: the confirmation for a
    /// tapped link, else the note (`LeavingPageGate`). `now`: uptime.
    func leave(_ url: URL, tapped: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        switch leaving.route(url, tapped: tapped, now: now) {
        case .ask(let url): browserRequest = url
        case .note(let host): blockedHost = host
        }
    }

    /// The user cancelled the confirmation: the page stays quiet for a while.
    func promptCancelled(now: TimeInterval = ProcessInfo.processInfo.systemUptime) { leaving.cancelled(now: now) }

    func retryFailedLoad() { loadOriginal() }
    func reload() { loadError = nil; webView.reload() }
    func stopLoading() { webView.stopLoading() }

    func reloadCurrentPreview() {
        loadError = nil
        // Nothing loaded yet (a failed first load): the first load's own route.
        guard webView.url != nil else { loadOriginal(); return }
        let current = webView.url ?? originalURL
        if current.isFileURL {
            // Reissuing a file request can reuse cached sibling scripts. A real
            // reload refreshes subresources and retains the page's read grant.
            if webView.url != nil { webView.reloadFromOrigin() }
            else { loadFile(current) }
        } else { webView.reload() }
    }

    func setDesktopMode(_ enabled: Bool) {
        webView.customUserAgent = enabled ? UserAgentProfile.desktopSafari.userAgentString : Self.configuredUserAgent()
        reload()
    }

    private static func configuredUserAgent() -> String? {
        let defaults = UserDefaults.standard
        let profile = defaults.string(forKey: "BrowserUserAgentProfile").flatMap(UserAgentProfile.init(rawValue:)) ?? .mobileSafari
        guard profile == .custom else { return profile.userAgentString }
        let custom = defaults.string(forKey: "BrowserCustomUserAgentString") ?? ""
        return custom.isEmpty ? nil : custom
    }

    func printPage() { PrintHelper.printWebView(webView, jobName: pageTitle) }

    /// The page shown, as a file URL when it is a chat page (what Publish compares).
    var currentPage: String {
        if let url = webView.url, url.scheme == "senko",
           let file = SenkoWebResource.location(of: url, sessionID: pageChat).first?.file { return file.absoluteString }
        return currentURL
    }
}

extension WebViewHolder: WKScriptMessageHandler, WKNavigationDelegate {
    /// Opens another app's link (tests record).
    @MainActor static var systemOpen: (URL) -> Void = { UIApplication.shared.open($0) }

    /// Whether a link that is not a web page may go to another app: never one of the app's own schemes
    /// (`PreviewNavigationPolicy.ownSchemes`, ChatLinkEntry.isAppLink), so a page can't pre-fill a form or open a
    /// terminal by hopping back into the app, whatever conversation opened the preview. nil for a web page, which
    /// `PreviewNavigationPolicy.decide` rules on.
    static func outsideNavigation(_ url: URL) -> Bool? {
        guard let scheme = url.scheme?.lowercased(), !PreviewNavigationPolicy.webSchemes.contains(scheme), scheme != "file" else { return nil }
        return !PreviewNavigationPolicy.ownSchemes.contains(scheme) && !ChatLinkEntry.isAppLink(url)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == BrowserUseManager.printMessageHandlerName { printPage() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let page: PreviewNavigationPolicy.Page = localFile ? .chatFile(grant: pageAddress == nil ? originalURL.deletingLastPathComponent() : nil)
            : (allowsOtherApps ? .webTapped : .webRecord)
        let decision = PreviewNavigationPolicy.decide(navigationAction.request.url, page: page,
            isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
            isLinkActivated: navigationAction.navigationType == .linkActivated, recentTap: taps.isRecent)
        switch decision {
        case .allow: decisionHandler(.allow)
        case .cancel: decisionHandler(.cancel)
        case .askToOpen, .blocked:
            decisionHandler(.cancel)
            if let url = navigationAction.request.url { leave(url, tapped: decision == .askToOpen) }
        case .openOutside:
            decisionHandler(.cancel)
            if let url = navigationAction.request.url, Self.outsideNavigation(url) == true { Self.systemOpen(url) }
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { loadError = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loadError = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadError = WebLoadError(error: error, failedURL: originalURL)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadError = WebLoadError(error: error, failedURL: originalURL)
    }
}
