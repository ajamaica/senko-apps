import SwiftUI

/// The approved library empty state: a quiet, leading-aligned invitation to create. Its sizes are the shipped ones,
/// kept so no screen changed when it moved into the Style components.
struct SenkoEmptyState<Actions: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let symbol: String
    /// Draws the ember Senko mark instead of `symbol` (Senko's own surfaces).
    var senkoMark = false
    /// The actions may run past the text column's trailing edge, up to half the page's margin beside it, so a row of
    /// several full-size actions stays one row on a wide window (Code's New project · Clone from URL · Open folder).
    /// The column keeps its place; the caller's own `ViewThatFits` still wraps the actions where that is too narrow.
    var wideActions = false
    @ViewBuilder let actions: () -> Actions

    /// The text column's width (the shipped size).
    static var columnWidth: CGFloat { 472 }

    /// `wideActions`' room in a page `page` wide: the column and half the margin beside it (the column is centred),
    /// or the page inside its padding when that is narrower than the column.
    static func actionsWidth(page: CGFloat) -> CGFloat {
        let inside = max(page - SenkoSpace.s24 * 2, 0)
        return inside > columnWidth ? (inside + columnWidth) / 2 : inside
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: SenkoSpace.s14) {
                    Group {
                        if senkoMark {
                            SenkoMark.image(size: .emptyState).foregroundStyle(SenkoColor.ember)
                        } else {
                            Image(systemName: symbol).font(.system(size: 35, weight: .regular)).foregroundStyle(SenkoColor.secondary)
                        }
                    }
                    .accessibilityHidden(true)
                    Text(title).font(SenkoType.manrope(23, relativeTo: .title2, medium: true))
                        .foregroundStyle(SenkoColor.ink).accessibilityAddTraits(.isHeader)
                    Text(message).font(SenkoType.manrope(14, relativeTo: .subheadline))
                        .foregroundStyle(SenkoColor.secondary).lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 300, alignment: .leading)
                    actions()
                        .frame(width: wideActions ? Self.actionsWidth(page: geometry.size.width) : nil, alignment: .leading)
                }
                // A wider actions row overflows this frame on its trailing side; the column stays where it was.
                .frame(maxWidth: Self.columnWidth, alignment: .leading).padding(SenkoSpace.s24)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
            }
        }
        .background(SenkoColor.paper)
    }
}
