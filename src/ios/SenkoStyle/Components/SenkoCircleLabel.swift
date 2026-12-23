import SwiftUI

/// A circular icon label: the 40 pt surface circle with a hairline inside a 48 pt hit area, or the rail's glass
/// circle in iPhone Duo's side rail.
struct SenkoCircleLabel: View {
    let symbol: String
    let ember: Bool
    @Environment(\.isInSideRail) private var inSideRail
    @Environment(\.isInJoinedControl) private var joined
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    private static let macDiameter: CGFloat = 32
    private static let macGlyph: CGFloat = 15
    private static let macHitArea: CGFloat = 36
    #endif

    init(symbol: String, ember: Bool = false) { self.symbol = symbol; self.ember = ember }

    var body: some View {
        if joined {
            // One half of a `SenkoJoinedControl`: the control draws the shared surface.
            SenkoJoinedGlyph(symbol: symbol)
        } else if inSideRail {
            Image(systemName: symbol).sideRailCircle()
        } else {
            #if targetEnvironment(macCatalyst)
            Image(systemName: symbol).font(.system(size: Self.macGlyph, weight: .regular))
                .foregroundStyle(SenkoColor.ink)
                .frame(width: Self.macDiameter, height: Self.macDiameter)
                .background(hovered ? SenkoColor.raised : SenkoColor.surface, in: Circle())
                .overlay(Circle().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                .frame(width: Self.macHitArea, height: Self.macHitArea)
                .contentShape(Circle())
                .onHover { hovered = $0 }
            #else
            Image(systemName: symbol).font(.system(size: SenkoControl.Circle.glyph, weight: .regular))
                .foregroundStyle(ember ? SenkoColor.ember : SenkoColor.ink)
                .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
                .background(SenkoColor.surface, in: Circle())
                .overlay(Circle().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                .contentShape(Rectangle())
            #endif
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
