import CoreText
import UIKit

/// A viewport style resolved for drawing: colours as UIColors, the font's traits, the alignment
/// with its defaults (left and bottom, set by the cell's kind already).
final class SheetDrawStyle {
    static let plain = SheetDrawStyle(nil)

    let fontFamily: String?
    let fontSize: Double?
    let bold: Bool
    let italic: Bool
    let underline: SheetStyle.Font.Underline?
    let strike: Bool
    let fontColor: UIColor?
    let fill: UIColor?
    let fontRGB: SheetColor?
    let fillRGB: SheetColor?
    let borders: SheetStyle.Borders?
    let horizontal: SheetStyle.Alignment.Horizontal?
    let vertical: SheetStyle.Alignment.Vertical?
    let wrap: Bool
    let indent: Int
    let rotation: Int
    let stacked: Bool
    let shrink: Bool

    init(_ style: SheetStyle?) {
        let font = style?.font
        fontFamily = font?.family
        fontSize = font?.size
        bold = font?.bold ?? false
        italic = font?.italic ?? false
        underline = font?.underline
        strike = font?.strike ?? false
        fontColor = font?.color.map(UIColor.init(sheet:))
        fill = style?.fill.map(UIColor.init(sheet:))
        fontRGB = font?.color
        fillRGB = style?.fill
        borders = style?.borders
        let align = style?.align
        horizontal = align?.horizontal
        vertical = align?.vertical
        wrap = align?.wrap ?? false
        indent = align?.indent ?? 0
        rotation = align?.rotation ?? 0
        stacked = align?.stacked ?? false
        shrink = align?.shrink ?? false
    }

    /// Text that stays inside its cell (or its merge) rather than spilling into empty neighbours.
    var staysInCell: Bool {
        wrap || shrink || rotation != 0 || stacked || horizontal == .fill || horizontal == .justify || horizontal == .distributed
    }
}

extension UIColor {
    convenience init(sheet color: SheetColor) {
        self.init(red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1)
    }
}

/// What a tile draws with: the sheet's geometry at the current zoom and its cells.
@MainActor
struct SheetRenderInput {
    var rows: SheetAxis
    var cols: SheetAxis
    var zoom: Double
    var showGridlines: Bool
    var rightToLeft: Bool
    var defaultFont: SheetLayout.Font
    var cache: SheetCellCache
    var selection: SheetCell
    /// The selected rectangle (whole merges inside it).
    var selectionRange: SheetRange
    /// What was cut or copied (the marching ants).
    var copyMarker: SheetRange? = nil
    /// The fill handle's target while it drags.
    var fillPreview: SheetRange? = nil
    /// Fill mode: the bottom-right handle is the fill handle.
    var filling = false
    /// Light (the file as it is, on white) or dark (`SheetPalette`).
    var palette: SheetPalette = .light
}

/// Draws a sheet's cells and headers with Core Graphics, in sheet coordinates (points × zoom
/// from the sheet's top-left), so a tile only translates to its place.
@MainActor
enum SheetRenderer {
    // style: exception (Document and canvas content: a cell's default text colour as the workbook draws it)
    static let ink = UIColor.black
    /// Points of padding at each side of a cell's text, at 100%.
    static let padding = 2.5
    /// How far a cell's text may spill, in columns, each way.
    static let spill = 12

    // MARK: Cells

    /// Draws the cells meeting `rect`. `rowLimit` and `colLimit` are the pane's lines: text and
    /// merges never reach across a frozen split.
    static func drawCells(in rect: CGRect, _ input: SheetRenderInput, rowLimit: Range<Int>, colLimit: Range<Int>, context: CGContext) {
        let z = input.zoom
        let rows = input.rows.span(from: rect.minY / z, to: rect.maxY / z)
        let cols = input.cols.span(from: rect.minX / z, to: rect.maxX / z)
        let paper = UIColor(sheet: input.palette.surface)
        context.setFillColor(paper.cgColor)
        context.fill(rect)
        guard !rows.isEmpty, !cols.isEmpty else { return }
        let rowSpan = SheetSpan(first: max(rows.first, rowLimit.lowerBound), last: min(rows.last, rowLimit.upperBound - 1))
        let colSpan = SheetSpan(first: max(cols.first, colLimit.lowerBound), last: min(cols.last, colLimit.upperBound - 1))
        guard !rowSpan.isEmpty, !colSpan.isEmpty else { return }
        let cache = input.cache
        let merges = cache.merges(rows: rowSpan, cols: colSpan)

        if input.showGridlines { drawGridlines(rowSpan, colSpan, input, context: context) }

        // Merged areas: one clean cell (no gridlines inside).
        for merge in merges {
            context.setFillColor((cache.cell(merge.row, merge.col)?.style.fill ?? paper).cgColor)
            context.fill(frame(merge, input).insetBy(dx: 0.5, dy: 0.5))
        }
        // Fills.
        for row in rowSpan.first...rowSpan.last where input.rows.size(of: row) > 0 {
            for col in colSpan.first...colSpan.last {
                guard let cell = cache.cell(row, col), let fill = cell.style.fill else { continue }
                if merges.contains(where: { contains($0, row, col) }) { continue }
                context.setFillColor(fill.cgColor)
                context.fill(cellFrame(row, col, input))
            }
        }
        // Text, from cells up to `spill` columns away (their text may reach this tile).
        let textCols = SheetSpan(first: max(colLimit.lowerBound, colSpan.first - spill),
                                 last: min(colLimit.upperBound - 1, colSpan.last + spill, input.cols.count - 1))
        for row in rowSpan.first...rowSpan.last where input.rows.size(of: row) > 0 {
            for col in textCols.first...max(textCols.first, textCols.last) {
                guard let cell = cache.cell(row, col), cell.hasValue else { continue }
                if merges.contains(where: { contains($0, row, col) }) { continue }
                if input.cols.size(of: col) == 0 { continue }
                drawText(cell, area: textArea(cell, input, colLimit: colLimit), input, context: context)
            }
        }
        for merge in merges {
            guard let cell = cache.cell(merge.row, merge.col), cell.hasValue else { continue }
            let box = frame(merge, input)
            drawText(cell, area: (box, box), input, context: context)
        }
        // Borders over everything.
        for row in rowSpan.first...rowSpan.last where input.rows.size(of: row) > 0 {
            for col in colSpan.first...colSpan.last {
                guard let cell = cache.cell(row, col), let borders = cell.style.borders else { continue }
                let filled = cell.style.fill != nil
                func fillAt(_ r: Int, _ c: Int) -> Bool { filled || (r >= 0 && c >= 0 && cache.cell(r, c)?.style.fill != nil) }
                drawBorders(borders, frame: cellFrame(row, col, input), zoom: z, palette: input.palette,
                            besideFill: (top: fillAt(row - 1, col), bottom: fillAt(row + 1, col),
                                         left: fillAt(row, col - 1), right: fillAt(row, col + 1)),
                            context: context)
            }
        }
    }

    static func cellFrame(_ row: Int, _ col: Int, _ input: SheetRenderInput) -> CGRect {
        let z = input.zoom
        return CGRect(x: input.cols.offset(of: col) * z, y: input.rows.offset(of: row) * z,
                      width: input.cols.size(of: col) * z, height: input.rows.size(of: row) * z)
    }

    static func frame(_ range: SheetRange, _ input: SheetRenderInput) -> CGRect {
        let z = input.zoom
        let x = input.cols.offset(of: range.col) * z, y = input.rows.offset(of: range.row) * z
        return CGRect(x: x, y: y, width: input.cols.offset(of: range.col + range.cols) * z - x,
                      height: input.rows.offset(of: range.row + range.rows) * z - y)
    }

    static func contains(_ range: SheetRange, _ row: Int, _ col: Int) -> Bool {
        row >= range.row && row < range.row + range.rows && col >= range.col && col < range.col + range.cols
    }

    private static func drawGridlines(_ rows: SheetSpan, _ cols: SheetSpan, _ input: SheetRenderInput, context: CGContext) {
        let z = input.zoom
        let top = input.rows.offset(of: rows.first) * z, bottom = input.rows.offset(of: rows.last + 1) * z
        let left = input.cols.offset(of: cols.first) * z, right = input.cols.offset(of: cols.last + 1) * z
        let width = 1 / max(UITraitCollection.current.displayScale, 1)
        context.setFillColor(UIColor(sheet: input.palette.line).cgColor)
        for col in cols.first...cols.last + 1 {
            let x = input.cols.offset(of: col) * z
            context.fill(CGRect(x: x - width, y: top, width: width, height: bottom - top))
        }
        for row in rows.first...rows.last + 1 {
            let y = input.rows.offset(of: row) * z
            context.fill(CGRect(x: left, y: y - width, width: right - left, height: width))
        }
    }

    /// Where a cell's text may draw (its spill) and the cell's own box (for alignment).
    private static func textArea(_ cell: SheetDrawCell, _ input: SheetRenderInput, colLimit: Range<Int>) -> (clip: CGRect, box: CGRect) {
        let box = cellFrame(cell.row, cell.col, input)
        guard cell.kind == .text, !cell.style.staysInCell else { return (box, box) }
        let width = typeset(cell, input).size.width + 2 * padding * input.zoom
        guard width > box.width else { return (box, box) }
        let cache = input.cache
        func free(_ col: Int) -> Bool {
            guard colLimit.contains(col), col < input.cols.count else { return false }
            if cache.merge(at: cell.row, col) != nil { return false }
            return !(cache.cell(cell.row, col)?.hasValue ?? false)
        }
        var clip = box
        let horizontal = cell.style.horizontal
        let spillsRight = horizontal == nil || horizontal == .center || horizontal == .centerContinuous
        let spillsLeft = horizontal == .right || horizontal == .center || horizontal == .centerContinuous
        var need = width - box.width
        if spillsLeft && spillsRight { need /= 2 }
        if spillsRight {
            var col = cell.col + 1, reached = 0.0
            while reached < need, col <= cell.col + spill, free(col) {
                reached += input.cols.size(of: col) * input.zoom
                col += 1
            }
            clip.size.width += reached
        }
        if spillsLeft {
            var col = cell.col - 1, reached = 0.0
            while reached < need, col >= cell.col - spill, col >= 0, free(col) {
                reached += input.cols.size(of: col) * input.zoom
                col -= 1
            }
            clip.origin.x -= reached
            clip.size.width += reached
        }
        return (clip, box)
    }

    // MARK: Text

    private struct FontKey: Hashable {
        let family: String
        let size: Double
        let bold: Bool
        let italic: Bool
    }

    private static var fonts: [FontKey: UIFont] = [:]

    /// The cell's font at the zoom; families iOS lacks (Calibri, Aptos) draw in the system font.
    static func font(family: String, size: Double, bold: Bool, italic: Bool) -> UIFont {
        let key = FontKey(family: family, size: size, bold: bold, italic: italic)
        if let font = fonts[key] { return font }
        let pointSize = max(1, size)
        var font: UIFont
        let descriptor = UIFontDescriptor(fontAttributes: [.family: family])
        let matches = descriptor.matchingFontDescriptors(withMandatoryKeys: [.family])
        if !matches.isEmpty {
            font = UIFont(descriptor: descriptor, size: pointSize)
        } else {
            // style: exception (Document and canvas content: a cell's font at its own point size)
            font = .systemFont(ofSize: pointSize)
        }
        var traits = font.fontDescriptor.symbolicTraits
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if let styled = font.fontDescriptor.withSymbolicTraits(traits) {
            font = UIFont(descriptor: styled, size: pointSize)
        }
        if fonts.count > 400 { fonts.removeAll() }
        fonts[key] = font
        return font
    }

    /// The number format's colour wins over the font's; the palette maps it for dark mode.
    static func textColor(_ cell: SheetDrawCell, _ palette: SheetPalette) -> UIColor {
        let explicit = cell.colorName.flatMap(SheetColorNames.rgb) ?? cell.style.fontRGB
        return UIColor(sheet: palette.text(explicit, onFill: cell.style.fillRGB != nil))
    }

    static func attributed(_ cell: SheetDrawCell, _ input: SheetRenderInput) -> NSAttributedString {
        if let drawn = cell.drawn, drawn.zoom == input.zoom, drawn.dark == input.palette.dark { return drawn.string }
        let style = cell.style
        let font = font(family: style.fontFamily ?? input.defaultFont.family, size: (style.fontSize ?? input.defaultFont.size) * input.zoom,
                        bold: style.bold, italic: style.italic)
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor(cell, input.palette)]
        switch style.underline {
        case .single?: attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        case .double?: attributes[.underlineStyle] = NSUnderlineStyle.double.rawValue
        case nil: break
        }
        if style.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let alignment: NSTextAlignment
        switch style.horizontal {
        case _ where style.stacked: alignment = .center
        case .center?, .centerContinuous?, .distributed?: alignment = .center
        case .right?: alignment = .right
        case .justify?: alignment = .justified
        default: alignment = .left
        }
        attributes[.paragraphStyle] = paragraph(alignment, wrap: style.wrap)
        var text = cell.text
        if style.stacked { text = text.map(String.init).joined(separator: "\n") }
        let string = NSAttributedString(string: text, attributes: attributes)
        cell.drawn = (input.zoom, input.palette.dark, string)
        return string
    }

    private struct ParagraphKey: Hashable {
        let alignment: Int
        let wrap: Bool
    }

    private static var paragraphs: [ParagraphKey: NSParagraphStyle] = [:]

    /// One paragraph style per alignment and wrap, shared by every cell (R5: no new one per cell).
    private static func paragraph(_ alignment: NSTextAlignment, wrap: Bool) -> NSParagraphStyle {
        let key = ParagraphKey(alignment: alignment.rawValue, wrap: wrap)
        if let style = paragraphs[key] { return style }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = wrap ? .byWordWrapping : .byClipping
        style.alignment = alignment
        paragraphs[key] = style
        return style
    }

    /// Plain one-line text: no wrap, stacking, rotation, shrink, fill or repeat, underline or strikethrough.
    /// Its line is typeset once and drawn with Core Text; everything else keeps UIKit's string drawing.
    static func isPlainLine(_ cell: SheetDrawCell) -> Bool {
        let style = cell.style
        guard !style.wrap, !style.stacked, !style.shrink, style.rotation == 0, style.underline == nil, !style.strike,
              cell.repeatFill == nil else { return false }
        switch style.horizontal {
        case .fill?, .justify?, .distributed?: return false
        default: return true
        }
    }

    /// The cell's text measured (as `NSAttributedString.size()`) and, for plain one-line text, shaped
    /// once into a `CTLine` with the same font and colour; cached on the cell per zoom and light or dark.
    static func typeset(_ cell: SheetDrawCell, _ input: SheetRenderInput) -> SheetTypeset {
        if let cached = cell.typeset, cached.zoom == input.zoom, cached.dark == input.palette.dark { return cached.value }
        let string = attributed(cell, input)
        let size = string.size()
        var line: CTLine?
        var ascent: CGFloat = 0
        if isPlainLine(cell), string.length > 0, let font = string.attribute(.font, at: 0, effectiveRange: nil) as? UIFont {
            let color = (string.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor ?? ink).cgColor
            let text = NSAttributedString(string: string.string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ])
            let made = CTLineCreateWithAttributedString(text)
            var descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(made, &ascent, &descent, &leading)
            line = made
        }
        let value = SheetTypeset(source: string, size: size, line: line, ascent: ascent)
        cell.typeset = (input.zoom, input.palette.dark, value)
        return value
    }

    /// Draws a typeset line with its top-left at `point`, as `NSAttributedString.draw(at:)` places it.
    static func draw(_ line: CTLine, ascent: CGFloat, at point: CGPoint, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: point.x, y: point.y + ascent)
        CTLineDraw(line, context)
    }

    private static func drawText(_ cell: SheetDrawCell, area: (clip: CGRect, box: CGRect), _ input: SheetRenderInput, context: CGContext) {
        let style = cell.style
        let z = input.zoom
        let pad = padding * z
        var string = attributed(cell, input)
        let box = area.box
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: area.clip)
        // A right-to-left sheet flips the whole grid, which puts each text where it belongs (a
        // start-aligned text at the cell's right); only the glyphs flip back, about the text's own middle.
        let rtl = input.rightToLeft
        func unmirror(_ rect: CGRect) {
            guard rtl else { return }
            context.translateBy(x: rect.midX * 2, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        if style.rotation != 0 && !style.stacked {
            unmirror(box)
            drawRotated(string, degrees: style.rotation, box: box, style: style, pad: pad, context: context)
            return
        }
        let inner = box.insetBy(dx: pad, dy: 0)
        if style.horizontal == .fill, cell.kind == .text, !cell.text.isEmpty {
            string = repeated(string, toFill: inner.width)
        } else if let fill = cell.repeatFill {
            string = repeatFill(string, fill, toFill: inner.width)
        }
        // R5: the size measured once per zoom (the string as typeset; fill and repeat change it).
        let shaped = typeset(cell, input)
        var size = string === shaped.source ? shaped.size : string.size()
        let multiLine = style.wrap || style.stacked || style.horizontal == .justify || style.horizontal == .distributed
        if multiLine {
            size = string.boundingRect(with: CGSize(width: max(inner.width, 1), height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin], context: nil).size
        } else if style.shrink, size.width > inner.width, size.width > 0 {
            let factor = max(0.3, inner.width / size.width)
            let shrunk = NSMutableAttributedString(attributedString: string)
            shrunk.enumerateAttribute(.font, in: NSRange(location: 0, length: shrunk.length)) { value, range, _ in
                // style: exception (Document and canvas content: a cell's own text shrunk to fit its cell, the sheet's Shrink to fit)
                if let font = value as? UIFont { shrunk.addAttribute(.font, value: font.withSize(font.pointSize * factor), range: range) }
            }
            string = shrunk
            size = string.size()
        }
        let indent = Double(style.indent) * 7.5 * z
        let y: CGFloat
        switch style.vertical {
        case .top?, .justify?: y = box.minY + 1
        case .center?, .distributed?: y = box.midY - size.height / 2
        case nil: y = box.maxY - size.height - 1
        }
        if multiLine {
            let rect = CGRect(x: inner.minX, y: y, width: max(inner.width, 1), height: size.height)
            if rtl { string = mirroredAlignment(string) }
            unmirror(rect)
            string.draw(with: rect, options: [.usesLineFragmentOrigin], context: nil)
            return
        }
        let x: CGFloat
        switch style.horizontal {
        case .right?: x = box.maxX - pad - size.width - indent
        case .center?, .centerContinuous?: x = box.midX - size.width / 2
        default: x = box.minX + pad + indent
        }
        unmirror(CGRect(x: x, y: y, width: size.width, height: size.height))
        if let line = shaped.line, string === shaped.source {
            // Plain one-line text: its cached line, shaped once, where UIKit's drawing put it.
            draw(line, ascent: shaped.ascent, at: CGPoint(x: x, y: y), context: context)
        } else {
            string.draw(at: CGPoint(x: x, y: y))
        }
    }

    /// Wrapped text in a right-to-left sheet: left and right alignment swap, as the cell's sides do.
    private static func mirroredAlignment(_ string: NSAttributedString) -> NSAttributedString {
        guard string.length > 0, let paragraph = string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
              paragraph.alignment == .left || paragraph.alignment == .right,
              let flipped = paragraph.mutableCopy() as? NSMutableParagraphStyle else { return string }
        flipped.alignment = paragraph.alignment == .left ? .right : .left
        let result = NSMutableAttributedString(attributedString: string)
        result.addAttribute(.paragraphStyle, value: flipped, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func drawRotated(_ string: NSAttributedString, degrees: Int, box: CGRect, style: SheetDrawStyle, pad: Double, context: CGContext) {
        let size = string.size()
        context.translateBy(x: box.midX, y: box.midY)
        context.rotate(by: -CGFloat(degrees) * .pi / 180)
        string.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
    }

    /// Horizontal "fill": the text repeated across the cell.
    private static func repeated(_ string: NSAttributedString, toFill width: CGFloat) -> NSAttributedString {
        let one = string.size().width
        guard one > 0 else { return string }
        let times = max(1, min(500, Int(width / one)))
        let result = NSMutableAttributedString()
        for _ in 0..<times { result.append(string) }
        return result
    }

    /// A number format's `*c`: the character repeated at its index until the text fills the cell.
    private static func repeatFill(_ string: NSAttributedString, _ fill: SheetViewport.Cell.RepeatFill, toFill width: CGFloat) -> NSAttributedString {
        let attributes = string.length > 0 ? string.attributes(at: 0, effectiveRange: nil) : [:]
        let char = NSAttributedString(string: fill.char, attributes: attributes)
        let one = char.size().width
        let spare = width - string.size().width
        guard one > 0, spare > one else { return string }
        let times = min(500, Int(spare / one))
        let result = NSMutableAttributedString(attributedString: string)
        let index = min(max(0, fill.index), result.length)
        result.insert(NSAttributedString(string: String(repeating: fill.char, count: times), attributes: attributes), at: index)
        return result
    }

    // MARK: Borders

    private static func drawBorders(_ borders: SheetStyle.Borders, frame: CGRect, zoom: Double, palette: SheetPalette,
                                    besideFill: (top: Bool, bottom: Bool, left: Bool, right: Bool), context: CGContext) {
        let edges: [(SheetStyle.Border?, Bool, CGPoint, CGPoint)] = [
            (borders.top, besideFill.top, CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY)),
            (borders.bottom, besideFill.bottom, CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)),
            (borders.left, besideFill.left, CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.minX, y: frame.maxY)),
            (borders.right, besideFill.right, CGPoint(x: frame.maxX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.maxY)),
        ]
        for (border, filled, from, to) in edges {
            guard let border else { continue }
            let mapped = palette.border(border.color, besideFill: filled)
            let color = UIColor(sheet: mapped.color).withAlphaComponent(mapped.alpha)
            stroke(border, color: color, from: from, to: to, zoom: zoom, context: context)
        }
    }

    private static func stroke(_ border: SheetStyle.Border, color: UIColor, from: CGPoint, to: CGPoint, zoom: Double, context: CGContext) {
        let z = max(0.5, zoom)
        let width: CGFloat
        var dashes: [CGFloat] = []
        switch border.style {
        case .hair: width = 0.5
        case .thin: width = 1
        case .dotted: width = 1; dashes = [1, 1]
        case .dashed: width = 1; dashes = [3, 1]
        case .dashDot: width = 1; dashes = [3, 1, 1, 1]
        case .dashDotDot: width = 1; dashes = [3, 1, 1, 1, 1, 1]
        case .medium, .double: width = 2
        case .mediumDashed: width = 2; dashes = [4, 2]
        case .mediumDashDot, .slantDashDot: width = 2; dashes = [4, 2, 1.5, 2]
        case .mediumDashDotDot: width = 2; dashes = [4, 2, 1.5, 2, 1.5, 2]
        case .thick: width = 3
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color.cgColor)
        if border.style == .double {
            context.setLineWidth(0.75)
            let vertical = from.x == to.x
            for shift in [-1.0, 1.0] {
                let d = CGFloat(shift) * 0.9
                context.move(to: vertical ? CGPoint(x: from.x + d, y: from.y) : CGPoint(x: from.x, y: from.y + d))
                context.addLine(to: vertical ? CGPoint(x: to.x + d, y: to.y) : CGPoint(x: to.x, y: to.y + d))
            }
            context.strokePath()
            return
        }
        context.setLineWidth(width)
        if !dashes.isEmpty { context.setLineDash(phase: 0, lengths: dashes.map { $0 * CGFloat(z) }) }
        context.move(to: from)
        context.addLine(to: to)
        context.strokePath()
    }

    // MARK: Headers

    /// Column letters for the columns meeting `rect` (x in sheet coordinates; y the header's own).
    static func drawColumnHeaders(in rect: CGRect, height: CGFloat, _ input: SheetRenderInput, colLimit: Range<Int>,
                                  colors: SheetHeaderColors, context: CGContext) {
        context.setFillColor(colors.background.cgColor)
        context.fill(rect)
        let z = input.zoom
        let cols = input.cols.span(from: rect.minX / z, to: rect.maxX / z)
        guard !cols.isEmpty else { return }
        let first = max(cols.first, colLimit.lowerBound), last = min(cols.last, colLimit.upperBound - 1)
        guard first <= last else { return }
        let selected = input.selectionRange.col..<(input.selectionRange.col + input.selectionRange.cols)
        let font = headerFont(z)
        for col in first...last where input.cols.size(of: col) > 0 {
            let x = input.cols.offset(of: col) * z, w = input.cols.size(of: col) * z
            let box = CGRect(x: x, y: 0, width: w, height: height)
            let isSelected = selected.contains(col)
            if isSelected {
                context.setFillColor(colors.selectedBackground.cgColor)
                context.fill(box)
            }
            context.setFillColor(colors.line.cgColor)
            context.fill(CGRect(x: box.maxX - 0.5, y: 0, width: 0.5, height: height))
            drawLabel(SheetCell.columnName(col), in: box, font: font, color: isSelected ? colors.selectedText : colors.text,
                      flip: input.rightToLeft, context: context)
        }
        context.setFillColor(colors.line.cgColor)
        context.fill(CGRect(x: rect.minX, y: height - 0.5, width: rect.width, height: 0.5))
    }

    /// Row numbers for the rows meeting `rect` (y in sheet coordinates; x the header's own).
    static func drawRowHeaders(in rect: CGRect, width: CGFloat, _ input: SheetRenderInput, rowLimit: Range<Int>,
                               colors: SheetHeaderColors, context: CGContext) {
        context.setFillColor(colors.background.cgColor)
        context.fill(rect)
        let z = input.zoom
        let rows = input.rows.span(from: rect.minY / z, to: rect.maxY / z)
        guard !rows.isEmpty else { return }
        let first = max(rows.first, rowLimit.lowerBound), last = min(rows.last, rowLimit.upperBound - 1)
        guard first <= last else { return }
        let selected = input.selectionRange.row..<(input.selectionRange.row + input.selectionRange.rows)
        let font = headerFont(z)
        for row in first...last where input.rows.size(of: row) > 0 {
            let y = input.rows.offset(of: row) * z, h = input.rows.size(of: row) * z
            let box = CGRect(x: 0, y: y, width: width, height: h)
            let isSelected = selected.contains(row)
            if isSelected {
                context.setFillColor(colors.selectedBackground.cgColor)
                context.fill(box)
            }
            context.setFillColor(colors.line.cgColor)
            context.fill(CGRect(x: 0, y: box.maxY - 0.5, width: width, height: 0.5))
            drawLabel(String(row + 1), in: box, font: font, color: isSelected ? colors.selectedText : colors.text,
                      flip: input.rightToLeft, context: context)
        }
        context.setFillColor(colors.line.cgColor)
        context.fill(CGRect(x: width - 0.5, y: rect.minY, width: 0.5, height: rect.height))
    }

    static func headerFont(_ zoom: Double) -> UIFont {
        // style: exception (Document and canvas content: the grid's row and column header labels, drawn on the canvas at the zoom)
        .monospacedDigitSystemFont(ofSize: min(15, max(9, 11 * zoom)), weight: .medium)
    }

    /// The header strip's thickness and the row header's width (enough for `maxRow`'s digits).
    static func headerSizes(zoom: Double, maxRow: Int) -> (columnHeight: CGFloat, rowWidth: CGFloat) {
        let font = headerFont(zoom)
        let digits = String(repeating: "8", count: max(2, String(maxRow).count))
        let width = (digits as NSString).size(withAttributes: [.font: font]).width
        return (ceil(font.lineHeight + 8), ceil(width + 14))
    }

    private struct LabelKey: Hashable {
        let text: String
        let size: CGFloat
    }

    private static var labelSizes: [LabelKey: CGSize] = [:]

    /// A header label's size, measured once (R5): the header font's digits are monospaced, so every row
    /// number of one length measures as its length in 8s; column letters are measured each once.
    static func labelSize(_ text: String, font: UIFont) -> CGSize {
        let digits = !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
        let key = LabelKey(text: digits ? String(repeating: "8", count: text.count) : text, size: font.pointSize)
        if let size = labelSizes[key] { return size }
        if labelSizes.count > 2_000 { labelSizes.removeAll() }
        let size = (key.text as NSString).size(withAttributes: [.font: font])
        labelSizes[key] = size
        return size
    }

    private static func drawLabel(_ text: String, in box: CGRect, font: UIFont, color: UIColor, flip: Bool, context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = labelSize(text, font: font)
        guard box.height >= size.height * 0.6 else { return }
        context.saveGState()
        context.clip(to: box)
        if flip {
            context.translateBy(x: box.midX * 2, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        (text as NSString).draw(at: CGPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2), withAttributes: attributes)
        context.restoreGState()
    }
}

/// The header strips' colours (Senko's chrome, light or dark).
struct SheetHeaderColors {
    var background: UIColor
    var text: UIColor
    var line: UIColor
    var selectedBackground: UIColor
    var selectedText: UIColor
}

/// Number-format colour names (`[Red]`, `[Color 10]`): the eight names and Excel's 56-colour palette.
enum SheetColorNames {
    static func rgb(_ name: String) -> SheetColor? {
        let lower = name.lowercased()
        if let color = named[lower] { return color }
        guard lower.hasPrefix("color"), let index = Int(lower.dropFirst(5).trimmingCharacters(in: .whitespaces)),
              (1...56).contains(index) else { return nil }
        return indexed[index - 1]
    }

    /// Built once: drawing asks for these per cell.
    private static let named: [String: SheetColor] = [
        "black": 0x000000, "blue": 0x0000FF, "cyan": 0x00FFFF, "green": 0x00FF00,
        "magenta": 0xFF00FF, "red": 0xFF0000, "white": 0xFFFFFF, "yellow": 0xFFFF00,
    ].mapValues { SheetColor(rgb: $0) }

    private static let indexed: [SheetColor] = palette.map { SheetColor(rgb: $0) }

    /// Excel's default indexed colours 8–63, as `[Color 1]` … `[Color 56]`.
    static let palette: [UInt32] = [
        0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF,
        0x800000, 0x008000, 0x000080, 0x808000, 0x800080, 0x008080, 0xC0C0C0, 0x808080,
        0x9999FF, 0x993366, 0xFFFFCC, 0xCCFFFF, 0x660066, 0xFF8080, 0x0066CC, 0xCCCCFF,
        0x000080, 0xFF00FF, 0xFFFF00, 0x00FFFF, 0x800080, 0x800000, 0x008080, 0x0000FF,
        0x00CCFF, 0xCCFFFF, 0xCCFFCC, 0xFFFF99, 0x99CCFF, 0xFF99CC, 0xCC99FF, 0xFFCC99,
        0x3366FF, 0x33CCCC, 0x99CC00, 0xFFCC00, 0xFF9900, 0xFF6600, 0x666699, 0x969696,
        0x003366, 0x339966, 0x003300, 0x333300, 0x993300, 0x993366, 0x333399, 0x333333,
    ]
}
