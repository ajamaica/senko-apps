import Foundation

/// The grid's colours in light and dark mode (R2 ruling, the same on Android). Light mode draws the
/// file as it is, on white. Dark mode draws cells without a fill on Senko's dark surface:
/// - automatic text is the dark theme's ink (light), and explicit black text is too;
/// - other explicit text keeps its hue and is lightened (HSL lightness) to 3:1 contrast;
/// - automatic and black borders are the ink at reduced alpha; coloured ones are lightened alike;
/// - an explicit fill, and the text and borders on or beside it, stay exactly as in the file.
/// Pure: the caller passes the theme's surface, ink and line (resolved from `SenkoColor`).
struct SheetPalette: Equatable {
    static let black = SheetColor(rgb: 0x000000)
    static let white = SheetColor(rgb: 0xFFFFFF)
    /// The light grid's gridlines.
    static let lightLine = SheetColor(rgb: 0xE1DDD6)
    /// Least contrast of lightened text and borders against the dark surface.
    static let minContrast = 3.0
    /// The alpha of automatic and black borders in dark mode.
    static let borderAlpha = 0.6

    static let light = SheetPalette(dark: false, surface: white, ink: black, line: lightLine)

    let dark: Bool
    /// Behind cells without a fill.
    let surface: SheetColor
    /// Automatic text on cells without a fill.
    let ink: SheetColor
    /// Gridlines.
    let line: SheetColor

    /// A cell's text colour. `explicit` is the number format's or the font's colour (nil: automatic).
    func text(_ explicit: SheetColor?, onFill: Bool) -> SheetColor {
        guard dark, !onFill else { return explicit ?? Self.black }
        guard let explicit, explicit != Self.black else { return ink }
        return lifted(explicit)
    }

    /// A border's colour and alpha. `besideFill`: the cell or its neighbour across this edge has a fill.
    func border(_ color: SheetColor?, besideFill: Bool) -> (color: SheetColor, alpha: Double) {
        guard dark, !besideFill else { return (color ?? Self.black, 1) }
        guard let color, color != Self.black else { return (ink, Self.borderAlpha) }
        return (lifted(color), 1)
    }

    /// `color`, or the same hue with its lightness raised until it has 3:1 contrast on the surface.
    /// Memoized per surface and colour (a file uses few colours; drawing asks per cell).
    func lifted(_ color: SheetColor) -> SheetColor {
        let key = UInt64(surface.rgb) << 32 | UInt64(color.rgb)
        if let known = Self.memo.value(key) { return known }
        let result = computeLifted(color)
        Self.memo.store(result, for: key)
        return result
    }

    private func computeLifted(_ color: SheetColor) -> SheetColor {
        guard Self.contrast(color, surface) < Self.minContrast else { return color }
        var (h, s, l) = Self.hsl(color)
        while l < 1 {
            l = min(1, l + 0.01)
            let candidate = Self.rgb(h, s, l)
            if Self.contrast(candidate, surface) >= Self.minContrast { return candidate }
        }
        return Self.white
    }

    /// A bounded, thread-safe memo of `lifted` (cleared when it reaches `limit`).
    final class Memo: @unchecked Sendable {
        static let limit = 512
        private var values: [UInt64: SheetColor] = [:]
        private let lock = NSLock()
        func value(_ key: UInt64) -> SheetColor? { lock.withLock { values[key] } }
        func store(_ value: SheetColor, for key: UInt64) {
            lock.withLock {
                if values.count >= Self.limit { values.removeAll(keepingCapacity: true) }
                values[key] = value
            }
        }
        var count: Int { lock.withLock { values.count } }
    }

    static let memo = Memo()

    // MARK: Colour maths (WCAG 2 luminance and contrast; HSL)

    static func luminance(_ c: SheetColor) -> Double {
        func channel(_ v: UInt8) -> Double {
            let x = Double(v) / 255
            return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.red) + 0.7152 * channel(c.green) + 0.0722 * channel(c.blue)
    }

    static func contrast(_ a: SheetColor, _ b: SheetColor) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func hsl(_ c: SheetColor) -> (Double, Double, Double) {
        let r = Double(c.red) / 255, g = Double(c.green) / 255, b = Double(c.blue) / 255
        let high = max(r, g, b), low = min(r, g, b)
        let l = (high + low) / 2
        guard high != low else { return (0, 0, l) }
        let d = high - low
        let s = l > 0.5 ? d / (2 - high - low) : d / (high + low)
        var h: Double
        switch high {
        case r: h = (g - b) / d + (g < b ? 6 : 0)
        case g: h = (b - r) / d + 2
        default: h = (r - g) / d + 4
        }
        h /= 6
        return (h, s, l)
    }

    static func rgb(_ h: Double, _ s: Double, _ l: Double) -> SheetColor {
        func hue(_ p: Double, _ q: Double, _ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        let (r, g, b): (Double, Double, Double)
        if s == 0 {
            (r, g, b) = (l, l, l)
        } else {
            let q = l < 0.5 ? l * (1 + s) : l + s - l * s
            let p = 2 * l - q
            (r, g, b) = (hue(p, q, h + 1 / 3), hue(p, q, h), hue(p, q, h - 1 / 3))
        }
        func byte(_ v: Double) -> UInt32 { UInt32((min(1, max(0, v)) * 255).rounded()) }
        return SheetColor(rgb: byte(r) << 16 | byte(g) << 8 | byte(b))
    }
}
