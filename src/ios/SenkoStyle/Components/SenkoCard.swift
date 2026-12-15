import SwiftUI

extension View {
    /// The card surface: `surface` fill (or `fill`, such as `promo` for a promotion card), a `line` border and a 12 pt
    /// corner (18 pt when `large`). No padding or sizing of its own. `border: false` is the borderless form: the fill and
    /// corner only, not clipped (tiles and groups on a sheet's paper that had no outline, such as the browser menu's).
    /// `accent` draws the one border in `ember` instead of `line`, for a card that waits on the person (Code's approval
    /// card and its banner), as Android's `accent`.
    @ViewBuilder
    func senkoCard(large: Bool = false, fill: Color = SenkoColor.surface, border: Bool = true, accent: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: large ? SenkoRadius.lg : SenkoRadius.md)
        if border {
            background(shape.fill(fill))
                .clipShape(shape)
                .overlay(shape.strokeBorder(accent ? SenkoColor.ember : SenkoColor.line, lineWidth: SenkoBorder.regular)
                    .allowsHitTesting(false))
        } else {
            background(shape.fill(fill))
        }
    }
}
