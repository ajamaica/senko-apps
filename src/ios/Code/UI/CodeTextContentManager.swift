import UIKit

/// The document TextKit 2 lays out: one `NSTextParagraph` per engine line, built on demand from `CodeLineCache` with
/// the syntax palette's colours, so only the lines being laid out (what is visible, plus a page each way that the cache
/// keeps) exist as text. Locations are `CodeTextLocation(line, col)`; each paragraph ends in a line break, so the
/// document ends at `(lineCount, 0)`. IME marked text is spliced into its line here, underlined, and never sent to the
/// engine. A line longer than `maxDrawnColumns` (only files over the engine's 64 KiB line limit, which open read-only)
/// is drawn cut short with `longLineMarker`. Edits never come through TextKit: the engine changes the text and
/// `reload` tells the layout manager.
final class CodeTextContentManager: NSTextContentManager {
    /// How much of a very long line is drawn, in UTF-16 units.
    static let maxDrawnColumns = 10_000
    /// What follows a line cut short: one localized phrase, set off from the cut text by two spaces.
    static var longLineMarker: String { "  " + AppLocalized("… line too long") }

    var cache: CodeLineCache? { didSet { reload() } }
    let palette: CodeSyntaxPalette
    var font: UIFont { didSet { paragraphStyle = makeParagraphStyle(); reload() } }
    /// The scope names spans index (the session's).
    var scopes: () -> [String] = { [] }

    /// Marked (IME) text drawn at `pos`, not in the engine.
    private(set) var marked: (pos: CodePos, text: String)?

    private var paragraphs: [Int: NSTextParagraph] = [:]
    private var laidOutLineCount = 1

    init(palette: CodeSyntaxPalette = .shared, font: UIFont) {
        self.palette = palette
        self.font = font
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("not used from a coder") }

    var lineCount: Int { Int(cache?.lineCount ?? 1) }

    // MARK: Lines as drawn

    /// The engine's text of `line` (no line break), "" when it isn't there.
    func engineText(_ line: Int) -> String {
        guard line >= 0, let text = cache?.line(UInt32(line))?.text else { return "" }
        return text
    }

    /// The text drawn for `line`: the engine's, cut short past `maxDrawnColumns`, with marked text spliced in.
    func displayedText(_ line: Int) -> String {
        var text = Self.drawn(styledLine(line))
        if let marked, Int(marked.pos.line) == line {
            let utf16 = Array(text.utf16)
            let col = min(Int(marked.pos.col), utf16.count)
            text = String(decoding: utf16[..<col], as: UTF16.self) + marked.text
                + String(decoding: utf16[col...], as: UTF16.self)
        }
        return text
    }

    /// The drawn length of `line` in UTF-16 units, without the line break.
    func displayedLength(_ line: Int) -> Int { displayedText(line).utf16.count }

    /// Whether `line` is drawn cut short.
    func isCut(_ line: Int) -> Bool { styledLine(line).map(Self.cut) ?? false }

    private func styledLine(_ line: Int) -> CodeStyledLine? {
        line >= 0 ? cache?.line(UInt32(line)) : nil
    }

    /// The engine cut the line at `SE_LINES`' `maxCols` (`CodeSession.maxDrawnColumns`), or it is longer than that.
    private static func cut(_ line: CodeStyledLine) -> Bool {
        line.isCut || line.text.utf16.count > maxDrawnColumns
    }

    /// A line as drawn: cut with `longLineMarker` when the engine cut it (or it is longer than `maxDrawnColumns`).
    static func drawn(_ line: CodeStyledLine?) -> String {
        guard let line else { return "" }
        if line.isCut, line.text.utf16.count <= maxDrawnColumns { return line.text + longLineMarker }
        return drawn(line.text)
    }

    static func drawn(_ text: String) -> String {
        let utf16 = text.utf16
        guard utf16.count > maxDrawnColumns else { return text }
        var cut = maxDrawnColumns
        // Never split a surrogate pair.
        if UTF16.isLeadSurrogate(utf16[utf16.index(utf16.startIndex, offsetBy: cut - 1)]) { cut -= 1 }
        return String(decoding: Array(utf16.prefix(cut)), as: UTF16.self) + longLineMarker
    }

    // MARK: Marked text

    func setMarked(_ text: String?, at pos: CodePos) {
        let before = marked
        marked = text.map { (pos, $0) }
        if before?.pos.line != marked?.pos.line, let line = before?.pos.line { paragraphs[Int(line)] = nil }
        if let line = marked?.pos.line { paragraphs[Int(line)] = nil }
        reload()
    }

    // MARK: Changes

    /// Drops every built paragraph and tells the layout managers the whole document was replaced: lines are addressed
    /// by number, so a change moves every later location.
    func reload() {
        paragraphs = [:]
        let old = NSTextRange(location: CodeTextLocation(line: 0, col: 0),
                              end: CodeTextLocation(line: laidOutLineCount, col: 0)) ?? documentRange
        laidOutLineCount = lineCount
        performEditingTransaction {
            recordEditAction(in: old, newTextRange: documentRange)
        }
    }

    // MARK: NSTextContentManager

    override var documentRange: NSTextRange {
        NSTextRange(location: CodeTextLocation(line: 0, col: 0), end: CodeTextLocation(line: lineCount, col: 0))!
    }

    override func enumerateTextElements(from textLocation: (any NSTextLocation)?,
                                        options: NSTextContentManager.EnumerationOptions = [],
                                        using block: (NSTextElement) -> Bool) -> (any NSTextLocation)? {
        let count = lineCount
        let reverse = options.contains(.reverse)
        var line: Int
        if let location = textLocation as? CodeTextLocation {
            line = reverse ? (location.col > 0 ? location.line : location.line - 1) : location.line
        } else {
            line = reverse ? count - 1 : 0
        }
        line = min(line, count - (reverse ? 1 : 0))
        var last: (any NSTextLocation)?
        while line >= 0, line < count {
            let element = paragraph(line)
            last = reverse ? element.elementRange?.location : element.elementRange?.endLocation
            guard block(element) else { break }
            line += reverse ? -1 : 1
        }
        return last
    }

    override func replaceContents(in range: NSTextRange, with textElements: [NSTextElement]?) {
        // The engine owns the text; TextKit never edits it.
    }

    /// Offsets in UTF-16 units (paragraph strings are indexed that way); the document's end, (lineCount, 0), is one
    /// more line of length 0.
    private var offsets: CodeOffsets {
        let count = lineCount
        return .utf16(lines: count + 1, length: { $0 < count ? self.displayedLength($0) : 0 })
    }

    override func location(_ location: any NSTextLocation, offsetBy offset: Int) -> (any NSTextLocation)? {
        guard let start = location as? CodeTextLocation else { return nil }
        let found = offsets.position(from: (start.line, start.col), offset: offset)
        return CodeTextLocation(line: found.line, col: found.col)
    }

    override func offset(from: any NSTextLocation, to: any NSTextLocation) -> Int {
        guard let a = from as? CodeTextLocation, let b = to as? CodeTextLocation else { return 0 }
        return offsets.offset(from: (a.line, a.col), to: (b.line, b.col))
    }

    // MARK: Paragraphs

    /// The paragraph for `line`, built once until the next change.
    func paragraph(_ line: Int) -> NSTextParagraph {
        if let built = paragraphs[line] { return built }
        if paragraphs.count > 2_000 { paragraphs = [:] }
        let paragraph = NSTextParagraph(attributedString: attributed(line))
        paragraph.textContentManager = self
        paragraph.elementRange = NSTextRange(location: CodeTextLocation(line: line, col: 0),
                                             end: CodeTextLocation(line: line + 1, col: 0))
        paragraphs[line] = paragraph
        return paragraph
    }

    private lazy var paragraphStyle: NSParagraphStyle = makeParagraphStyle()

    private func makeParagraphStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        // Code reads left to right whatever its strings hold; lines never wrap.
        style.baseWritingDirection = .leftToRight
        style.alignment = .left
        style.lineBreakMode = .byClipping
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        style.defaultTabInterval = space * 4
        style.tabStops = []
        return style
    }

    private func attributed(_ line: Int) -> NSAttributedString {
        let engine = cache?.line(UInt32(line))
        let shown = Self.drawn(engine)
        let text = NSMutableAttributedString(string: shown + "\n", attributes: [
            .font: font, .foregroundColor: palette.text, .paragraphStyle: paragraphStyle,
        ])
        let names = scopes()
        let cut = engine.map(Self.cut) ?? false
        let drawnEnd = shown.utf16.count - (cut ? Self.longLineMarker.utf16.count : 0)
        for span in engine?.spans ?? [] {
            let start = Int(span.start), end = min(Int(span.end), drawnEnd)
            guard start < end, Int(span.scope) < names.count else { continue }
            text.addAttribute(.foregroundColor, value: palette.color(for: names[Int(span.scope)]),
                              range: NSRange(location: start, length: end - start))
        }
        if cut {
            text.addAttribute(.foregroundColor, value: palette.gutter,
                              range: NSRange(location: drawnEnd, length: shown.utf16.count - drawnEnd))
        }
        if let marked, Int(marked.pos.line) == line {
            let col = min(Int(marked.pos.col), shown.utf16.count)
            let insert = NSAttributedString(string: marked.text, attributes: [
                .font: font, .foregroundColor: palette.text, .paragraphStyle: paragraphStyle,
                .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: palette.caret,
            ])
            text.insert(insert, at: col)
        }
        return text
    }
}
