import Foundation

/// A cell color: the terminal default, one of the 256 palette entries, or 24-bit RGB.
enum TerminalColor: Equatable, Hashable {
    case `default`
    case indexed(UInt8)
    case rgb(UInt8, UInt8, UInt8)
}

/// The eight SGR flags a cell can carry.
struct TerminalAttributes: OptionSet, Hashable {
    let rawValue: UInt8

    static let bold = TerminalAttributes(rawValue: 1 << 0)
    static let dim = TerminalAttributes(rawValue: 1 << 1)
    static let italic = TerminalAttributes(rawValue: 1 << 2)
    static let underline = TerminalAttributes(rawValue: 1 << 3)
    static let blink = TerminalAttributes(rawValue: 1 << 4)
    static let inverse = TerminalAttributes(rawValue: 1 << 5)
    static let hidden = TerminalAttributes(rawValue: 1 << 6)
    static let strikethrough = TerminalAttributes(rawValue: 1 << 7)
}

/// The SGR state new cells are written with ("the pen").
struct TerminalStyle: Equatable {
    var foreground: TerminalColor = .default
    var background: TerminalColor = .default
    var attributes: TerminalAttributes = []

    static let plain = TerminalStyle()
}

/// One grid position. A wide character occupies its cell (width 2) and the
/// cell to its right, which is a blank "trailer" carrying the same style.
struct TerminalCell: Equatable {
    var character: Character
    var foreground: TerminalColor
    var background: TerminalColor
    var attributes: TerminalAttributes
    var width: UInt8
    var isWideTrailer: Bool

    init(character: Character = " ", style: TerminalStyle = .plain, width: UInt8 = 1, isWideTrailer: Bool = false) {
        self.character = character
        self.foreground = style.foreground
        self.background = style.background
        self.attributes = style.attributes
        self.width = width
        self.isWideTrailer = isWideTrailer
    }

    /// A space with default colors and no attributes. Erase, insert and
    /// scroll always fill with this, never with the current background.
    static let blank = TerminalCell()
}

/// Cursor shapes selectable with DECSCUSR (`CSI Ps SP q`).
enum CursorShape: Equatable {
    case block
    case underline
    case bar
}

/// Arrow keys, shared by the hardware keyboard and the accessory bar.
enum ArrowDirection {
    case up, down, left, right
}
