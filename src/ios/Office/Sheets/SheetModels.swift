import Foundation

// Typed answers of the viewer's queries (`SS_VIEWPORT`, `SS_LAYOUT` and the sheet list of
// `SS_INSPECT`; see src/shared/core/include/senko_sheets.h). `SheetsEngine` decodes them on its
// queue, never on the main thread. Sizes are in points. Android: SheetModels.kt.

/// An `#RRGGBB` colour.
public struct SheetColor: Decodable, Hashable, Sendable {
    public let rgb: UInt32
    public var red: UInt8 { UInt8(rgb >> 16 & 0xFF) }
    public var green: UInt8 { UInt8(rgb >> 8 & 0xFF) }
    public var blue: UInt8 { UInt8(rgb & 0xFF) }

    public init(rgb: UInt32) { self.rgb = rgb & 0xFF_FFFF }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard text.count == 7, text.first == "#", let value = UInt32(text.dropFirst(), radix: 16) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not #RRGGBB: \(text)"))
        }
        rgb = value
    }
}

/// A rectangle of cells, 0-based.
public struct SheetRange: Decodable, Hashable, Sendable {
    public let row: Int
    public let col: Int
    public let rows: Int
    public let cols: Int

    public init(row: Int, col: Int, rows: Int, cols: Int) {
        (self.row, self.col, self.rows, self.cols) = (row, col, rows, cols)
    }

    /// `A1` or `A1:C3`.
    public init?(a1: String) {
        let parts = a1.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let start = Self.cell(parts[0]), let end = Self.cell(parts.last ?? parts[0]),
              end.row >= start.row, end.col >= start.col else { return nil }
        self.init(row: start.row, col: start.col, rows: end.row - start.row + 1, cols: end.col - start.col + 1)
    }

    private static func cell(_ text: Substring) -> (row: Int, col: Int)? {
        let letters = text.prefix { $0.isASCII && $0.isLetter }
        let digits = text.dropFirst(letters.count)
        guard !letters.isEmpty, letters.count <= 3, let row = Int(digits), row >= 1 else { return nil }
        let col = letters.uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }
        return (row - 1, col - 1)
    }
}

/// Frozen rows (top) and columns (left).
public struct SheetFrozen: Decodable, Hashable, Sendable {
    public let rows: Int
    public let cols: Int
}

/// Lines `start ..< start + count` of one axis, each `size` points when shown. Decoded from
/// `[start, count, size]` or `[start, count, size, true]` (hidden).
public struct SheetSizeRun: Decodable, Hashable, Sendable {
    public let start: Int
    public let count: Int
    public let size: Double
    public let hidden: Bool

    public init(start: Int, count: Int, size: Double, hidden: Bool = false) {
        (self.start, self.count, self.size, self.hidden) = (start, count, size, hidden)
    }

    public init(from decoder: Decoder) throws {
        var run = try decoder.unkeyedContainer()
        start = try run.decode(Int.self)
        count = try run.decode(Int.self)
        size = try run.decode(Double.self)
        hidden = run.isAtEnd ? false : try run.decode(Bool.self)
    }
}

/// What a cell draws beyond the workbook default. Absent parts are the default: the layout's
/// font, automatic (black) colours, no fill or border, left and bottom alignment.
public struct SheetStyle: Decodable, Hashable, Sendable {
    public struct Font: Decodable, Hashable, Sendable {
        public enum Underline: String, Decodable, Sendable { case single, double }
        public let family: String?
        public let size: Double?
        public let bold: Bool
        public let italic: Bool
        public let underline: Underline?
        public let strike: Bool
        public let color: SheetColor?

        private enum CodingKeys: String, CodingKey { case family, size, bold, italic, underline, strike, color }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            family = try c.decodeIfPresent(String.self, forKey: .family)
            size = try c.decodeIfPresent(Double.self, forKey: .size)
            bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
            italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
            underline = try c.decodeIfPresent(Underline.self, forKey: .underline)
            strike = try c.decodeIfPresent(Bool.self, forKey: .strike) ?? false
            color = try c.decodeIfPresent(SheetColor.self, forKey: .color)
        }
    }

    public struct Border: Decodable, Hashable, Sendable {
        public enum Style: String, Decodable, Sendable {
            case thin, medium, thick, dashed, dotted, double, hair, mediumDashed, dashDot, mediumDashDot,
                 dashDotDot, mediumDashDotDot, slantDashDot
        }
        public let style: Style
        /// `nil` is automatic (black).
        public let color: SheetColor?
    }

    public struct Borders: Decodable, Hashable, Sendable {
        public let left: Border?
        public let right: Border?
        public let top: Border?
        public let bottom: Border?
    }

    public struct Alignment: Decodable, Hashable, Sendable {
        /// General is already resolved by the cell's kind; `nil` is left.
        public enum Horizontal: String, Decodable, Sendable { case center, right, fill, justify, centerContinuous, distributed }
        /// `nil` is bottom.
        public enum Vertical: String, Decodable, Sendable { case top, center, justify, distributed }
        public let horizontal: Horizontal?
        public let vertical: Vertical?
        public let wrap: Bool
        public let indent: Int
        /// Degrees counterclockwise, -90 to 90.
        public let rotation: Int
        /// Vertical (stacked) text.
        public let stacked: Bool
        public let shrink: Bool

        private enum CodingKeys: String, CodingKey { case h, v, wrap, indent, rotation, stacked, shrink }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            horizontal = try c.decodeIfPresent(Horizontal.self, forKey: .h)
            vertical = try c.decodeIfPresent(Vertical.self, forKey: .v)
            wrap = try c.decodeIfPresent(Bool.self, forKey: .wrap) ?? false
            indent = try c.decodeIfPresent(Int.self, forKey: .indent) ?? 0
            rotation = try c.decodeIfPresent(Int.self, forKey: .rotation) ?? 0
            stacked = try c.decodeIfPresent(Bool.self, forKey: .stacked) ?? false
            shrink = try c.decodeIfPresent(Bool.self, forKey: .shrink) ?? false
        }
    }

    public let font: Font?
    public let fill: SheetColor?
    public let borders: Borders?
    public let align: Alignment?
}

/// One `SS_VIEWPORT` answer: a rectangle's cells, the styles they point into, its sizes, merges
/// and frozen panes.
public struct SheetViewport: Decodable, Hashable, Sendable {
    public struct Request: Encodable, Hashable, Sendable {
        public var sheet: Int?
        public var row: Int
        public var col: Int
        public var rows: Int
        public var cols: Int

        public init(sheet: Int? = nil, row: Int, col: Int, rows: Int, cols: Int) {
            (self.sheet, self.row, self.col, self.rows, self.cols) = (sheet, row, col, rows, cols)
        }
    }

    public struct Cell: Decodable, Hashable, Sendable {
        public enum Kind: String, Decodable, Sendable { case empty, number, text, bool, error, array }
        /// A number format's repeat fill (`*c`): the character, repeated at a UTF-16 index of `text`.
        public struct RepeatFill: Decodable, Hashable, Sendable {
            public let char: String
            public let index: Int
        }
        public let row: Int
        public let col: Int
        public let text: String
        public let kind: Kind
        public let formula: Bool
        /// The number format's colour name (`Red`, `Color 10`, …); it wins over the font colour.
        public let color: String?
        public let fill: RepeatFill?
        /// An index into `styles`; `nil` is the default style.
        public let style: Int?

        private enum CodingKeys: String, CodingKey { case r, c, text, kind, formula, color, fill, style }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            row = try c.decode(Int.self, forKey: .r)
            col = try c.decode(Int.self, forKey: .c)
            text = try c.decode(String.self, forKey: .text)
            kind = try c.decode(Kind.self, forKey: .kind)
            formula = try c.decodeIfPresent(Bool.self, forKey: .formula) ?? false
            color = try c.decodeIfPresent(String.self, forKey: .color)
            fill = try c.decodeIfPresent(RepeatFill.self, forKey: .fill)
            style = try c.decodeIfPresent(Int.self, forKey: .style)
        }
    }

    public let sheet: Int
    public let name: String
    public let cells: [Cell]
    public let styles: [SheetStyle]
    public let rowHeights: [SheetSizeRun]
    public let colWidths: [SheetSizeRun]
    public let merges: [SheetRange]
    public let frozen: SheetFrozen?

    private enum CodingKeys: String, CodingKey { case sheet, name, cells, styles, rowHeights, colWidths, merges, frozen }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sheet = try c.decode(Int.self, forKey: .sheet)
        name = try c.decode(String.self, forKey: .name)
        cells = try c.decode([Cell].self, forKey: .cells)
        styles = try c.decode([SheetStyle].self, forKey: .styles)
        rowHeights = try c.decode([SheetSizeRun].self, forKey: .rowHeights)
        colWidths = try c.decode([SheetSizeRun].self, forKey: .colWidths)
        merges = try c.decode([String].self, forKey: .merges).map { a1 in
            guard let range = SheetRange(a1: a1) else {
                throw DecodingError.dataCorruptedError(forKey: .merges, in: c, debugDescription: "Not a range: \(a1)")
            }
            return range
        }
        frozen = try c.decodeIfPresent(SheetFrozen.self, forKey: .frozen)
    }

    /// The style a cell draws with, or `nil` for the default.
    public func style(of cell: Cell) -> SheetStyle? {
        cell.style.flatMap { styles.indices.contains($0) ? styles[$0] : nil }
    }
}

/// One `SS_LAYOUT` answer: what a virtualized grid needs before it reads any cells.
public struct SheetLayout: Decodable, Hashable, Sendable {
    public struct Font: Decodable, Hashable, Sendable {
        public let family: String
        public let size: Double
    }
    public let sheet: Int
    public let name: String
    public let defaultRowHeight: Double
    public let defaultColWidth: Double
    /// The workbook's default font, which styles leave out.
    public let font: Font
    /// The rectangle holding every stored cell, or `nil` for an empty sheet.
    public let used: SheetRange?
    public let frozen: SheetFrozen?
    public let showGridlines: Bool
    /// Percent.
    public let zoom: Int
    public let rightToLeft: Bool
    public let rowHeights: [SheetSizeRun]
    public let colWidths: [SheetSizeRun]
    /// More than 65,536 runs on an axis: lines past the last run take the default size.
    public let truncated: Bool
    /// R5: the sheet's charts in drawing order (each entry decoded on its own; none when absent).
    let chartList: SheetChartList?
    public var charts: [SheetChart] { chartList?.charts ?? [] }
    /// The deepest group level of the rows and of the columns (1…7) and where the summary lines sit.
    public struct Outline: Decodable, Hashable, Sendable {
        public let rows: Int
        public let cols: Int
        public let summaryBelow: Bool
        public let summaryRight: Bool
    }
    /// The sheet's outline; nil when no row or column is grouped.
    public let outline: Outline?

    private enum CodingKeys: String, CodingKey {
        case sheet, name, defaultRowHeight, defaultColWidth, font, used, frozen, showGridlines, zoom, rightToLeft, rowHeights, colWidths,
             truncated, outline
        case chartList = "charts"
    }
}

/// A sheet's tab.
public struct SheetInfo: Decodable, Hashable, Sendable {
    public enum Visibility: String, Decodable, Sendable { case visible, hidden, veryHidden }
    public enum Kind: String, Decodable, Sendable { case worksheet }
    public let name: String
    public let visibility: Visibility
    public let tabColor: SheetColor?
    public let kind: Kind
}

/// The workbook's sheets, in tab order, and the active one's index.
public struct SheetList: Decodable, Hashable, Sendable {
    public let sheets: [SheetInfo]
    public let active: Int
}

/// What opening or saving a workbook kept, will drop, or will change (src/shared/sheets/warnings.md).
public struct SheetWarning: Decodable, Hashable, Sendable {
    public enum Effect: String, Sendable {
        /// Preserved but not active (macros that don't run, links that aren't refreshed).
        case kept
        /// Content a save removes.
        case dropped
        /// Content a save alters without removing it.
        case changed
    }

    /// Stable; localize by it. Unknown upstream warnings are `other`.
    public let code: String
    /// The engine's English text, unchanged since R2.
    public let message: String
    public let effect: Effect
    /// The sheet (by name) or package part the warning is about, when it names one.
    public let part: String?
    /// A short English noun phrase for a list such as "Saving will remove: …".
    public let summary: String?

    public init(code: String, message: String, effect: Effect, part: String? = nil, summary: String? = nil) {
        self.code = code
        self.message = message
        self.effect = effect
        self.part = part
        self.summary = summary
    }

    private enum Keys: String, CodingKey { case code, message, effect, part, summary }

    /// An effect this build doesn't know reads as `dropped`, so it is never taken as harmless.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        code = try c.decode(String.self, forKey: .code)
        message = try c.decode(String.self, forKey: .message)
        effect = Effect(rawValue: try c.decode(String.self, forKey: .effect)) ?? .dropped
        part = try c.decodeIfPresent(String.self, forKey: .part)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
    }

    /// The code of the CSV save note the R2 editors explain with their own note.
    public static let csvFormulasAsValues = "csv_formulas_as_values"
}

extension Array where Element == SheetWarning {
    /// The R2 list of strings: every message but `csv_formulas_as_values`, which the R2 editors
    /// already explain themselves. The R2 UI reads warnings through this until it uses `effect`.
    public var messages: [String] {
        filter { $0.code != SheetWarning.csvFormulasAsValues }.map(\.message)
    }

    /// The warnings whose content a save removes (user decision U-3: "Saving will remove: …").
    public var dropped: [SheetWarning] { filter { $0.effect == .dropped } }
}
