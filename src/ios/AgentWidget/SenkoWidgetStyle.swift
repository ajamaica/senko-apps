import SwiftUI
import WidgetKit

/// The widgets' paper, ink and copper (docs/design/senko-visual-style.md). The widget target does not link SenkoStyle,
/// so the values are repeated here, once, for every Home Screen widget.
struct SenkoWidgetPalette {
    let paper: Color
    let ink: Color
    let muted: Color
    let rule: Color
    let ember: Color
    /// Text and glyphs on an `ember` fill.
    let onEmber: Color
    /// The ember tint behind a secondary action.
    let wash: Color

    init(_ scheme: ColorScheme) {
        let dark = scheme == .dark
        paper = Self.hex(dark ? 0x201E1A : 0xF7F3E9)
        ink = Self.hex(dark ? 0xF2EADF : 0x332F27)
        muted = Self.hex(dark ? 0xC0B5A6 : 0x756A59)
        rule = Self.hex(dark ? 0x3F3A32 : 0xDED5C4)
        ember = Self.hex(dark ? 0xFFAB7D : 0xAA421D)
        onEmber = Self.hex(dark ? 0x201E1A : 0xFFF3DC)
        wash = ember.opacity(dark ? 0.16 : 0.10)
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

enum SenkoWidgetMetrics {
    /// Corner of a button, a session card and an artifact preview.
    static let corner: CGFloat = 12
    static let hairline: CGFloat = 1
}

/// Hands the widget's family to its face, so a face is plain SwiftUI and draws the same outside WidgetKit.
struct SenkoWidgetFamilyReader<Face: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let face: (WidgetFamily) -> Face
    var body: some View { face(family) }
}

/// The mark and a name: the top line of a widget that is not about one card.
struct SenkoWidgetHeader: View {
    let title: LocalizedStringKey
    var wordmark = false

    var body: some View {
        HStack(spacing: 7) {
            Image("SenkoMark").resizable().scaledToFit().frame(width: 22, height: 22).widgetAccentable()
            Text(title)
                .font(wordmark ? .system(.headline, design: .rounded, weight: .bold) : .system(.subheadline, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }
}

/// A one-point line in the palette's rule colour.
struct SenkoWidgetRule: View {
    let color: Color
    var vertical = false
    var body: some View {
        Rectangle().fill(color)
            .frame(width: vertical ? SenkoWidgetMetrics.hairline : nil, height: vertical ? nil : SenkoWidgetMetrics.hairline)
            .accessibilityHidden(true)
    }
}
