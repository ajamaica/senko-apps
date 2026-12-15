import SwiftUI

/// A circular icon label: the 40 pt surface circle with a hairline inside a 48 pt hit area, or the rail's glass
/// circle in iPhone Duo's side rail.
struct SenkoCircleLabel: View {
    let symbol: String
    @Environment(\.isInSideRail) private var inSideRail

    init(symbol: String) { self.symbol = symbol }

    var body: some View {
        if inSideRail {
            Image(systemName: symbol).sideRailCircle()
        } else {
            Image(systemName: symbol).font(.system(size: SenkoControl.Circle.glyph, weight: .regular))
                .foregroundStyle(SenkoColor.ink)
                .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
                .background(SenkoColor.surface, in: Circle())
                .overlay(Circle().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                .contentShape(Rectangle())
        }
    }
}
