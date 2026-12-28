import SwiftUI

/// The two ways one glyph takes another's place.
enum SenkoGlyphSwapStyle {
    /// An outline and filled pair: the filled glyph fades in and grows.
    case toggle
    /// Two different actions, such as Send and Stop: the old glyph turns and shrinks as the new one grows.
    case replace
}

/// How one of the two stacked glyphs looks.
struct SenkoGlyphLayer: Equatable {
    var opacity: Double
    var scale: CGFloat
    var degrees: Double
}

extension SenkoGlyphSwapStyle {
    /// The size a glyph shrinks to and grows from when replaced.
    private static let replaceScale: CGFloat = 0.5
    /// How far the replaced "off" glyph turns.
    private static let replaceDegrees: Double = 90

    /// Both glyphs' resting looks for a state. Reduce Motion leaves only the opacity to differ.
    func layers(isOn: Bool, reduceMotion: Bool) -> (off: SenkoGlyphLayer, on: SenkoGlyphLayer) {
        let shown = SenkoGlyphLayer(opacity: 1, scale: 1, degrees: 0)
        var hiddenOff = SenkoGlyphLayer(opacity: 0, scale: 1, degrees: 0)
        var hiddenOn = hiddenOff
        if !reduceMotion {
            switch self {
            case .toggle:
                hiddenOn.scale = SenkoMotion.swapScale
            case .replace:
                hiddenOff.scale = Self.replaceScale
                hiddenOff.degrees = Self.replaceDegrees
                hiddenOn.scale = Self.replaceScale
            }
        }
        return isOn ? (hiddenOff, shown) : (shown, hiddenOn)
    }

    fileprivate var fade: SenkoMotion.Token {
        switch self {
        case .toggle: .quick
        case .replace: .standard
        }
    }
}

#if DEBUG
/// Set by any view that draws a glyph swap, for tests (a resting render looks the same without it).
struct SenkoGlyphSwapKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
#endif

/// Swaps one glyph for another in place. Both stay stacked, so a swap interrupted by the next one reverses from
/// wherever it is. The hidden glyph is hidden from accessibility; the caller's control names the state.
struct SenkoGlyphSwap<Off: View, On: View>: View {
    @Environment(\.senkoReduceMotion) private var reduceMotion
    private let isOn: Bool
    private let style: SenkoGlyphSwapStyle
    private let off: Off
    private let on: On

    init(isOn: Bool, style: SenkoGlyphSwapStyle = .toggle,
         @ViewBuilder off: () -> Off, @ViewBuilder on: () -> On) {
        self.isOn = isOn
        self.style = style
        self.off = off()
        self.on = on()
    }

    var body: some View {
        let layers = style.layers(isOn: isOn, reduceMotion: reduceMotion)
        ZStack {
            layer(off, layers.off).accessibilityHidden(isOn)
            layer(on, layers.on).accessibilityHidden(!isOn)
        }
        #if DEBUG
        .transformPreference(SenkoGlyphSwapKey.self) { $0 = true }
        #endif
    }

    private func layer(_ glyph: some View, _ look: SenkoGlyphLayer) -> some View {
        glyph
            // A plain fade, so it stays under Reduce Motion as the cross-fade.
            .animation(.senko(style.fade)) { $0.opacity(look.opacity) }
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion)) {
                $0.scaleEffect(look.scale).rotationEffect(.degrees(look.degrees))
            }
    }
}
