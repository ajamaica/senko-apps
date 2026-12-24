import SwiftUI

/// Two bar buttons joined in one capsule, as a desktop window's controls sit together: the screen's own button
/// first (its Close), then a second action as a glyph. One circle tall, each half a hit area wide, with a hairline
/// between them.
///
/// The first button is any button whose label is a `SenkoCircleLabel` or a `SenkoJoinedClose`: inside the control it
/// draws as a bare glyph on the shared surface. `ownsSurface` false leaves the capsule to the bar, for plain bar
/// items the system draws on its own glass.
struct SenkoJoinedControl<First: View>: View {
    private let symbol: String
    private let label: LocalizedStringKey
    private let identifier: String?
    private let ownsSurface: Bool
    private let action: () -> Void
    private let first: First

    init(_ symbol: String, label: LocalizedStringKey, identifier: String? = nil, ownsSurface: Bool = true,
         action: @escaping () -> Void, @ViewBuilder first: () -> First) {
        self.symbol = symbol
        self.label = label
        self.identifier = identifier
        self.ownsSurface = ownsSurface
        self.action = action
        self.first = first()
    }

    var body: some View {
        let pair = HStack(spacing: 0) {
            first.buttonStyle(.plain).environment(\.isInJoinedControl, true)
            Rectangle().fill(SenkoColor.line)
                .frame(width: SenkoBorder.hairline, height: SenkoControl.Circle.glyph)
                .accessibilityHidden(true)
            Button(action: action) { SenkoJoinedGlyph(symbol: symbol) }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier ?? "")
        }
            .frame(height: SenkoControl.Circle.diameter)
            .fixedSize()
        if ownsSurface {
            pair.background(SenkoColor.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                .frame(minHeight: SenkoControl.hitArea)
        } else {
            pair
        }
    }
}

extension EnvironmentValues {
    /// True for the buttons of a joined control: two circle buttons sharing one capsule, one circle tall.
    @Entry var isInJoinedControl = false
}

/// A glyph of a joined control: a hit area wide, one circle tall, on the control's shared surface.
struct SenkoJoinedGlyph: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: SenkoControl.Circle.glyph, weight: .regular))
            .foregroundStyle(SenkoColor.ink)
            .frame(width: SenkoControl.hitArea, height: SenkoControl.Circle.diameter)
            .contentShape(Rectangle())
    }
}

/// A bar button's own label, or Close's glyph when the button is half of a joined control.
struct SenkoJoinedClose<Plain: View>: View {
    @ViewBuilder var plain: Plain
    @Environment(\.isInJoinedControl) private var joined
    var body: some View {
        if joined { SenkoJoinedGlyph(symbol: "xmark") } else { plain }
    }
}
