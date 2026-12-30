import SwiftUI
import UIKit

/// Where a view sits against the part of the transcript that shows (`MessageListViewport.visibleContentRect`): not
/// merely laid out or prefetched, but inside the visible bounds.
struct CodeOnScreen: Equatable {
    /// Its top edge is inside.
    var top: Bool
    /// Its bottom edge is inside.
    var bottom: Bool
    /// Some of it is inside.
    var any: Bool

    static let off = CodeOnScreen(top: false, bottom: false, any: false)
    static let whole = CodeOnScreen(top: true, bottom: true, any: true)

    /// `rect` against `visible` (one coordinate space), with a point of slack for rounding.
    init(_ rect: CGRect, in visible: CGRect) {
        let slack: CGFloat = 1
        func inside(_ y: CGFloat) -> Bool { y >= visible.minY - slack && y <= visible.maxY + slack }
        top = !visible.isEmpty && inside(rect.minY)
        bottom = !visible.isEmpty && inside(rect.maxY)
        any = !visible.isEmpty && rect.maxY > visible.minY && rect.minY < visible.maxY
    }

    init(top: Bool, bottom: Bool, any: Bool) {
        self.top = top
        self.bottom = bottom
        self.any = any
    }
}

/// A clear view behind a card's part that reports where that part sits against the transcript's visible bounds as the
/// list scrolls, and, while `reveal` is true, brings it into view (all of it when it fits, else its top) and says so.
/// Used for the waiting approval card only. Outside a transcript (nothing to scroll) it reports the whole part showing.
struct CodeScreenProbe: UIViewRepresentable {
    var reveal = false
    let report: (CodeOnScreen) -> Void
    var revealed: () -> Void = {}

    func makeUIView(context: Context) -> ProbeView { ProbeView() }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.report = report
        view.revealed = revealed
        if reveal { view.scheduleReveal() }
        view.check()
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.send(.off) }

    final class ProbeView: UIView {
        var report: ((CodeOnScreen) -> Void)?
        var revealed: (() -> Void)?
        private weak var list: UIScrollView?
        private var observations: [NSKeyValueObservation] = []
        private var last: CodeOnScreen?
        private var revealing = false
        private var revealUntil: Date?
        private var inReveal = false
        private var didReveal = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        private var viewport: MessageListViewport? { list?.delegate as? MessageListViewport }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            observations = []
            list = nil
            guard window != nil else { send(.off); return }
            var view = superview
            while let current = view {
                if let scroll = current as? UICollectionView, scroll.delegate is MessageListViewport { list = scroll; break }
                view = current.superview
            }
            if let list {
                let changed: (UIScrollView) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
                observations = [
                    list.observe(\.contentOffset) { scroll, _ in changed(scroll) },
                    list.observe(\.contentSize) { scroll, _ in changed(scroll) },
                    list.observe(\.bounds) { scroll, _ in changed(scroll) },
                    list.observe(\.contentInset) { scroll, _ in changed(scroll) },
                ]
                // The row gets its measured height, and then its content its place in it, without the list moving when the
                // whole card already shows: watch what this view is drawn in, up to the row.
                if let row {
                    let moved: (UIView) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
                    for part in sequence(first: self as UIView, next: { $0 === row ? nil : $0.superview }) {
                        observations += [part.observe(\.frame) { part, _ in moved(part) }, part.observe(\.center) { part, _ in moved(part) },
                                         part.observe(\.bounds) { part, _ in moved(part) }]
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in self?.check() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            check()
        }

        func check() {
            guard window != nil else { return send(.off) }
            guard let list, let viewport else { return send(.whole) }
            // While a reveal runs, every move of the row (its new height, the list's own scroll) brings it back,
            // until the person touches the list.
            if let until = revealUntil, Date() < until, !inReveal {
                if list.isTracking || list.isDragging { revealUntil = nil } else { revealNow() }
            }
            // A row not yet measured to hold this view draws it at the wrong place: not on screen until it is.
            send(heldByRow ? CodeOnScreen(convert(bounds, to: list), in: viewport.visibleContentRect()) : .off)
        }

        /// The row (collection view cell) this view is in.
        private var row: UICollectionViewCell? {
            var view = superview
            while let current = view, !(current is UICollectionViewCell) { view = current.superview }
            return view as? UICollectionViewCell
        }

        /// The row holds all of this view: it has its measured height.
        private var heldByRow: Bool {
            guard let row else { return true }
            let inRow = convert(bounds, to: row)
            return inRow.minY >= -1 && inRow.maxY <= row.bounds.maxY + 1
        }

        func send(_ state: CodeOnScreen) {
            guard state != last else { return }
            last = state
            // Never while SwiftUI updates a view: the report changes observed state.
            DispatchQueue.main.async { [weak self] in self?.report?(state) }
        }

        /// Brings this view into view once its row has been measured to hold it (a row still at its estimated height
        /// draws the card overflowing it, at the wrong place): tried now and on every move of the row or the list for
        /// up to 3 s, then for one more second after the first reveal (the list may follow the bottom meanwhile),
        /// unless the person touches the list.
        func scheduleReveal() {
            guard !revealing else { return }
            revealing = true
            revealUntil = Date() + 3
            DispatchQueue.main.async { [weak self] in self?.revealNow() }
            for delay in [0.25, 0.5, 1.0, 1.5, 2.0, 2.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.revealUntil != nil else { return }
                    self.revealNow()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.05) { [weak self] in
                guard let self else { return }
                self.revealUntil = nil
                self.revealing = false
                self.revealed?()
            }
        }

        private func revealNow() {
            guard window != nil, let list, let viewport, !inReveal, let until = revealUntil, Date() < until else { return }
            guard heldByRow else { return }
            inReveal = true
            defer { inReveal = false }
            viewport.reveal(convert(bounds, to: list))
            if !didReveal {
                didReveal = true
                revealUntil = min(until, Date() + 1)
            }
        }
    }
}
