import SwiftUI
import UIKit

/// Converts between a forward-positive (reading direction) delta and a physical screen-space delta (+x = rightward);
/// the conversion is its own inverse. Physical deltas come from UIKit (`UIPanGestureRecognizer`, view frames) and from
/// SwiftUI geometry too: `GeometryProxy` frames and `DragGesture` locations/translations stay physical in right-to-left
/// (DragGestureDirectionTests), while `.offset(x:)` mirrors. So a drag that drives an offset reads
/// `readingOffset(x: readingDelta(value.translation.width, in: direction))`.
func readingDelta(_ dx: CGFloat, in direction: LayoutDirection) -> CGFloat {
    direction == .rightToLeft ? -dx : dx
}

/// The physical screen edge where reading starts: left in left-to-right, right in right-to-left. For edge swipes.
func readingStartEdge(in direction: LayoutDirection) -> UIRectEdge {
    direction == .rightToLeft ? .right : .left
}

/// The alignment that lands on the screen's right edge in both directions: trailing in left-to-right, leading in
/// right-to-left. For chrome drawn beside something that does not mirror, such as the Duo's side rail.
func screenRightAlignment(in direction: LayoutDirection) -> Alignment {
    direction == .rightToLeft ? .leading : .trailing
}

/// A physical x inside a box `width` wide (a drag's location, a `GeometryReader` point) as the distance from the box's
/// leading edge: `x` in left-to-right, `width − x` in right-to-left. For chrome tracks drawn with `.offset`/`.position`
/// (which mirror) and touched with `DragGesture` (which doesn't).
func readingX(_ x: CGFloat, width: CGFloat, in direction: LayoutDirection) -> CGFloat {
    width / 2 + readingDelta(x - width / 2, in: direction)
}

extension View {
    /// Keeps a subtree left-to-right (media controls, code, charts, timelines).
    func keepsLeftToRight() -> some View {
        environment(\.layoutDirection, .leftToRight)
    }

    /// Offsets along the reading direction: positive moves toward the end of a line (+x points on screen in
    /// left-to-right, −x in right-to-left). SwiftUI mirrors `.offset(x:)` under a right-to-left layout direction, so
    /// this is a plain offset; it names the intent so absolute offsets stand out. ReadingOffsetRenderTests proves it.
    func readingOffset(x: CGFloat) -> some View {
        offset(x: x)
    }

    /// Draws the view horizontally flipped in right-to-left, as-is in left-to-right. For chrome glyphs that point along
    /// the line but have no forward/backward SF Symbol, and for composites whose parts are placed with `.offset`.
    func mirroredInRightToLeft(_ enabled: Bool = true) -> some View {
        flipsForRightToLeftLayoutDirection(enabled)
    }
}

extension UIView {
    /// The UIKit half of `keepsLeftToRight()`. `AppDirection.apply` forces every view's `semanticContentAttribute`
    /// through the appearance proxy. SwiftUI's environment reaches the root view of a control or representable it hosts,
    /// but not the subviews that view builds, and not views outside SwiftUI (attachment views in the chat text view).
    /// Sets the attribute on this view and its current subviews; a value set on the instance wins over the proxy
    /// (IslandAppearanceTests). It is per view, so a subview added later gets the proxy's direction: island it when
    /// adding it (SheetGridView's tiles). UIKit's private views (scroll indicators) are placed by their owner, so they
    /// need nothing.
    func keepsLeftToRight() {
        semanticContentAttribute = .forceLeftToRight
        subviews.forEach { $0.keepsLeftToRight() }
    }
}

/// A disclosure chevron: collapsed it points to the end of the line, expanded it points down, in both directions.
/// `iconSize` draws it at an icon-size token (`senkoIcon`); nil: the surrounding font.
func disclosureChevron(expanded: Bool, iconSize: CGFloat? = nil, weight: Font.Weight = .regular) -> some View {
    let chevron = Image(systemName: "chevron.right") // direction: absolute (mirrored by mirroredInRightToLeft)
    return Group {
        if let iconSize { chevron.senkoIcon(iconSize, weight: weight) } else { chevron }
    }
    .rotationEffect(.degrees(expanded ? 90 : 0))
    .mirroredInRightToLeft()
}
