import SwiftUI

/// A row's leading glyph in a fixed column, so every row's title starts at the same x. The glyph takes a fixed
/// `SenkoIconSize` token and the column a `SenkoGlyphColumn` (the Settings column, 28, by default); neither grows with
/// Dynamic Type. Colour
/// and accessibility are the caller's (`.foregroundStyle`, `.accessibilityHidden(true)` for a decorative glyph).
struct SenkoRowGlyph<Glyph: View>: View {
    private let width: SenkoGlyphColumn
    private let square: Bool
    private let glyph: Glyph

    /// - Parameters:
    ///   - width: the column width.
    ///   - square: draw the column as a square (height equals width).
    init(width: SenkoGlyphColumn = .settings, square: Bool = false, @ViewBuilder glyph: () -> Glyph) {
        self.width = width
        self.square = square
        self.glyph = glyph()
    }

    var body: some View {
        glyph.frame(width: width.points, height: square ? width.points : nil)
    }
}

extension SenkoRowGlyph where Glyph == SenkoRowSymbol {
    /// A system symbol at an icon-size token as the row glyph.
    init(_ systemName: String, size: CGFloat = SenkoIconSize.control, weight: Font.Weight = .regular,
         width: SenkoGlyphColumn = .settings, square: Bool = false) {
        self.init(width: width, square: square) { SenkoRowSymbol(systemName: systemName, size: size, weight: weight) }
    }
}

/// The system symbol `SenkoRowGlyph(_:size:)` draws.
struct SenkoRowSymbol: View {
    let systemName: String
    let size: CGFloat
    let weight: Font.Weight

    var body: some View {
        Image(systemName: systemName).senkoIcon(size, weight: weight)
    }
}

/// A row glyph's column width: an icon token, the Settings column or a circle control's diameter. App code names one;
/// it never passes a number.
struct SenkoGlyphColumn: Equatable {
    let points: CGFloat

    private init(_ points: CGFloat) { self.points = points }

    static let small = Self(SenkoIconSize.small)
    static let inline = Self(SenkoIconSize.inline)
    static let control = Self(SenkoIconSize.control)
    static let large = Self(SenkoIconSize.large)
    static let display = Self(SenkoIconSize.display)
    static let hero = Self(SenkoIconSize.hero)
    /// 28: the Settings rows' column, the default.
    static let settings = Self(28)
    /// A circle control's diameter (`SenkoControl.Circle.diameter`, 40): a round glyph tile in a row.
    static let circle = Self(SenkoControl.Circle.diameter)
}
