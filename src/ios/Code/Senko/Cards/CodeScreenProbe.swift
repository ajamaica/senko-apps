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

    /// `rect` against `visible` (one coordinate space), with a point of slack for rounding. An empty `rect` has no place yet.
    init(_ rect: CGRect, in visible: CGRect) {
        let slack: CGFloat = 1
        func inside(_ y: CGFloat) -> Bool { y >= visible.minY - slack && y <= visible.maxY + slack }
        let placed = !visible.isEmpty && !rect.isEmpty
        top = placed && inside(rect.minY)
        bottom = placed && inside(rect.maxY)
        any = placed && rect.maxY > visible.minY && rect.minY < visible.maxY
    }

    init(top: Bool, bottom: Bool, any: Bool) {
        self.top = top
        self.bottom = bottom
        self.any = any
    }
}

/// A clear view behind a card's part that reports where that part sits against the transcript's visible bounds as the
/// list scrolls, and, while `reveal` is true, brings it into view (all of it when it fits, else its top) and says so.
/// Used for waiting cards only. Outside a transcript (nothing to scroll) it reports the whole part showing.
///
/// What it reports turns a card's main button on for good, so it never answers from inside a layout: the part, its card,
/// its row and the visible height must have kept their places for `ProbeView.settle`, and the whole card must fit in its row.
/// Until then it says nothing new.
struct CodeScreenProbe: UIViewRepresentable {
    /// This is behind the whole card, not a part of it.
    var card = false
    var reveal = false
    let report: (CodeOnScreen) -> Void
    var revealed: () -> Void = {}

    func makeUIView(context: Context) -> ProbeView { ProbeView() }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.report = report
        view.revealed = revealed
        view.isCard = card
        if reveal { view.scheduleReveal() }
        view.schedule()
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.send(.off) }

    final class ProbeView: UIView {
        var report: ((CodeOnScreen) -> Void)?
        var revealed: (() -> Void)?
        /// Behind the whole card.
        var isCard = false
        /// How long a layout keeps still before it is judged. A row gets its place, its height and its content's place one
        /// after the other, up to a frame apart; this is three.
        static let settle: TimeInterval = 0.05
        private static let frame: TimeInterval = 1.0 / 60
        /// Where things were at the last look, and since when.
        private var place: (at: Place, since: TimeInterval)?
        private var scheduled = false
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
            place = nil
            guard window != nil else { send(.off); return }
            var view = superview
            while let current = view {
                if let scroll = current as? UICollectionView, scroll.delegate is MessageListViewport { list = scroll; break }
                view = current.superview
            }
            if let list {
                let changed: (UIScrollView) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.moved() } }
                observations = [
                    list.observe(\.contentOffset) { scroll, _ in changed(scroll) },
                    list.observe(\.contentSize) { scroll, _ in changed(scroll) },
                    list.observe(\.bounds) { scroll, _ in changed(scroll) },
                    list.observe(\.contentInset) { scroll, _ in changed(scroll) },
                ]
                // The row gets its measured height, and then its content its place in it, without the list moving when the
                // whole card already shows: watch what this view is drawn in, up to the row.
                if let row {
                    let moved: (UIView) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.moved() } }
                    for part in sequence(first: self as UIView, next: { $0 === row ? nil : $0.superview }) {
                        observations += [part.observe(\.frame) { part, _ in moved(part) }, part.observe(\.center) { part, _ in moved(part) },
                                         part.observe(\.bounds) { part, _ in moved(part) }]
                    }
                }
            }
            moved()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            moved()
        }

        /// Something this view's place depends on changed, maybe with the rest of the layout still to come: a reveal follows
        /// at once, the report later.
        private func moved() {
            // While a reveal runs, every move of the row (its new height, the list's own scroll) brings it back,
            // until the person touches the list.
            if let list, let until = revealUntil, Date() < until, !inReveal {
                if list.isTracking || list.isDragging { revealUntil = nil } else { revealNow() }
            }
            // The card's place counts for its parts too.
            if isCard, let row { Self.probes(in: row).forEach { $0.schedule() } } else { schedule() }
        }

        /// One look in a turn of its own, however many changes ask for it.
        func schedule() {
            guard !scheduled, window != nil else { return }
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.frame) { [weak self] in
                self?.scheduled = false
                self?.check()
            }
        }

        private func check() {
            guard window != nil else { return send(.off) }
            guard let list, let viewport else { return send(bounds.isEmpty ? .off : .whole) }
            guard let row, !bounds.isEmpty else { return send(.off) }
            let visible = viewport.visibleContentRect()
            let now = Place(part: convert(bounds, to: row),
                            cards: Self.probes(in: row).filter(\.isCard).map { $0.convert($0.bounds, to: row) },
                            row: row.frame, visible: visible.size)
            let time = CACurrentMediaTime()
            if place?.at != now { place = (now, time) }
            guard let place, time - place.since >= Self.settle, !layoutWaits(in: list) else { return schedule() }
            // A row not yet measured to hold its card draws it at the wrong place, above its own top.
            send(now.cardFits ? CodeOnScreen(convert(bounds, to: list), in: visible) : .off)
        }

        private struct Place: Equatable {
            /// This view and the row's cards, in the row.
            var part: CGRect
            var cards: [CGRect]
            /// The row, in the list's content.
            var row: CGRect
            var visible: CGSize

            var cardFits: Bool {
                !cards.isEmpty && (cards + [part]).allSatisfy { !$0.isEmpty && $0.minY >= -1 && $0.maxY <= row.height + 1 }
            }
        }

        /// Whether a view from this one up to `list` still waits for its layout.
        private func layoutWaits(in list: UIView) -> Bool {
            sequence(first: self as UIView, next: { $0 === list ? nil : $0.superview }).contains { $0.layer.needsLayout() }
        }

        private static func probes(in view: UIView) -> [ProbeView] {
            view.subviews.flatMap { ($0 as? ProbeView).map { [$0] } ?? probes(in: $0) }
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
            // Never while SwiftUI updates a view: the report changes observed state. To who asked when it was measured.
            let report = report
            DispatchQueue.main.async { report?(state) }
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
            guard !bounds.isEmpty, heldByRow else { return }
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
