import SwiftUI
import UIKit

/// Fixed-height text attachment that hosts a SwiftUI card for a rich block.
/// Subclasses override `makeContent(container:)`. Fixed height, so no async re-measure is needed.
class HostedCardAttachment: NSTextAttachment {
    let cardHeight: CGFloat
    /// Lower-cased fence language this card was built for.
    let language: String
    /// Refreshed on every render, so a cached card always knows its current message.
    var context = RichBlockContext()
    /// The card's actions, kept across re-hosts so "Enable actions", progress and the last error
    /// survive scrolling. Set by `cardActions()`; nil until a card asks for it.
    @MainActor private(set) var actions: RichCardActions?
    /// The fence body the card was built from (set by `RichBlockRegistry.attachment`), for the full screen's Pin,
    /// Share and Copy.
    var fenceBody: String?

    init(language: String, cardHeight: CGFloat) {
        self.language = language
        self.cardHeight = cardHeight
        super.init(data: nil, ofType: nil)
        image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        CGRect(x: 0, y: 0, width: lineFrag.width, height: height(forWidth: lineFrag.width))
    }

    /// The card's height in a row of `width`: fixed, unless a card must show its text whole (the checkout card).
    func height(forWidth width: CGFloat) -> CGFloat { cardHeight }

    /// Actions for the card's current message: the kept instance, rebuilt only when
    /// `context.messageId` or `context.sessionId` changed since it was made.
    @MainActor func cardActions() -> RichCardActions {
        if let actions, actions.messageId == context.messageId, actions.sessionId == context.sessionId { return actions }
        let made = RichCardActions(language: language, messageId: context.messageId, sessionId: context.sessionId)
        actions = made
        return made
    }

    /// The inline card. `container` can present a full-screen view.
    @MainActor func makeContent(container: CardContainerView) -> AnyView {
        preconditionFailure("\(type(of: self)) must override makeContent(container:)")
    }

    @MainActor func makeView(width: CGFloat) -> UIView {
        let container = CardContainerView(frame: CGRect(x: 0, y: 0, width: width, height: height(forWidth: width)))
        let host = UIHostingController(rootView: makeContent(container: container))
        host.sizingOptions = []
        // Inside the scrolling text view the card must not inherit safe-area insets,
        // or its content shifts when scrolled under the navigation/tab bars.
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.frame = container.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(host.view)
        container.attach(host)
        container.card = self
        return container
    }
}

/// Owns the card's hosting controller for as long as the card view lives
/// (the controller is not a child VC; the text view only keeps the UIView).
final class CardContainerView: UIView {
    private(set) var host: UIViewController?
    /// The card this view draws, so its full screen knows what it shows.
    fileprivate weak var card: HostedCardAttachment?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    fileprivate func attach(_ controller: UIViewController) { host = controller }

    private func presenterViewController() -> UIViewController? {
        var responder: UIResponder? = superview
        while let r = responder {
            if let vc = r as? UIViewController { return vc }
            responder = r.next
        }
        return nil
    }

    /// Presents full screen from the nearest real view controller, mirroring how the
    /// image/video/audio attachments present their previews.
    func presentFullScreen<V: View>(_ view: V) {
        guard let presenter = presenterViewController() else { return }
        let source = card.flatMap { card in
            card.fenceBody.map { RichCardSource(language: card.language, body: $0, sessionId: card.context.sessionId) }
        }
        let full = UIHostingController(rootView: view.environment(\.richCardSource, source))
        full.modalPresentationStyle = .fullScreen
        presenter.present(full, animated: true)
    }

    /// Destructive confirmation as a UIKit action sheet (a SwiftUI dialog inside this card's
    /// hosting controller, which is not in the view-controller hierarchy, may never present).
    /// Anchored to the card for iPad popovers. Returns false when nothing could present it.
    @discardableResult
    func presentConfirmation(title: String, confirmTitle: String, cancelTitle: String,
                             onConfirm: @escaping () -> Void) -> Bool {
        guard let presenter = presenterViewController() else { return false }
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: confirmTitle, style: .destructive) { _ in onConfirm() })
        sheet.addAction(UIAlertAction(title: cancelTitle, style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = self
            popover.sourceRect = bounds
        }
        presenter.present(sheet, animated: true)
        return true
    }
}

/// Media that reads its file from one chat. A nil `sessionId` means the chat wasn't known at
/// render time, and the active one is used.
protocol ChatScopedAttachment: AnyObject {
    var sessionId: String? { get set }
}

extension NSAttributedString {
    /// Points every rich card in this string at `messageId`. Finished messages are pre-rendered once without a
    /// message (`AIChatViewModel.cacheAttributedString`); without this their cards reject every action with
    /// "Open the chat to use this card.". Media learns its chat the same way; a view with no chat leaves it alone.
    func stampCardContext(messageId: UUID?, sessionId: String? = nil) {
        guard length > 0 else { return }
        enumerateAttribute(.attachment, in: NSRange(location: 0, length: length)) { value, _, _ in
            if let media = value as? any ChatScopedAttachment {
                if let sessionId, media.sessionId != sessionId { media.sessionId = sessionId }
                return
            }
            guard let card = value as? HostedCardAttachment,
                  card.context.messageId != messageId || card.context.sessionId != sessionId else { return }
            card.context = RichBlockContext(messageId: messageId, sessionId: sessionId)
        }
    }
}

/// Shared card boundary. No padding or sizing here: hosted cards retain their
/// registered heights and native action/scroll hit testing.
extension View {
    /// The Style card (surface, `line` border 1, radius 12): the same drawing as before 1.0.
    func chatRichCardSurface() -> some View {
        senkoCard()
    }
}
