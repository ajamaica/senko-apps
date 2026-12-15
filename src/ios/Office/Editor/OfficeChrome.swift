import UIKit

/// The Docs editor's chrome around the WordCraft page (bars, ribbon, sheets, fields, the Draft card's
/// preview): its colours, the built-in look of the gallery styles, and the fonts and colours the format
/// controls show. WordCraft draws the page itself; nothing here reads or draws the document.
/// Android mirror: office/editor/OfficeChromeColors.kt.
@MainActor
enum OfficeChrome {
    /// Word's point sizes read small on a phone.
    nonisolated static let scale: CGFloat = 1.35
    /// A paragraph style's default text colour (the styles gallery's samples): document content.
    // style: exception (Document and canvas content: a paragraph style's default text colour as WordCraft draws it)
    nonisolated static let ink = UIColor.black

    // The chrome, on Style 1.0 colour roles (they follow the system appearance; WordCraft draws the page dark).
    static let chromeBar = UIColor(SenkoColor.surface)
    /// How much of the chrome colour the bars over the page lay on their blur (OfficeEditorView's chromeBarMaterial).
    static let barOverPageOpacity: CGFloat = 0.75
    static let chromeInk = UIColor(SenkoColor.ink)
    static let chromeField = UIColor(SenkoColor.raised)
    static let chromeTile = UIColor(SenkoColor.raised)
    static let chromeSurround = UIColor(SenkoColor.paper)
    static let chromeSecondary = UIColor(SenkoColor.secondary)
    static let chromeSwatch = UIColor(SenkoColor.line)

    /// A document colour shown in the chrome (the styles gallery's samples): as it is in light mode; in dark
    /// mode with its lightness inverted and its hue kept, as WordCraft draws a dark page (`view.darkMode`).
    static func chromeSample(_ color: UIColor) -> UIColor {
        UIColor { traits in
            guard traits.userInterfaceStyle == .dark else { return color }
            var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            let high = max(r, g, b), low = min(r, g, b)
            let lightness = (high + low) / 2
            // Lightness 1 − L with the hue kept: every channel moves by the same amount (an approximation of HSL).
            let shift = (1 - lightness) - lightness
            // style: exception (Document and canvas content: a document colour inverted as WordCraft draws a dark page)
            return UIColor(red: min(1, max(0, r + shift)), green: min(1, max(0, g + shift)), blue: min(1, max(0, b + shift)), alpha: a)
        }
    }

    struct Look: Equatable {
        var points: CGFloat = 11
        var bold = false
        var italic = false
        var color: UIColor = OfficeChrome.ink
        var spaceBefore: CGFloat = 0
        var spaceAfter: CGFloat = 6
        /// The heading level, for Heading1–Heading3.
        var headingLevel: Int?
    }

    /// The built-in look of a paragraph style: the Styles gallery's samples and the Draft card's preview.
    static func look(for style: String?) -> Look {
        switch style {
        // style: exception (Document and canvas content: the Title style's colour in the document)
        case "Title": Look(points: 26, color: UIColor(red: 0.05, green: 0.10, blue: 0.20, alpha: 1), spaceAfter: 8)
        // style: exception (Document and canvas content: the Subtitle style's colour in the document)
        case "Subtitle": Look(points: 15, color: UIColor(white: 0.35, alpha: 1), spaceAfter: 8)
        // style: exception (Document and canvas content: the Heading 1 style's colour in the document)
        case "Heading1": Look(points: 20, bold: true, color: UIColor(red: 0.06, green: 0.28, blue: 0.38, alpha: 1),
                              spaceBefore: 12, spaceAfter: 4, headingLevel: 1)
        // style: exception (Document and canvas content: the Heading 2 style's colour in the document)
        case "Heading2": Look(points: 16, bold: true, color: UIColor(red: 0.06, green: 0.28, blue: 0.38, alpha: 1),
                              spaceBefore: 10, spaceAfter: 4, headingLevel: 2)
        case "Heading3": Look(points: 14, bold: true, spaceBefore: 8, spaceAfter: 4, headingLevel: 3)
        // style: exception (Document and canvas content: the Quote style's colour in the document)
        case "Quote": Look(italic: true, color: UIColor(white: 0.25, alpha: 1))
        default: Look()
        }
    }

    static func font(family: String?, points: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        // style: exception (Document and canvas content: a document run's font at its own point size)
        var descriptor = UIFont.systemFont(ofSize: points).fontDescriptor
        if let family, let named = UIFont(name: family, size: points) ?? UIFont.familyNames
            .first(where: { $0.caseInsensitiveCompare(family) == .orderedSame })
            .flatMap({ UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: $0]), size: points) }) {
            descriptor = named.fontDescriptor
        }
        var traits = descriptor.symbolicTraits
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        descriptor = descriptor.withSymbolicTraits(traits) ?? descriptor
        return UIFont(descriptor: descriptor, size: points)
    }

    /// "FF0000" → red; "auto" and malformed values → nil (the style's color).
    static func color(hex: String) -> UIColor? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        // style: exception (Document and canvas content: a document's own run colour from its hex value)
        return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Word's named highlight colours, as the Highlight menu offers them: document content, written as the hex
    /// values a document stores and read through `color(hex:)`.
    static let highlights: [String: UIColor] = [
        "yellow": "FFFF00", "green": "00FF00", "cyan": "00FFFF", "magenta": "FF00FF", "blue": "0000FF", "red": "FF0000",
        "darkBlue": "00008C", "darkCyan": "008C8C", "darkGreen": "008000", "darkMagenta": "800080", "darkRed": "8C0000",
        "darkYellow": "808000", "darkGray": "808080", "lightGray": "BFBFBF", "black": "000000", "white": "FFFFFF",
    ].compactMapValues { color(hex: $0) }

    static func highlight(named name: String) -> UIColor? { highlights[name] }

    /// A picture inserted from the Insert tab is at most this wide (6.5 inches, a letter page's text
    /// column), in points, and never wider than its pixels at 96 dpi.
    static let maxPictureWidth: Double = 468

    /// The width a new picture takes, in points: its pixels at 96 dpi, fitted to `maxPictureWidth`.
    nonisolated static func pictureWidth(pixelWidth: Int) -> Double {
        min(maxPictureWidth, Double(max(1, pixelWidth)) * 0.75)
    }
}
