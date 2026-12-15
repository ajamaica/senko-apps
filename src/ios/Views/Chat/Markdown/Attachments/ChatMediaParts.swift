import SwiftUI
import UIKit

/// Pieces the picture, video, sound and formula attachments of a chat reply have in common.
/// Spec: `docs/cleanroom/ios/chat-markdown-media-attachments.md` (rules X, I30, V11, I36, V15).
enum ChatMediaParts {
    /// What every one of these attachments hands the text system to draw: nothing. The text system only asks an
    /// attachment for its size when it has a picture, and the real content is a view the host lays over the box.
    static let blankPixel = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    /// A picture or a video frame is shown at most this wide.
    static let widestPicture: CGFloat = 400
    /// The height reserved for a picture or video nothing is known about yet.
    static let waitingHeight: CGFloat = 200

    /// Tall media stops at half the window. Read on every use: the window changes when a foldable opens.
    static func tallestPicture() -> CGFloat { WindowMetrics.bounds().height / 2 }

    /// The last path part of a link, query included; the whole link when it has no slash.
    static func fileName(of source: String) -> String {
        guard let slash = source.lastIndex(of: "/") else { return source }
        return String(source[source.index(after: slash)...])
    }

    static func symbol(_ name: String, size: CGFloat, weight: UIImage.SymbolWeight = .regular) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: weight))
    }

    static func smallCaption(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        // style: exception (Chat content: the image placeholder in a message)
        label.font = .systemFont(ofSize: 12)
        // style: exception (Chat content: the image placeholder in a message)
        label.textColor = .secondaryLabel
        return label
    }

    /// The grey box shown while a picture or video has nothing to show (still loading, or failed: both look the
    /// same). It reacts to nothing.
    static func waitingView(width: CGFloat, icon: UIImage?, caption: String) -> UIView {
        let outer = UIView(frame: CGRect(x: 0, y: 0, width: width, height: waitingHeight))
        let box = UIView(frame: CGRect(x: 0, y: 0, width: min(width, widestPicture), height: waitingHeight))
        box.backgroundColor = .secondarySystemBackground
        // style: exception (Chat content: the image placeholder in a message)
        box.layer.cornerRadius = 8
        box.clipsToBounds = true
        outer.addSubview(box)

        let mark = UIImageView(image: icon)
        // style: exception (Chat content: the image placeholder in a message)
        mark.tintColor = .tertiaryLabel
        mark.sizeToFit()
        mark.center = CGPoint(x: box.bounds.midX, y: box.bounds.midY - 12)
        box.addSubview(mark)

        let name = smallCaption(caption)
        name.textAlignment = .center
        name.frame = CGRect(x: 8, y: mark.frame.maxY + 8, width: box.bounds.width - 16, height: 16)
        box.addSubview(name)
        return outer
    }

    /// Shows `screen` over the whole screen from the view controller `origin` sits in. Closing it puts the chat
    /// list back where it was when it opened. Does nothing when `origin` is in no view controller.
    static func presentOverScreen<Screen: View>(from origin: UIView, @ViewBuilder screen: () -> Screen) {
        guard let presenter = origin.nearestViewController() else { return }
        let list = origin.enclosingScrollView()
        let host = UIHostingController(
            rootView: ScrollRestoringDismissWrapper(scrollView: list, savedOffset: list?.contentOffset, content: screen))
        host.modalPresentationStyle = .overFullScreen
        host.modalTransitionStyle = .crossDissolve
        presenter.present(host, animated: true)
    }
}

/// A single tap that runs a closure with the view it sits on.
///
/// It is its own target, so everything the tap needs lives in the recogniser and goes away with the view; there
/// is no helper object to keep alive. It has no delegate: against the chat text view's own recognisers the
/// system's defaults apply.
final class ChatMediaTap: UITapGestureRecognizer {
    private let whenTapped: (UIView) -> Void

    init(whenTapped: @escaping (UIView) -> Void) {
        self.whenTapped = whenTapped
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(tapped))
    }

    @objc private func tapped() {
        guard let view else { return }
        whenTapped(view)
    }
}
