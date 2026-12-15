import Photos
import SwiftUI
import UIKit

/// How the chat's text views (the markdown view, table cells) handle a link, for every way UIKit offers one: the tap,
/// the primary action, the long-press menu and the old action sheet. Everything goes to `handler` (the chat's link
/// handler, and so its link gate, ChatLinkEntry), except a web link's "Open in Safari", which is the system's. With no
/// handler only a web link reaches the system; any other scheme does nothing, so no link of the app's own leaves the
/// gate through UIKit's defaults (a Code conversation's links are inert unless http(s)).
@MainActor enum ChatTextLinks {
    /// Opens outside the chat (tests record).
    static var systemOpen: @MainActor (URL) -> Void = { UIApplication.shared.open($0) }

    static func isWeb(_ url: URL) -> Bool {
        url.scheme.map { ["http", "https"].contains($0.lowercased()) } ?? false
    }

    /// A tap or the primary action. `gated` (a Code conversation, `chatLinksGated`): with no handler only a web link
    /// reaches the system. Not gated: main's handling, the system opens it.
    static func open(_ url: URL, handler: ((URL) -> Void)?, gated: Bool = true) {
        if let handler { handler(url) } else if !gated || isWeb(url) { systemOpen(url) }
    }

    /// The menu's "Open in Safari". Gated: the system for a web link, the chat's handler for anything else. Not gated:
    /// the system, as on main.
    static func openFromMenu(_ url: URL, handler: ((URL) -> Void)?, gated: Bool = true) {
        if !gated || isWeb(url) { systemOpen(url) } else { handler?(url) }
    }

    struct MenuItem {
        let title: String
        let symbol: String
        let perform: @MainActor () -> Void
    }

    /// What a link's long-press menu offers: Copy Link and Open in Safari (`openFromMenu`).
    static func menuItems(for url: URL, handler: ((URL) -> Void)?, gated: Bool = true) -> [MenuItem] {
        [MenuItem(title: AppLocalized("Copy Link"), symbol: "doc.on.doc") { UIPasteboard.general.string = url.absoluteString },
         MenuItem(title: AppLocalized("Open in Safari"), symbol: "safari") { openFromMenu(url, handler: handler, gated: gated) }]
    }

    /// The long-press menu for a link (in place of UIKit's, whose Open would hand the link to the system).
    static func menu(for url: URL, handler: ((URL) -> Void)?, gated: Bool = true) -> UIMenu {
        UIMenu(children: menuItems(for: url, handler: handler, gated: gated).map { item in
            UIAction(title: item.title, image: UIImage(systemName: item.symbol)) { _ in item.perform() }
        })
    }

    /// The link action sheet UIKit asks for with `.presentActions`, over the front-most controller of the first window.
    static func presentActions(for url: URL, in textView: UITextView, range: NSRange, handler: ((URL) -> Void)?, gated: Bool = true) {
        let sheet = UIAlertController(title: url.absoluteString, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: AppLocalized("Copy Link"), style: .default) { _ in
            UIPasteboard.general.string = url.absoluteString
        })
        sheet.addAction(UIAlertAction(title: AppLocalized("Open in Safari"), style: .default) { _ in
            openFromMenu(url, handler: handler, gated: gated)
        })
        sheet.addAction(UIAlertAction(title: AppLocalized("Cancel"), style: .cancel))
        let firstScene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        guard var presenter = firstScene?.windows.first?.rootViewController else { return }
        while let above = presenter.presentedViewController { presenter = above }
        if let popover = sheet.popoverPresentationController {
            let glyphs = textView.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            popover.sourceView = textView
            popover.sourceRect = textView.layoutManager.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
        }
        presenter.present(sheet, animated: true)
    }
}

/// The coordinator of `SelectableMarkdownView`: what one mounted wrapper remembers between SwiftUI's calls,
/// the app-state listening that puts a render off while the app is away, and the text view's delegate answers.
///
/// Written from `docs/cleanroom/ios/chat-markdown-wrapper.md`; rule ids in comments (U, Z, C) are that
/// document's.
extension SelectableMarkdownView {
    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        // MARK: Read and written by the text view and by `makeCoordinator()`

        /// Heights already given to SwiftUI, by whole-number width. The text view replaces and empties it.
        var cachedSizes: [Int: CGFloat] = [:]
        /// The markdown length the heights in `cachedSizes` belong to.
        var cachedSizeMarkdownCount = 0
        /// The link action of the latest update. Read at the moment a link is used.
        var openURL: OpenURLAction?
        /// The link action as a closure (ChatTextLinks); nil when none is installed.
        /// The chat's link gate (`chatLinksGated`), read when a link is used. Gated (a Code conversation, or a kind not
        /// known yet): only http(s) links act without the chat's handler, and UIKit's own Open never sees another
        /// scheme. Not gated: main's handling.
        var linksGate = ChatLinksGate { false }
        var gatesLinks: Bool { linksGate() }
        var linkHandler: ((URL) -> Void)? {
            guard let openURL else { return nil }
            return { openURL($0) }
        }
        var renderer: MarkdownNSRenderer
        var lastFontSize: CGFloat

        /// When the app last left the active state; nil while it is active (C3, C6).
        var inactiveEnteredAt: Date?

        // MARK: What the update remembers (U)

        /// What a render last showed, for the "same content" skip (U6).
        enum RenderedContent: Equatable {
            case blocks([BlockNode], fontSize: CGFloat)
            case markdown(String, fontSize: CGFloat)
        }

        /// Nil until a text view was made for this coordinator.
        var markdownOfLastRender: String?
        var contentOfLastRender: RenderedContent?
        var contentIDOfLastRender: UUID?
        /// The line width of the last update that saw one above 1.
        var lineWidthOfLastUpdate: CGFloat = -1
        /// An update put off while the app was away (U4). It is handed the coordinator when it runs, so that
        /// keeping it here keeps nothing alive in a circle.
        var postponedUpdate: ((Coordinator) -> Void)?

        // MARK: What sizing remembers (Z)

        /// The message font size of the last sizing call (Z3).
        private(set) var fontSizeOfLastSizing: CGFloat?
        /// How many sizing calls were answered by the text system (Z9); only the log reads it.
        private(set) var textSystemMeasurements = 0
        private var hiddenTextView: SelectableMarkdownTextView?

        // MARK: The fade (U7)

        private var fade: TextFadeAnimator?
        private weak var fadingTextView: SelectableMarkdownTextView?

        private var appStateObservers: [NSObjectProtocol] = []

        override init() {
            let size = FontSettings.shared.scaledMessage(16.5)
            lastFontSize = size
            renderer = MarkdownNSRenderer(baseFontSize: size)
            super.init()

            let centre = NotificationCenter.default
            appStateObservers = [
                centre.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.appWillResignActive() }
                },
                centre.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.appDidBecomeActive() }
                },
            ]
        }

        deinit {
            for observer in appStateObservers { NotificationCenter.default.removeObserver(observer) }
        }

        // MARK: App state (C3–C8)

        private func appWillResignActive() {
            inactiveEnteredAt = Date()
        }

        private func appDidBecomeActive() {
            inactiveEnteredAt = nil
            guard UIApplication.shared.applicationState == .active, let update = postponedUpdate else { return }
            postponedUpdate = nil
            update(self)
        }

        /// How long the app has been out of the active state, as far as this coordinator saw it.
        var secondsInactive: TimeInterval {
            inactiveEnteredAt.map { Date().timeIntervalSince($0) } ?? 0
        }

        // MARK: The fade

        func cancelFade() {
            fade?.cancelAll()
        }

        /// The animator, redrawing `textView` from now on.
        func fade(on textView: SelectableMarkdownTextView) -> TextFadeAnimator {
            fadingTextView = textView
            if let fade { return fade }
            let made = TextFadeAnimator { [weak self] in self?.fadingTextView?.setNeedsDisplay() }
            fade = made
            return made
        }

        // MARK: Sizing bookkeeping (Z3, Z9)

        /// Remembers the font size sizing runs at. True when it is not the one of the call before.
        func sizingFontSizeChanged(to fontSize: CGFloat) -> Bool {
            guard fontSizeOfLastSizing != fontSize else { return false }
            fontSizeOfLastSizing = fontSize
            return true
        }

        /// Counts one more answer from the text system and gives the new count.
        func countTextSystemMeasurement() -> Int {
            textSystemMeasurements += 1
            return textSystemMeasurements
        }

        // MARK: The hidden text view (Z9)

        /// A text view that is never shown and has no delegate, kept for measuring.
        func measuringTextView() -> SelectableMarkdownTextView {
            if let hiddenTextView { return hiddenTextView }
            let view = SelectableMarkdownTextView()
            view.isScrollEnabled = false
            view.isEditable = false
            view.isSelectable = false
            view.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
            view.textContainer.lineFragmentPadding = 0
            view.backgroundColor = .clear
            hiddenTextView = view
            return view
        }

        // MARK: Selection (C9)

        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? SelectableMarkdownTextView)?.updateSelectionState()
        }

        // MARK: Text items (C10, C11)

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            // With no action installed only a web link reaches the system (ChatTextLinks).
            return UIAction { [weak self] _ in ChatTextLinks.open(url, handler: self?.linkHandler, gated: self?.gatesLinks ?? true) }
        }

        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem,
                      defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            switch textItem.content {
            case .link(let url):
                return UITextItem.MenuConfiguration(preview: nil, menu: ChatTextLinks.menu(for: url, handler: linkHandler, gated: gatesLinks))
            case .textAttachment(let attachment):
                // An empty menu keeps the system's own menu for the placeholder picture away.
                var actions: [UIMenuElement] = []
                if let picture = (attachment as? ImageAttachment)?.loadedImage {
                    actions = Self.pictureMenuActions(for: picture)
                }
                return UITextItem.MenuConfiguration(preview: nil, menu: UIMenu(children: actions))
            default:
                return nil
            }
        }

        private static func pictureMenuActions(for picture: UIImage) -> [UIMenuElement] {
            let copy = UIAction(title: AppLocalized("Copy Image"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.image = picture
            }
            let save = UIAction(title: AppLocalized("Save to Camera Roll"),
                                image: UIImage(systemName: "square.and.arrow.down")) { _ in
                savePictureToLibrary(picture)
            }
            return [copy, save]
        }

        /// A refusal and a failed save are both silent.
        private nonisolated static func savePictureToLibrary(_ picture: UIImage) {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else { return }
                PHPhotoLibrary.shared().performChanges({
                    _ = PHAssetChangeRequest.creationRequestForAsset(from: picture)
                }, completionHandler: nil)
            }
        }

        // MARK: The older link question (C12)

        func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                      interaction: UITextItemInteraction) -> Bool {
            if interaction == .presentActions {
                ChatTextLinks.presentActions(for: URL, in: textView, range: characterRange, handler: linkHandler, gated: gatesLinks)
            } else {
                ChatTextLinks.open(URL, handler: linkHandler, gated: gatesLinks)
            }
            return false
        }
    }
}
