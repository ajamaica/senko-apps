import SwiftUI

/// A circular icon label: the 40 pt surface circle with a hairline inside a 48 pt hit area, or the rail's glass
/// circle in iPhone Duo's side rail.
struct SenkoCircleLabel: View {
    let symbol: String
    let ember: Bool
    @Environment(\.isInSideRail) private var inSideRail

    init(symbol: String, ember: Bool = false) { self.symbol = symbol; self.ember = ember }

    var body: some View {
        if inSideRail {
            Image(systemName: symbol).sideRailCircle()
        } else {
            Image(systemName: symbol).font(.system(size: SenkoControl.Circle.glyph, weight: .regular))
                .foregroundStyle(ember ? SenkoColor.ember : SenkoColor.ink)
                .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
                .background(SenkoColor.surface, in: Circle())
                .overlay(Circle().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                .contentShape(Rectangle())
        }
    }
}

/// The chat model picker keeps its native glass on the Duo outer display.
struct SenkoNavigationPicker: ViewModifier {
    var floating = false
    var iconOnly = false

    func body(content: Content) -> some View {
        let label = content
            .padding(.horizontal, iconOnly ? SenkoSpace.s8 : SenkoSpace.s14)
            .padding(.vertical, SenkoSpace.s4)
            .frame(minWidth: SenkoControl.Circle.diameter, minHeight: SenkoControl.Circle.diameter)
        Group {
            if #available(iOS 26, *), floating {
                label.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                label.background(SenkoColor.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            }
        }
        .frame(minWidth: SenkoControl.hitArea, minHeight: SenkoControl.hitArea)
        .contentShape(Rectangle())
    }
}
