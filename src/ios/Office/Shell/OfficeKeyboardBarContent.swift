import SwiftUI
import UIKit

/// What a UIKit keyboard bar holds (Docs, Slides), as the toolbar's one item: the app's row of buttons, then the shell's
/// cluster (`OfficeKeyboardClusterView`). The toolbar pads every item, and separate items overflowed into its "more" menu
/// or were squeezed to nothing. The cluster always stays whole; the row scrolls in the room it leaves, cut through the
/// middle of a button so it is seen to scroll.
final class OfficeKeyboardBarContent: UIView {
    /// The app's buttons.
    let row: UIStackView
    private(set) var cluster: OfficeKeyboardClusterView?

    private let scroller = UIScrollView()
    private let content = UIStackView()
    private var rowWidth: NSLayoutConstraint!
    private var width: NSLayoutConstraint!
    /// The buttons' least width, which UIButton leaves out of its fitting size.
    private let target: CGFloat
    /// The side the row reads from, and whether it is still to be scrolled there.
    private var start: UIRectEdge?
    private var scrollsToStart = false
    /// What UIToolbar keeps on each side of its one item.
    private static let margin: CGFloat = 25
    /// Between the row and the cluster, so a button cut in half doesn't touch the first tool.
    private static let gap = SenkoSpace.s8

    /// `target`: the least width the app's buttons are constrained to, if any.
    init(row: UIStackView, target: CGFloat = 0) {
        self.row = row
        self.target = target
        super.init(frame: .zero)
        row.axis = .horizontal
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        scroller.showsHorizontalScrollIndicator = false
        scroller.accessibilityIdentifier = "office.keyboard.row"
        scroller.addSubview(row)
        content.axis = .horizontal
        content.alignment = .center
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(scroller)
        content.addArrangedSubview(UIView())
        addSubview(content)
        rowWidth = scroller.widthAnchor.constraint(equalToConstant: 0)
        width = widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            rowWidth, width,
            scroller.heightAnchor.constraint(equalTo: row.heightAnchor),
            row.leadingAnchor.constraint(equalTo: scroller.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroller.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Makes this the bar's one item, on a plain bar: no glass capsule around the buttons. The appearance asks for the
    /// in-app theme's surface and a hairline; iOS 27.1 leaves both out, and the editor's paper shows behind the buttons.
    func fill(_ bar: UIToolbar) {
        let item = UIBarButtonItem(customView: self)
        item.hidesSharedBackground = true
        bar.items = [item]
        bar.tintColor = UIColor(SenkoColor.ember)
        let appearance = UIToolbarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(SenkoColor.surface)
        appearance.shadowColor = UIColor(SenkoColor.line)
        bar.standardAppearance = appearance
        bar.compactAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
    }

    /// Puts `next` in the old cluster's place; the bar lays out again to fit the row beside it.
    func show(_ next: OfficeKeyboardClusterView) {
        cluster?.removeFromSuperview()
        cluster = next
        content.addArrangedSubview(next)
    }

    /// Fits the row and the cluster to the bar: called from the bar's `layoutSubviews`, before the toolbar's own.
    func fit(in bar: UIToolbar) {
        let whole = max(0, bar.bounds.width - bar.safeAreaInsets.left - bar.safeAreaInsets.right - 2 * Self.margin)
        let buttons = row.arrangedSubviews.map { max(target, $0.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width) }
        let shown = Self.shownWidth(of: buttons, spacing: row.spacing, in: whole - (cluster?.buttonsWidth ?? 0) - Self.gap)
        let edge = readingStartEdge(in: LayoutDirection(effectiveUserInterfaceLayoutDirection))
        guard width.constant != whole || rowWidth.constant != shown || start != edge else { return }
        width.constant = whole
        rowWidth.constant = shown
        start = edge
        scrollsToStart = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard scrollsToStart else { return }
        scrollsToStart = false
        // Once the scroll view has its size and its content's: before, it puts the offset back to 0.
        content.layoutIfNeeded()
        scroller.layoutIfNeeded()
        // Right to left the row starts at its right end.
        scroller.contentOffset.x = start == .right ? scroller.contentSize.width - scroller.bounds.width : 0
    }

    /// How much of the row shows in `room`: all of it, else whole buttons and half of the next.
    static func shownWidth(of buttons: [CGFloat], spacing: CGFloat, in room: CGFloat) -> CGFloat {
        var end: CGFloat = 0, cut: CGFloat = 0
        for (index, button) in buttons.enumerated() {
            let start = index == 0 ? 0 : end + spacing
            if index == 0 || start + button / 2 <= room { cut = start + button / 2 }
            end = start + button
        }
        return end <= room ? end : cut
    }
}
