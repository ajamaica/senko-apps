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
                      slot: (Character, _ face: Int, _ width: Int) -> TerminalAtlasSlot,
                      into cells: inout [TerminalGridCell]) {
        cells.removeAll(keepingCapacity: true)
        let cursorLine = showsCursor && snapshot.cursorVisible ? snapshot.gridStartLine + snapshot.cursorRow : nil

        for row in 0..<max(rowCount, 0) {
            let index = firstLine + row
            guard index >= 0, index < snapshot.lineCount else { continue }
            let line = snapshot.line(index)
            let cursorCol = index == cursorLine ? snapshot.cursorCol : nil
            let lineLinks = links.filter { $0.line == index }

            for (col, lineCell) in line.enumerated() {
                let isCursor = col == cursorCol
                if lineCell.isWideTrailer, !isCursor { continue }
                // On a wide character's right half the cursor is a cell of its
                // own, drawn over the character with that half of its glyph.
                let isRightHalf = lineCell.isWideTrailer && col > 0 && line[col - 1].width == 2
                let cell = isRightHalf ? line[col - 1] : lineCell
                let isLink = lineLinks.contains { $0.columns.contains(col) }
                if cell == .blank, !isCursor, !isLink { continue }

                let attributes = cell.attributes
                let bold = attributes.contains(.bold)
                var foreground = resolve(cell.foreground, isForeground: true, bold: bold)
                var background = resolve(cell.background, isForeground: false)
                if attributes.contains(.inverse) { swap(&foreground, &background) }
                if attributes.contains(.hidden) { foreground = background }
                if attributes.contains(.dim) { foreground = average(foreground, background) }

                var flags = UInt32(isRightHalf ? 1 : max(cell.width, 1)) & TerminalGridFlag.widthMask
                var glyph = TerminalAtlasSlot.blank
                if cell.character != " " {
                    let face = (bold ? 1 : 0) | (attributes.contains(.italic) ? 2 : 0)
                    glyph = slot(cell.character, face, Int(cell.width))
                    flags |= TerminalGridFlag.hasGlyph
                    if glyph.isColour { flags |= TerminalGridFlag.colourGlyph }
                    if isRightHalf { flags |= TerminalGridFlag.rightHalf }
                }
                if attributes.contains(.underline) { flags |= TerminalGridFlag.underline }
                if attributes.contains(.strikethrough) { flags |= TerminalGridFlag.strikethrough }
                if isLink {
                    flags |= TerminalGridFlag.link
                    foreground = linkForeground
                }
                if isCursor { flags |= cursorFlag(snapshot.cursorShape) }

                cells.append(TerminalGridCell(col: UInt16(truncatingIfNeeded: col),
                                              row: UInt16(truncatingIfNeeded: row),
                                              atlasX: glyph.x, atlasY: glyph.y,
                                              foreground: foreground, background: background, flags: flags))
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

    /// `TerminalPalette.resolve`, on packed colours.
    private static func resolve(_ colour: TerminalColor, isForeground: Bool, bold: Bool = false) -> UInt32 {
        switch colour {
        case .default:
            isForeground ? defaultForeground : defaultBackground
        case .indexed(let index):
            palette[isForeground && bold && index < 8 ? Int(index) + 8 : Int(index)]
        case .rgb(let red, let green, let blue):
            UInt32(red) | UInt32(green) << 8 | UInt32(blue) << 16 | 255 << 24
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
