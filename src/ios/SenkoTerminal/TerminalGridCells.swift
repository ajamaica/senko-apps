import SenkoTerminal
import UIKit

/// Where a glyph sits in the atlas texture.
struct TerminalAtlasSlot: Equatable {
    var x: UInt16
    var y: UInt16
    var isColour: Bool

    static let blank = TerminalAtlasSlot(x: 0, y: 0, isColour: false)
}

/// Columns of one document line that are drawn as a link.
struct TerminalGridLink: Equatable {
    var line: Int
    var columns: Range<Int>
}

/// One drawn cell. 20 bytes; the shader reads the same layout.
struct TerminalGridCell: Equatable {
    var col: UInt16
    var row: UInt16
    var atlasX: UInt16
    var atlasY: UInt16
    /// R | G<<8 | B<<16 | 255<<24.
    var foreground: UInt32
    var background: UInt32
    /// `TerminalGridFlag` bits.
    var flags: UInt32
}

/// The bits of `TerminalGridCell.flags`.
enum TerminalGridFlag {
    /// Bits 0–1: the cell's width in columns.
    static let widthMask: UInt32 = 3
    static let colourGlyph: UInt32 = 4
    static let underline: UInt32 = 8
    static let strikethrough: UInt32 = 16
    static let hasGlyph: UInt32 = 32
    static let link: UInt32 = 64
    static let cursorBlock: UInt32 = 128
    static let cursorUnderline: UInt32 = 256
    static let cursorBar: UInt32 = 512
    /// The cell shows the right half of the wide glyph in its slot.
    static let rightHalf: UInt32 = 1024
}

/// Turns a snapshot's lines into the cells the grid renderer draws, with the
/// colour rules of `TerminalTextStyler`.
enum TerminalGridCells {
    private static let palette = TerminalPalette.colors.map(pack)
    private static let defaultForeground = pack(TerminalPalette.defaultForeground)
    private static let defaultBackground = pack(TerminalPalette.defaultBackground)
    private static let linkForeground = pack(TerminalPalette.selectionTint)

    static func pack(_ colour: UIColor) -> UInt32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        colour.getRed(&red, green: &green, blue: &blue, alpha: nil)
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) | byte(green) << 8 | byte(blue) << 16 | 255 << 24
    }

    /// Replaces `cells` with those of `rowCount` document lines from
    /// `firstLine`; `row` counts from `firstLine`. Blank cells are left out
    /// unless they hold the cursor or a link. `slot` is asked for every glyph.
    static func build(_ snapshot: TerminalGridSnapshot, firstLine: Int, rowCount: Int,
                      showsCursor: Bool, links: [TerminalGridLink],
                      slot: (Unicode.Scalar, _ face: Int, _ width: Int) -> TerminalAtlasSlot,
                      into cells: inout [TerminalGridCell]) {
        cells.removeAll(keepingCapacity: true)
        let cursorLine = showsCursor && snapshot.cursorVisible ? snapshot.gridStartLine + snapshot.cursorRow : nil
        let cursorShape = cursorFlag(snapshot.cursorShape)

        snapshot.withLines { lineCells in
            for row in 0..<max(rowCount, 0) {
                let index = firstLine + row
                guard index >= 0, index < snapshot.lineCount else { continue }
                let line = lineCells(index)
                let cursorCol = index == cursorLine ? snapshot.cursorCol : nil
                let lineLinks = links.isEmpty ? [] : links.filter { $0.line == index }

                for col in 0..<line.count {
                    var cell = line[col]
                    let isCursor = col == cursorCol
                    // On a wide character's right half the cursor is a cell of its
                    // own, drawn over the character with that half of its glyph.
                    var isRightHalf = false
                    if cell.ch & ST_TRAILER != 0 {
                        if !isCursor { continue }
                        if col > 0, line[col - 1].ch & ST_WIDE != 0 {
                            isRightHalf = true
                            cell = line[col - 1]
                        }
                    }
                    let isLink = !lineLinks.isEmpty && lineLinks.contains { $0.columns.contains(col) }
                    if cell.isBlank, !isCursor, !isLink { continue }

                    let attributes = cell.attrs
                    let bold = attributes & ST_BOLD != 0
                    var foreground = resolve(cell.fg, isForeground: true, bold: bold)
                    var background = resolve(cell.bg, isForeground: false)
                    if attributes & ST_INVERSE != 0 { swap(&foreground, &background) }
                    if attributes & ST_HIDDEN != 0 { foreground = background }
                    if attributes & ST_DIM != 0 { foreground = average(foreground, background) }

                    let width = cell.ch & ST_WIDE != 0 ? 2 : 1
                    var flags = UInt32(isRightHalf ? 1 : width)
                    var glyph = TerminalAtlasSlot.blank
                    // A space is stored as no scalar at all.
                    if cell.ch & ST_SCALAR != 0, let scalar = Unicode.Scalar(cell.ch & ST_SCALAR) {
                        let face = (bold ? 1 : 0) | (attributes & ST_ITALIC != 0 ? 2 : 0)
                        glyph = slot(scalar, face, width)
                        flags |= TerminalGridFlag.hasGlyph
                        if glyph.isColour { flags |= TerminalGridFlag.colourGlyph }
                        if isRightHalf { flags |= TerminalGridFlag.rightHalf }
                    }
                    if attributes & ST_UNDERLINE != 0 { flags |= TerminalGridFlag.underline }
                    if attributes & ST_STRIKETHROUGH != 0 { flags |= TerminalGridFlag.strikethrough }
                    if isLink {
                        flags |= TerminalGridFlag.link
                        foreground = linkForeground
                    }
                    if isCursor { flags |= cursorShape }

                    cells.append(TerminalGridCell(col: UInt16(truncatingIfNeeded: col),
                                                  row: UInt16(truncatingIfNeeded: row),
                                                  atlasX: glyph.x, atlasY: glyph.y,
                                                  foreground: foreground, background: background, flags: flags))
                }
            }
        }
    }

    private static func cursorFlag(_ shape: CursorShape) -> UInt32 {
        switch shape {
        case .block: TerminalGridFlag.cursorBlock
        case .underline: TerminalGridFlag.cursorUnderline
        case .bar: TerminalGridFlag.cursorBar
        }
    }

    /// `TerminalPalette.resolve`, from a colour as the core packs it to one as the shader reads it.
    private static func resolve(_ colour: UInt32, isForeground: Bool, bold: Bool = false) -> UInt32 {
        switch colour >> 24 {
        case 1:
            let index = Int(colour & 0xFF)
            return palette[isForeground && bold && index < 8 ? index + 8 : index]
        case 2:
            return (colour >> 16 & 0xFF) | (colour & 0xFF00) | (colour & 0xFF) << 16 | 255 << 24
        default:
            return isForeground ? defaultForeground : defaultBackground
        }
    }

    /// Per-channel average, for dim text.
    private static func average(_ first: UInt32, _ second: UInt32) -> UInt32 {
        var out: UInt32 = 255 << 24
        for shift: UInt32 in [0, 8, 16] {
            out |= ((((first >> shift) & 255) + ((second >> shift) & 255)) / 2) << shift
        }
        return out
    }
}
