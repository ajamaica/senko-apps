import SwiftUI

/// A circular icon label: the 40 pt surface circle with a hairline inside a 48 pt hit area, or the rail's glass
/// circle in iPhone Duo's side rail.
struct SenkoCircleLabel: View {
    let symbol: String
    let ember: Bool
    @Environment(\.isInSideRail) private var inSideRail
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    private static let macDiameter: CGFloat = 32
    private static let macGlyph: CGFloat = 15
    private static let macHitArea: CGFloat = 36
    #endif

    var window = false
    init(symbol: String, ember: Bool = false, window: Bool = false) { self.symbol = symbol; self.ember = ember; self.window = window }

    /// Prototype, visual only: every ✕ drawn as Close + "own window" in one control. Not wired: both halves close.
    private var pairsWithWindow: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        (symbol == "xmark" || window) && (inSideRail || UIDevice.current.userInterfaceIdiom == .pad)
        #endif
    }
    private static let windowSymbol = "macwindow.on.rectangle"

    var body: some View {
        if pairsWithWindow, inSideRail {
            VStack(spacing: 0) {
                railGlyph(symbol)
                Rectangle().fill(SenkoColor.line).frame(width: SenkoIconSize.rail, height: SenkoBorder.hairline)
                railGlyph(Self.windowSymbol)
            }
            .glassEffect(.regular, in: Capsule())
            .contentShape(Capsule())
        } else if pairsWithWindow {
            HStack(spacing: 0) {
                barGlyph(symbol)
                Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.hairline, height: SenkoControl.Circle.glyph)
                barGlyph(Self.windowSymbol)
            }
            // Exactly one circle tall, and never squeezed by the bar.
            .frame(height: SenkoControl.Circle.diameter)
            .background(SenkoColor.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            .fixedSize()
            .frame(minHeight: SenkoControl.hitArea)
            .contentShape(Rectangle())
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

private extension SenkoCircleLabel {
    func railGlyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: SenkoIconSize.rail, weight: .medium))
            .foregroundStyle(SenkoColor.ink)
            .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
    }
    func barGlyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: SenkoControl.Circle.glyph, weight: .regular))
            .foregroundStyle(SenkoColor.ink)
            .frame(width: SenkoControl.hitArea, height: SenkoControl.Circle.diameter)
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
