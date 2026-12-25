import UIKit

/// The area a chat table scrolls sideways in. It tells its owner where the user moved it and when the user let
/// go, and keeps its border in the colour of the current appearance.
final class TableScrollView: UIScrollView, UIScrollViewDelegate {
    /// Gives the border colour for an appearance. A layer colour is fixed once set, so it is asked for again
    /// whenever the appearance changes. Setting the provider does not ask.
    var borderColorProvider: ((UITraitCollection) -> CGColor)?
    /// Called once when a touch, and the movement it started, is over. Cleared before it is called.
    var onInteractionEnded: (() -> Void)?
    /// Called with the offset while a finger or momentum moves the content. Offsets set in code are not reported.
    var onUserScroll: ((CGPoint) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance + [SenkoThemeTrait.self]) { (view: TableScrollView, _: UITraitCollection) in
            view.applyBorderColorForCurrentTraits()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TableScrollView is built in code") }

    func applyBorderColorForCurrentTraits() {
        guard let borderColorProvider else { return }
        layer.borderColor = borderColorProvider(traitCollection)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { applyBorderColorForCurrentTraits() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard isTracking || isDragging || isDecelerating else { return }
        onUserScroll?(contentOffset)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { reportInteractionEnded() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        reportInteractionEnded()
    }

    private func reportInteractionEnded() {
        // Cleared first, so the callback can set a new one for the next touch.
        guard let ended = onInteractionEnded else { return }
        onInteractionEnded = nil
        ended()
    }
}
