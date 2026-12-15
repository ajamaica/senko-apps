import UIKit

/// The terminal font faces and the fixed size of one grid cell.
///
/// Menlo 12 pt with its bold, italic and bold-italic faces; a missing face
/// falls back to the system monospaced font at the matching weight. The cell
/// is the ceiling of the `M` advance wide and the ceiling of the line height
/// tall, so every cell edge lands on a whole point.
final class TerminalCellMetrics: @unchecked Sendable {
    static let fontName = "Menlo"
    static let fontSize: CGFloat = 12
    static let shared = TerminalCellMetrics(size: fontSize)

    let regular: UIFont
    let bold: UIFont
    let italic: UIFont
    let boldItalic: UIFont
    let cellWidth: CGFloat
    let cellHeight: CGFloat

    init(size: CGFloat) {
        regular = UIFont(name: "\(Self.fontName)-Regular", size: size)
            // style: exception (Markdown and code: the terminal grid font when the bundled monospace face is missing)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        bold = UIFont(name: "\(Self.fontName)-Bold", size: size)
            // style: exception (Markdown and code: the terminal grid font when the bundled monospace face is missing)
            ?? .monospacedSystemFont(ofSize: size, weight: .bold)
        italic = UIFont(name: "\(Self.fontName)-Italic", size: size)
            ?? Self.italicSystemMonospaced(size: size, weight: .regular)
        boldItalic = UIFont(name: "\(Self.fontName)-BoldItalic", size: size)
            ?? Self.italicSystemMonospaced(size: size, weight: .bold)
        let advance = ("M" as NSString).size(withAttributes: [.font: regular]).width
        cellWidth = max(1, advance.rounded(.up))
        cellHeight = max(1, (regular.ascender - regular.descender + regular.leading).rounded(.up))
    }

    func font(bold isBold: Bool, italic isItalic: Bool) -> UIFont {
        switch (isBold, isItalic) {
        case (false, false): regular
        case (true, false): bold
        case (false, true): italic
        case (true, true): boldItalic
        }
    }

    /// Grid size that fits `size` (≥ 1 × 1).
    func gridSize(fitting size: CGSize) -> (cols: Int, rows: Int) {
        func cells(_ length: CGFloat, _ cell: CGFloat) -> Int {
            guard length.isFinite, length > 0 else { return 1 }
            return max(1, Int(min((length / cell).rounded(.down), 100_000)))
        }
        return (cells(size.width, cellWidth), cells(size.height, cellHeight))
    }

    private static func italicSystemMonospaced(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        // style: exception (Markdown and code: the terminal grid italic fallback face)
        let base = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(
            base.fontDescriptor.symbolicTraits.union(.traitItalic)) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}
