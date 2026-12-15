import SwiftUI
import UIKit
import WebKit

private let localWebAppLog = AppLogger(category: "WebApp")

/// The saved app's swipe back: from the screen edge where reading starts, and only once the finger has
/// travelled or is moving forward fast enough. A touch that grazes the edge or is drawn back does nothing.
enum WebAppSwipeBack {
    static let minimumTravel: CGFloat = 80
    static let minimumSpeed: CGFloat = 500

    static func edges(in direction: LayoutDirection) -> UIRectEdge {
        readingStartEdge(in: direction)
    }

    /// `translationX` and `velocityX` are physical (+x = rightward), as the recognizer reports them.
    static func dismisses(translationX: CGFloat, velocityX: CGFloat, in direction: LayoutDirection) -> Bool {
        let travel = readingDelta(translationX, in: direction)
        let speed = readingDelta(velocityX, in: direction)
        guard travel > 0, speed >= 0 else { return false }
        return travel >= minimumTravel || speed >= minimumSpeed
    }
}

/// What a saved app's navigation to a website becomes. A saved app is code a
/// guest wrote, so it never opens Safari or another app directly: a main-frame
/// link the user really touched (WebKit reports `.linkActivated` and a real
/// touch ended on the web view within the last second, `UserTapTracker`)
/// raises "Open ‹host› in browser?" with the address shown first; anything
/// else (a script, a timer, an iframe, another scheme) is dropped. A touch
/// anywhere followed by a script's `a.click()` passes the touch check, so the
/// confirmation, not the touch, is what guards the user.
enum WebAppOutsideLink: Equatable {
    case ask, ignore

    static func decide(_ url: URL, isMainFrame: Bool, isLinkActivated: Bool, recentTap: Bool) -> WebAppOutsideLink {
        let scheme = url.scheme?.lowercased()
        guard scheme == "http" || scheme == "https", isMainFrame else { return .ignore }
        return isLinkActivated && recentTap ? .ask : .ignore
    }
}

/// A saved local app has its own website data and stays inside its granted folder.
final class WebAppWebViewController: UIViewController, WKNavigationDelegate {
    private let shortcut: WebAppShortcut
    private let resolved: WebAppPathResolver.Resolved
    private var webView: WKWebView!
    private let dialogs = WebPageDialogs()
    private var failureView: UIView?
    private let taps = UserTapTracker()
    private var leaving = LeavingPageGate()

    init(shortcut: WebAppShortcut, resolved: WebAppPathResolver.Resolved) {
        self.shortcut = shortcut
        self.resolved = resolved
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .bottom }

    override func viewDidLoad() {
        super.viewDidLoad()
        // style: exception (Document and canvas content: the saved app's black page canvas before the page paints)
        view.backgroundColor = .black
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.allowsInlineMediaPlayback = true
        configuration.suppressesIncrementalRendering = false
        if let identifier = UUID(uuidString: shortcut.id) {
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: identifier)
        } else {
            // Malformed shortcut IDs must not share another app's default store.
            configuration.websiteDataStore = .nonPersistent()
        }
        // The agent is told pages may name chat files as senko:// URLs; the preview serves them, so the saved app must too.
        let session = shortcut.pathScope == .shared || shortcut.pathScope == .mount ? shortcut.sourceSessionId : shortcut.scopeContext
        configuration.setURLSchemeHandler(SavedWebAppSchemeHandler(session: session), forURLScheme: "senko")
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        // style: exception (Document and canvas content: the saved app's black page canvas before the page paints)
        webView.backgroundColor = .black
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = self
        webView.uiDelegate = dialogs
        taps.attach(to: webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgePanned(_:)))
        edge.edges = WebAppSwipeBack.edges(in: AppDirection.current)
        view.addGestureRecognizer(edge)
        installActions()
        // A downloaded page is never run: it is shown as its text.
        if SenkoWebResource.isDownloaded(resolved.htmlURL) {
            let text = (try? Data(contentsOf: resolved.htmlURL).prefix(SenkoWebResource.readLimit)) ?? Data()
            webView.load(Data(text), mimeType: "text/plain", characterEncodingName: "utf-8", baseURL: URL(string: "about:blank")!)
        } else {
            webView.loadFileURL(resolved.htmlURL, allowingReadAccessTo: resolved.readAccessRoot)
        }
    }

    @objc private func edgePanned(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard gesture.state == .ended,
              WebAppSwipeBack.dismisses(translationX: gesture.translation(in: view).x, velocityX: gesture.velocity(in: view).x,
                                        in: AppDirection.current) else { return }
        dismiss(animated: true)
    }

    private func installActions() {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        // style: exception (Camera and media overlays: the shadow under the control pill over the full-screen web app)
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.3
        container.layer.shadowRadius = 12
        container.layer.shadowOffset = CGSize(width: 0, height: 4)
        view.addSubview(container)

        let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        material.translatesAutoresizingMaskIntoConstraints = false
        // style: exception (Camera and media overlays: the round control pill over the full-screen web app, half its 44 side)
        material.layer.cornerRadius = 22
        material.clipsToBounds = true
        material.layer.borderWidth = SenkoBorder.hairline
        material.layer.borderColor = UIColor(SenkoColor.onOverlay).withAlphaComponent(0.2).cgColor
        container.addSubview(material)

        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.tintColor = UIColor(SenkoColor.onOverlay)
        button.setImage(UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .bold)), for: .normal)
        button.accessibilityLabel = NSLocalizedString("More", comment: "Saved web app actions")
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(children: [
            UIAction(title: NSLocalizedString("Reload", comment: ""), image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in self?.reload() },
            UIAction(title: NSLocalizedString("Share", comment: ""), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.share() },
            UIAction(title: NSLocalizedString("Close", comment: ""), image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in self?.dismiss(animated: true) },
        ])
        container.addSubview(button)
        let safeArea = view.safeAreaLayoutGuide
        var constraints = [
            container.widthAnchor.constraint(equalToConstant: 44),
            container.heightAnchor.constraint(equalToConstant: 44),
            container.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -18),
            container.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -18),
        ]
        for filler in [material, button] as [UIView] {
            constraints += [
                filler.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                filler.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                filler.topAnchor.constraint(equalTo: container.topAnchor),
                filler.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
    }

    private func reload() {
        hideFailure()
        // Reload is also the way home after an in-folder link or about:blank.
        // Clear this shortcut's resource caches, retaining cookies and localStorage.
        let caches: Set<String> = [WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache]
        webView.configuration.websiteDataStore.removeData(ofTypes: caches, modifiedSince: .distantPast) { [weak self] in
            guard let self else { return }
            self.webView.loadFileURL(self.resolved.htmlURL, allowingReadAccessTo: self.resolved.readAccessRoot)
        }
    }

    /// "Open <host> in browser?" over the app; while one shows, further requests are dropped.
    /// After a Cancel the app stays quiet for a while (`LeavingPageGate`).
    private func askToOpen(_ url: URL) {
        guard presentedViewController == nil,
              leaving.route(url, tapped: true, now: ProcessInfo.processInfo.systemUptime) == .ask(url) else { return }
        weak var confirmation: UIViewController?
        let view = OpenInBrowserConfirmation(url: url, opensOutside: true, onCancel: { [weak self] in
            self?.leaving.cancelled(now: ProcessInfo.processInfo.systemUptime)
            confirmation?.dismiss(animated: true)
        }) {
            confirmation?.dismiss(animated: true) { UIApplication.shared.open(url) }
        }
        let controller = UIHostingController(rootView: view)
        controller.sheetPresentationController?.detents = [.medium(), .large()]
        confirmation = controller
        present(controller, animated: true)
    }

    private func share() {
        let sheet = UIActivityViewController(activityItems: [resolved.htmlURL], applicationActivities: nil)
        if UIDevice.current.userInterfaceIdiom == .pad, let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        present(sheet, animated: true)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let destination = navigationAction.request.url else { decisionHandler(.cancel); return }
        let scheme = destination.scheme?.lowercased()
        if scheme == "about" { decisionHandler(.allow); return }
        guard destination.isFileURL else {
            // The app itself stays local; a web link the person touched opens in their browser (`WebAppOutsideLink`).
            switch WebAppOutsideLink.decide(destination, isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
                                            isLinkActivated: navigationAction.navigationType == .linkActivated,
                                            recentTap: taps.isRecent) {
            case .ask: askToOpen(destination)
            case .ignore: break
            }
            decisionHandler(.cancel)
            return
        }
        let directory = resolved.readAccessRoot.standardizedFileURL.path
        let path = destination.standardizedFileURL.path
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        decisionHandler(path == directory || path.hasPrefix(prefix) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportFailure(error)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportFailure(error)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { hideFailure() }

    private func reportFailure(_ error: Error) {
        let failure = error as NSError
        localWebAppLog.warning("Local web app navigation failed: \(failure.domain) (\(failure.code))")
        // Not failures of the page: a load replaced by a newer one, or a link this screen refused.
        if failure.domain == NSURLErrorDomain, failure.code == NSURLErrorCancelled { return }
        if failure.domain == "WebKitErrorDomain", failure.code == 102 { return }
        showFailure(failure.localizedDescription)
    }

    private func showFailure(_ message: String) {
        hideFailure()
        let label = UILabel()
        label.text = message
        label.textColor = UIColor(SenkoColor.onOverlay)
        label.font = SenkoType.headline.uiFont(plain: true)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        var style = UIButton.Configuration.filled()
        style.title = AppLocalized("Retry")
        style.image = UIImage(systemName: "arrow.clockwise")
        style.imagePadding = 8
        style.cornerStyle = .capsule
        let retry = UIButton(configuration: style, primaryAction: UIAction { [weak self] _ in self?.reload() })
        let stack = UIStackView(arrangedSubviews: [label, retry])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Under the actions button, which stays reachable for Close.
        view.insertSubview(stack, aboveSubview: webView)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        failureView = stack
    }

    private func hideFailure() {
        failureView?.removeFromSuperview()
        failureView = nil
    }
}

/// Serves `senko://` resources to a saved web app from its own chat's files and the shared folder
/// only. The chat preview's handler also reaches other chats, memory and skills; a saved app must not.
final class SavedWebAppSchemeHandler: NSObject, WKURLSchemeHandler {
    private let session: String?

    init(session: String?) { self.session = session }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let file = resolve(url),
              let bytes = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            urlSchemeTask.didFailWithError(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError))
            return
        }
        let type = Self.servedType(of: file)
        urlSchemeTask.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: bytes.count,
                                             textEncodingName: SenkoURLSchemeHandler.isText(type) ? "utf-8" : nil))
        urlSchemeTask.didReceive(bytes)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    /// A file the browser downloaded is data here too: never a page or a script.
    static func servedType(of file: URL) -> String {
        let type = SenkoURLSchemeHandler.mimeType(forExtension: file.pathExtension)
        return SenkoWebResource.activeTypes.contains(type) && SenkoWebResource.isDownloaded(file) ? "text/plain" : type
    }

    func resolve(_ url: URL) -> URL? {
        guard url.scheme == "senko", let folder = url.host else { return nil }
        let root: URL
        switch folder {
        case "shared":
            root = SenkoPaths.shared
        case "workspace", "attachments":
            guard let session, SenkoFsRouter.isValidSession(session) else { return nil }
            root = SenkoPaths.session(session, folder)
        default:
            return nil
        }
        let canonical = root.standardizedFileURL.resolvingSymlinksInPath().path
        for subpath in SenkoURLPathDecoding.subPathCandidates(for: url) {
            let file = root.appendingPathComponent(subpath).standardizedFileURL.resolvingSymlinksInPath()
            var directory: ObjCBool = false
            guard file.path.hasPrefix(canonical + "/"),
                  FileManager.default.fileExists(atPath: file.path, isDirectory: &directory), !directory.boolValue else { continue }
            return file
        }
        return nil
    }
}

struct WebAppWebViewScreen: UIViewControllerRepresentable {
    let shortcut: WebAppShortcut
    let resolved: WebAppPathResolver.Resolved
    func makeUIViewController(context: Context) -> WebAppWebViewController {
        WebAppWebViewController(shortcut: shortcut, resolved: resolved)
    }
    func updateUIViewController(_ controller: WebAppWebViewController, context: Context) {}
}
