import SwiftUI

extension SenkoMotion {
    /// The turn from pointing forward to pointing down. Forward is leftward in right-to-left, so it turns the
    /// other way there.
    static func chevronDegrees(isOpen: Bool, rightToLeft: Bool) -> Double {
        guard isOpen else { return 0 }
        return rightToLeft ? -90 : 90
    }
}

/// Content that opens downward from its top edge and closes back into it. It keeps its natural height and is
/// clipped to the part revealed. Closed, it takes no taps and is not read. Under Reduce Motion it appears and
/// disappears at once.
///
/// Closed content stays in the hierarchy, so its `onAppear` and `.task` run while closed, and a spaced parent
/// stack still puts its spacing around the empty reveal. Android differs: it does not compose closed content.
struct SenkoReveal<Content: View>: View {
    private let isOpen: Bool
    private let content: Content

    init(isOpen: Bool, @ViewBuilder content: () -> Content) {
        self.isOpen = isOpen
        self.content = content()
    }

    var body: some View {
        RevealLayout(fraction: isOpen ? 1 : 0) {
            VStack(spacing: 0) { content }
        }
        .clipped()
        .allowsHitTesting(isOpen)
        .accessibilityHidden(!isOpen)
        .senkoAnimation(isOpen ? .emphasized : SenkoMotion.Token.emphasized.exit, value: isOpen)
    }
}

/// Takes `fraction` of its one subview's natural height and places the subview, whole, from the top.
private struct RevealLayout: Layout {
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: natural.width, height: natural.height * fraction)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// The chevron of a row that opens: forward when closed, turned to point down when open. It is decoration: the
/// row that holds it states expanded or collapsed, so it is hidden from accessibility.
struct SenkoDisclosureChevron: View {
    @Environment(\.layoutDirection) private var layoutDirection
    private let isOpen: Bool

    init(isOpen: Bool) {
        self.isOpen = isOpen
    }

    var body: some View {
        Image(systemName: "chevron.forward")
            .senkoIcon(SenkoIconSize.control)
            .foregroundStyle(SenkoColor.secondary)
            // The glyph mirrors with the language, but the turn is made in screen space: SwiftUI would otherwise
            // mirror the rotation too and point the open chevron up in right-to-left.
            .environment(\.layoutDirection, layoutDirection)
            .rotationEffect(.degrees(SenkoMotion.chevronDegrees(isOpen: isOpen,
                                                                rightToLeft: layoutDirection == .rightToLeft)))
            .senkoAnimation(isOpen ? .emphasized : SenkoMotion.Token.emphasized.exit, value: isOpen)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }
}
