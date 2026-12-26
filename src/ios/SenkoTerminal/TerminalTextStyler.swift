import UIKit

/// Turns grid lines into attributed text. The ghost's text has the same shape
/// but shows nothing: the grid under it is what is seen.
///
/// Every glyph is snapped to the grid: a kern makes its advance exactly
/// width × cell width, whatever font ends up drawing it (Menlo, a CJK or an
/// emoji fallback). Attribute dictionaries and advances are cached, so a line
/// costs one dictionary lookup per style run and per distinct character.
@MainActor
final class TerminalTextStyler {
    let metrics: TerminalCellMetrics
    let paragraph: NSParagraphStyle
    private let isGhost: Bool
    // style: exception (Markdown and code: transparent terminal text, the Metal grid draws the characters)
    private static let ghostForeground = UIColor.clear

    private struct StyleKey: Hashable {
        var foreground: TerminalColor
        var background: TerminalColor
        var attributes: TerminalAttributes
    }

    /// Past this many entries a cache starts over. Output can name any number
    /// of RGB colors, so the style cache must not grow with it.
    static let cacheLimit = 4096

    private var styleCache: [StyleKey: [NSAttributedString.Key: Any]] = [:]
    /// Natural advance per face (0…3) and character; ASCII in a flat table.
    private var advanceCache: [[Character: CGFloat]] = Array(repeating: [:], count: 4)
    private var asciiAdvance: [[CGFloat]] = Array(repeating: Array(repeating: -1, count: 128), count: 4)

    init(metrics: TerminalCellMetrics = .shared, ghost: Bool = false) {
        self.metrics = metrics
        isGhost = ghost
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = metrics.cellHeight
        style.maximumLineHeight = metrics.cellHeight
        style.lineBreakMode = .byClipping
        style.lineSpacing = 0
        style.paragraphSpacing = 0
        paragraph = style
    }

    /// Attributes for the newline between lines.
    var separatorAttributes: [NSAttributedString.Key: Any] {
        [.font: metrics.regular, .paragraphStyle: paragraph,
         .foregroundColor: isGhost ? Self.ghostForeground : TerminalPalette.defaultForeground]
    }

    /// The visible text of one line: trailers skipped, blanks as spaces.
    static func text(of line: [TerminalCell]) -> String {
        var out = ""
        out.reserveCapacity(line.count)
        for cell in line where !cell.isWideTrailer { out.append(cell.character) }
        return out
    }

    /// Appends `lines`, joined by newlines, to `out`. With `leadingNewline`
    /// a separator is written first. Returns each line's UTF-16 length.
    @discardableResult
    func append<Lines: Sequence>(_ lines: Lines, leadingNewline: Bool,
                                 to out: NSMutableAttributedString) -> [Int] where Lines.Element == [TerminalCell] {
        var text = ""
        var runs: [(range: NSRange, key: StyleKey, kern: CGFloat)] = []
        var lengths: [Int] = []
        var location = 0
        var first = true

        for line in lines {
            if !first || leadingNewline {
                text.append("\n")
                location += 1
            }
            first = false
            let lineStart = location
            for cell in line where !cell.isWideTrailer {
                // Only the face shows in ghost text, so colour changes don't split its runs.
                let key = isGhost
                    ? StyleKey(foreground: .default, background: .default,
                               attributes: cell.attributes.intersection([.bold, .italic]))
                    : StyleKey(foreground: cell.foreground, background: cell.background, attributes: cell.attributes)
                let face = Self.faceIndex(cell.attributes)
                let kern = kernFor(cell.character, face: face, width: Int(cell.width))
                let length = cell.character.utf16.count
                text.append(cell.character)
                if let last = runs.last, last.key == key, last.kern == kern,
                   last.range.location + last.range.length == location {
                    runs[runs.count - 1].range.length += length
                } else {
                    runs.append((NSRange(location: location, length: length), key, kern))
                }
                location += length
            }
            lengths.append(location - lineStart)
        }

        let start = out.length
        out.append(NSAttributedString(string: text, attributes: separatorAttributes))
        for run in runs {
            var attributes = attributes(for: run.key)
            attributes[.kern] = run.kern
            out.setAttributes(attributes, range: NSRange(location: start + run.range.location, length: run.range.length))
        }
        return lengths
    }

    // MARK: Styles

    var cachedStyleCount: Int { styleCache.count }

    private static func faceIndex(_ attributes: TerminalAttributes) -> Int {
        (attributes.contains(.bold) ? 1 : 0) | (attributes.contains(.italic) ? 2 : 0)
    }

    /// §6.2 order: fg (bold brightens 0–7), bg, inverse swaps, hidden sets
    /// fg = bg, dim halves fg alpha. The background is painted only when it
    /// differs from the default, so the selection highlight stays visible.
    private func attributes(for key: StyleKey) -> [NSAttributedString.Key: Any] {
        if let cached = styleCache[key] { return cached }
        let attrs = key.attributes
        var fg = TerminalPalette.resolve(key.foreground, isForeground: true, bold: attrs.contains(.bold))
        var bg = TerminalPalette.resolve(key.background, isForeground: false)
        if attrs.contains(.inverse) { swap(&fg, &bg) }
        if attrs.contains(.hidden) { fg = bg }
        if attrs.contains(.dim) {
            var alpha: CGFloat = 1
            fg.getRed(nil, green: nil, blue: nil, alpha: &alpha)
            fg = fg.withAlphaComponent(alpha / 2)
        }
        var out: [NSAttributedString.Key: Any] = [
            .font: metrics.font(bold: attrs.contains(.bold), italic: attrs.contains(.italic)),
            .foregroundColor: isGhost ? Self.ghostForeground : fg,
            .paragraphStyle: paragraph,
        ]
        if !bg.isEqual(TerminalPalette.defaultBackground) { out[.backgroundColor] = bg }
        if attrs.contains(.underline) {
            out[.underlineStyle] = NSUnderlineStyle.single.rawValue
            out[.underlineColor] = fg
        }
        if attrs.contains(.strikethrough) {
            out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            out[.strikethroughColor] = fg
        }
        if styleCache.count >= Self.cacheLimit { styleCache.removeAll(keepingCapacity: true) }
        styleCache[key] = out
        return out
    }

    // MARK: Grid snapping

    private func kernFor(_ character: Character, face: Int, width: Int) -> CGFloat {
        let target = CGFloat(max(width, 1)) * metrics.cellWidth
        return target - advance(of: character, face: face)
    }

    private func advance(of character: Character, face: Int) -> CGFloat {
        if let ascii = character.asciiValue {
            let cached = asciiAdvance[face][Int(ascii)]
            if cached >= 0 { return cached }
            let measured = measure(character, face: face)
            asciiAdvance[face][Int(ascii)] = measured
            return measured
        }
        if let cached = advanceCache[face][character] { return cached }
        let advance = measure(character, face: face)
        // Bounded: a stream of distinct characters (a CJK novel, binary noise)
        // must not grow the cache forever.
        if advanceCache[face].count >= Self.cacheLimit { advanceCache[face].removeAll(keepingCapacity: true) }
        advanceCache[face][character] = advance
        return advance
    }

    private func measure(_ character: Character, face: Int) -> CGFloat {
        let font = metrics.font(bold: face & 1 != 0, italic: face & 2 != 0)
        let width = NSAttributedString(string: String(character), attributes: [.font: font]).size().width
        return width.isFinite ? max(0, width) : 0
    }
}
