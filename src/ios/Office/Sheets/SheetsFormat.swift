import Foundation

// R3 Part 2 (R3d): the formatting rules of the Sheets screen that don't need the engine: the active
// cell's format read from `cell.get`, the format commands and their params, points × 4/3, the
// number format categories with the device locale's currency and accounting codes, the merge
// check, and the wide ribbon's tabs, groups and controls. Android: SheetFormat.kt.

/// The active cell's format, as the format sheet and the ribbon show it ("Format state"). The
/// toggles, the font, the alignment, wrap and the number format come from GridCraft's own style
/// (`cell.get`'s `style`); the colours come from the viewport, which resolves theme colours.
struct SheetCellFormat: Equatable {
    enum Horizontal: Equatable { case general, left, center, right, other }
    enum Vertical: Equatable { case top, middle, bottom, other }

    var bold = false
    var italic = false
    var underline = false
    var strike = false
    /// The font family; nil when the cell has none (the workbook's default).
    var font: String?
    /// Points; nil for the default.
    var size: Double?
    /// `RRGGBB`; nil is automatic.
    var color: String?
    /// `RRGGBB`; nil is no fill.
    var fill: String?
    var horizontal = Horizontal.general
    var vertical = Vertical.bottom
    var wrap = false
    /// The number format code ("General" by default).
    var numberCode = "General"
    /// The cell is in a merge.
    var merged = false

    static let plain = SheetCellFormat()

    /// `RRGGBB` for a colour.
    static func hex(_ color: SheetColor) -> String { String(format: "%06X", color.rgb & 0xFF_FFFF) }

    /// This format with the viewport's resolved colours for the cell (nil: none).
    func withColors(font: SheetColor?, fill: SheetColor?) -> SheetCellFormat {
        var format = self
        format.color = font.map(Self.hex)
        format.fill = fill.map(Self.hex)
        return format
    }

    /// `cell.get`'s answer (`{style, merge, …}`): GridCraft's Style as serde writes it,
    /// `{"font": {"name", "size", "bold", "italic", "underline": "None"|"Single"|…, "strike"},
    /// "align": {"h": "General"|"Left"|…, "v": "Bottom"|…, "wrap"}, "num_fmt": "0.00"}`.
    static func of(_ result: [String: Any]?) -> SheetCellFormat {
        let merged = result.map { $0["merge"] != nil && !($0["merge"] is NSNull) } ?? false
        guard let style = result?["style"] as? [String: Any] else { return SheetCellFormat(merged: merged) }
        let font = style["font"] as? [String: Any]
        let align = style["align"] as? [String: Any]
        var format = SheetCellFormat()
        format.bold = font?["bold"] as? Bool ?? false
        format.italic = font?["italic"] as? Bool ?? false
        format.underline = (font?["underline"] as? String).map { $0 != "None" } ?? false
        format.strike = font?["strike"] as? Bool ?? false
        format.font = (font?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        format.size = (font?["size"] as? NSNumber)?.doubleValue
        switch align?["h"] as? String ?? "General" {
        case "General": format.horizontal = .general
        case "Left": format.horizontal = .left
        case "Center": format.horizontal = .center
        case "Right": format.horizontal = .right
        default: format.horizontal = .other
        }
        switch align?["v"] as? String ?? "Bottom" {
        case "Bottom": format.vertical = .bottom
        case "Top": format.vertical = .top
        case "Center": format.vertical = .middle
        default: format.vertical = .other
        }
        format.wrap = align?["wrap"] as? Bool ?? false
        if let code = style["num_fmt"] as? String, !code.isEmpty { format.numberCode = code }
        format.merged = merged
        return format
    }
}

/// The active cell's value from `cell.get`, for the Number examples.
enum SheetCellValue: Equatable {
    case number(Double)
    case text(String)

    /// `cell.get`'s `value`: a number, text, or a boolean (shown as `TRUE` / `FALSE`); nil when empty.
    init?(_ value: Any?) {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .text(number.boolValue ? "TRUE" : "FALSE")
            } else {
                self = .number(number.doubleValue)
            }
        } else if let text = value as? String {
            self = .text(text)
        } else {
            return nil
        }
    }
}

/// A format change for the selection: the command id and params editing-commands.md gives it.
struct SheetFormatCommand: Equatable {
    var id: String
    var params: [String: AnyHashable]
}

/// The format commands (editing-commands.md: Font, Fill and borders, Alignment, Number formats,
/// Rows and columns).
enum SheetFormats {
    enum Toggle: String, CaseIterable {
        case bold, italic, underline, strike, wrap

        var command: String {
            switch self {
            case .bold: "home.bold"
            case .italic: "home.italic"
            case .underline: "home.underline"
            case .strike: "home.strikethrough"
            case .wrap: "home.wrapText"
            }
        }

        func isOn(_ format: SheetCellFormat) -> Bool {
            switch self {
            case .bold: format.bold
            case .italic: format.italic
            case .underline: format.underline
            case .strike: format.strike
            case .wrap: format.wrap
            }
        }
    }

    enum Align: String, CaseIterable {
        case left, center, right, top, middle, bottom

        var command: String {
            switch self {
            case .left: "home.alignLeft"
            case .center: "home.alignCenter"
            case .right: "home.alignRight"
            case .top: "home.alignTop"
            case .middle: "home.alignMiddle"
            case .bottom: "home.alignBottom"
            }
        }

        func isOn(_ format: SheetCellFormat) -> Bool {
            switch self {
            case .left: format.horizontal == .left
            case .center: format.horizontal == .center
            case .right: format.horizontal == .right
            case .top: format.vertical == .top
            case .middle: format.vertical == .middle
            case .bottom: format.vertical == .bottom
            }
        }
    }

    /// The border presets the format sheet offers (`home.borders`' `preset`).
    enum Border: String, CaseIterable {
        case all, outside, none, bottom, top, left, right
        var preset: String { rawValue }
    }

    /// A toggle sets the whole `range` to the opposite of the active cell's state, as Excel does.
    static func toggle(_ toggle: Toggle, range: String, format: SheetCellFormat) -> SheetFormatCommand {
        SheetFormatCommand(id: toggle.command, params: ["range": range, "on": !toggle.isOn(format)])
    }

    static func align(_ align: Align, range: String) -> SheetFormatCommand {
        SheetFormatCommand(id: align.command, params: ["range": range])
    }

    static func fontName(range: String, name: String) -> SheetFormatCommand {
        SheetFormatCommand(id: "home.fontName", params: ["range": range, "name": name])
    }

    static func fontSize(range: String, points: Double) -> SheetFormatCommand {
        SheetFormatCommand(id: "home.fontSize", params: ["range": range, "size": points])
    }

    /// `rgb` `RRGGBB`, or nil for automatic.
    static func fontColor(range: String, rgb: String?) -> SheetFormatCommand {
        SheetFormatCommand(id: "home.fontColor", params: ["range": range, "color": rgb.map { "#" + $0 } ?? "auto"])
    }

    /// `rgb` `RRGGBB`, or nil for no fill.
    static func fillColor(range: String, rgb: String?) -> SheetFormatCommand {
        SheetFormatCommand(id: "home.fillColor", params: ["range": range, "color": rgb.map { "#" + $0 } ?? "none"])
    }

    static func borders(range: String, border: Border) -> SheetFormatCommand {
        SheetFormatCommand(id: "home.borders", params: ["range": range, "preset": border.preset])
    }

    static func merge(range: String) -> SheetFormatCommand { SheetFormatCommand(id: "home.mergeCells", params: ["range": range]) }

    static func unmerge(range: String) -> SheetFormatCommand { SheetFormatCommand(id: "home.unmergeCells", params: ["range": range]) }

    /// GridCraft's size unit is 1/96 inch: the UI's points × 4/3, rounded to hundredths.
    static func modelUnits(_ points: Double) -> Double { (points * 4 / 3 * 100).rounded() / 100 }

    static func rowHeight(rows: String, points: Double) -> SheetFormatCommand {
        SheetFormatCommand(id: "home.rowHeight", params: ["rows": rows, "height": modelUnits(points)])
    }

    static func columnWidth(cols: String, points: Double) -> SheetFormatCommand {
        SheetFormatCommand(id: "home.columnWidth", params: ["cols": cols, "width": modelUnits(points)])
    }

    static func autofitRows(_ rows: String) -> SheetFormatCommand { SheetFormatCommand(id: "home.autofitRowHeight", params: ["rows": rows]) }

    static func autofitColumns(_ cols: String) -> SheetFormatCommand { SheetFormatCommand(id: "home.autofitColumnWidth", params: ["cols": cols]) }

    /// Row heights and column widths the UI accepts, in points (Excel's limits: 409 pt rows, 255
    /// characters ≈ 1,790 pt columns).
    static let rowPoints: ClosedRange<Double> = 0...409
    static let columnPoints: ClosedRange<Double> = 0...1790

    /// A typed size in points ("18", "18.5", "18,5"), or nil when it isn't one or is out of `range`.
    static func parsePoints(_ text: String, range: ClosedRange<Double>) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              !value.isNaN, range.contains(value) else { return nil }
        return value
    }

    /// Points as the UI shows them: "15", "15.75".
    static func pointsText(_ points: Double) -> String {
        let rounded = (points * 100).rounded() / 100
        if rounded == rounded.rounded(.down) { return String(Int(rounded)) }
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        formatter.minimumIntegerDigits = 1
        return formatter.string(from: NSNumber(value: rounded)) ?? String(rounded)
    }

    /// Fill colours for the swatches (Excel's light fills); nil is No Fill.
    static var fills: [(name: String, hex: String?)] {
        [
            (AppLocalized("None"), nil), (AppLocalized("Yellow"), "FFFF00"), (AppLocalized("Peach"), "FCE4D6"),
            (AppLocalized("Light Green"), "E2EFDA"), (AppLocalized("Light Blue"), "DDEBF7"), (AppLocalized("Lavender"), "EDE7F6"),
            (AppLocalized("Light Gray"), "D9D9D9"), (AppLocalized("Red"), "C00000"), (AppLocalized("Blue"), "4472C4"),
        ]
    }
}

/// Number formats ("Number formats"): the categories, the params each sends, the device locale's
/// currency and accounting codes (always built here), the code each category's example uses,
/// and the category a code belongs to.
enum SheetNumberFormats {
    /// R5 wave 2: a refused Custom code's `reason` (editing-commands.md "Checked codes") as a short
    /// message; nil for a reason this build doesn't know (the engine's words show then).
    static func refusal(_ reason: String?) -> String? {
        switch reason {
        case "empty": AppLocalized("Enter a format code.")
        case "unclosed_quote": AppLocalized("A quotation mark isn't closed.")
        case "unclosed_bracket": AppLocalized("A [ isn't closed with ].")
        case "bad_escape": AppLocalized("The code ends with \\, * or _ and nothing after it.")
        case "sections": AppLocalized("A format has at most four sections, separated by ;.")
        case "unknown_token": AppLocalized("The code has letters that aren't a format. Put text in quotes, such as 0 \"kg\".")
        default: nil
        }
    }

    enum Category: String, CaseIterable {
        case general, number, currency, accounting, percent, date, time, text, custom

        var title: String {
            switch self {
            case .general: AppLocalized("General")
            case .number: AppLocalized("Number (number format)")
            case .currency: AppLocalized("Currency")
            case .accounting: AppLocalized("Accounting")
            case .percent: AppLocalized("Percent")
            case .date: AppLocalized("Date")
            case .time: AppLocalized("Time")
            case .text: AppLocalized("Text")
            case .custom: AppLocalized("Custom (number format)")
            }
        }
    }

    /// A locale's currency: its `symbol`, before (`prefix`) or after the number, with or without a
    /// `space`, and its `decimals`.
    struct Money: Equatable {
        var symbol: String
        var prefix: Bool
        var space: Bool
        var decimals: Int
    }

    static let usDollar = Money(symbol: "$", prefix: true, space: false, decimals: 2)

    /// The locale's currency symbol and its position, from the locale's own currency pattern.
    static func money(_ locale: Locale) -> Money {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        guard let symbol = formatter.currencySymbol, !symbol.trimmingCharacters(in: .whitespaces).isEmpty, symbol != "¤" else { return usDollar }
        let pattern = String(formatter.positiveFormat.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        let characters = Array(pattern)
        guard let sign = characters.firstIndex(of: "¤"),
              let digit = characters.firstIndex(where: { $0 == "#" || $0 == "0" }),
              let lastDigit = characters.lastIndex(where: { $0 == "#" || $0 == "0" }) else { return usDollar }
        let prefix = sign < digit
        let between = prefix ? characters[(sign + 1)..<digit] : characters[(lastDigit + 1)..<max(lastDigit + 1, sign)]
        let space = between.contains { $0.isWhitespace || $0 == "\u{00A0}" || $0 == "\u{202F}" }
        let decimals = min(4, max(0, formatter.maximumFractionDigits))
        return Money(symbol: symbol, prefix: prefix, space: space, decimals: decimals)
    }

    private static func quoted(_ symbol: String) -> String { "\"" + symbol.replacingOccurrences(of: "\"", with: "") + "\"" }

    private static func number(_ decimals: Int) -> String { decimals <= 0 ? "#,##0" : "#,##0." + String(repeating: "0", count: decimals) }

    /// Currency: `"$"#,##0.00`, `#,##0.00 "€"`, `"￥"#,##0`.
    static func currencyCode(_ money: Money) -> String {
        let n = number(money.decimals), s = quoted(money.symbol), gap = money.space ? " " : ""
        return money.prefix ? s + gap + n : n + gap + s
    }

    /// Accounting, as Excel writes it for the locale: the symbol at the cell's edge before the
    /// number (`_("$"* #,##0.00_);_("$"* (#,##0.00);_("$"* "-"??_);_(@_)`), or after it
    /// (`_-* #,##0.00 "€"_-;…`).
    static func accountingCode(_ money: Money) -> String {
        let n = number(money.decimals), s = quoted(money.symbol)
        let dash = "\"-\"" + String(repeating: "?", count: money.decimals)
        if money.prefix {
            return "_(\(s)* \(n)_);_(\(s)* (\(n));_(\(s)* \(dash)_);_(@_)"
        }
        let gap = money.space ? " " : ""
        return "_-* \(n)\(gap)\(s)_-;-* \(n)\(gap)\(s)_-;_-* \(dash)\(gap)\(s)_-;_-@_-"
    }

    /// `home.numberFormat`'s params for `category` on `range`; `custom` is Custom's code, as typed.
    static func params(_ category: Category, range: String, money: Money, custom: String? = nil) -> [String: AnyHashable] {
        switch category {
        case .general: ["range": range, "format": "General"]
        case .number: ["range": range, "format": "Number"]
        case .currency: ["range": range, "code": currencyCode(money)]
        case .accounting: ["range": range, "code": accountingCode(money)]
        case .percent: ["range": range, "format": "Percentage"]
        case .date: ["range": range, "format": "Short Date"]
        case .time: ["range": range, "format": "Time"]
        case .text: ["range": range, "format": "Text"]
        case .custom: ["range": range, "code": custom ?? ""]
        }
    }

    /// The code a category's example is drawn with (`SS_FORMAT`), the same code the command sets;
    /// Custom: `current`.
    static func exampleCode(_ category: Category, money: Money, current: String) -> String {
        switch category {
        case .general: "General"
        case .number: "0.00"
        case .currency: currencyCode(money)
        case .accounting: accountingCode(money)
        case .percent: "0.00%"
        case .date: "m/d/yyyy"
        case .time: "[$-F400]h:mm:ss AM/PM"
        case .text: "@"
        case .custom: current
        }
    }

    /// Whether a category formats numbers only (text gets General, Text and Custom examples).
    static func isNumeric(_ category: Category) -> Bool { ![.general, .text, .custom].contains(category) }

    private static let plainNumber = try! Regex("[-(]?[#0,]*0(\\.0+)?\\)?")
    private static let percent = try! Regex("[#0,]*0(\\.0+)?%")
    private static let quotedText = try! Regex("\"[^\"]*\"")
    private static let bracketed = try! Regex("\\[[^\\]]*\\]")
    private static let escaped = try! Regex("\\\\.")
    private static let padding = try! Regex("_.")
    private static let repeatFill = try! Regex("\\*.")

    /// The category a cell's `code` shows as, as Excel files it: the codes this editor sets, then
    /// by the shape of the code's first section (the positive numbers), with colours (`[Red]`),
    /// padding (`_)`), escapes (`\x`) and repeat fills (`*x`) taken out, so `#,##0.00;[Red]-#,##0.00`
    /// is Number and `"€"#,##0.00;[Red]-"€"#,##0.00` is Currency. Anything else is Custom.
    static func category(_ code: String, money: Money) -> Category {
        let c = code.trimmingCharacters(in: .whitespaces)
        if c.isEmpty || c.caseInsensitiveCompare("General") == .orderedSame { return .general }
        if c == "@" { return .text }
        if c == currencyCode(money) { return .currency }
        if c == accountingCode(money) { return .accounting }
        let first = firstSection(c)
        let hasDigits = first.contains("0") || first.contains("#")
        // Accounting pads the symbol to the cell's edge with a repeat fill (`* `) and starts with `_(` or `_-`.
        if hasDigits, c.hasPrefix("_(") || c.hasPrefix("_-") || first.replacing(quotedText, with: "").contains(repeatFill) {
            return .accounting
        }
        let symbol = first.contains("\"") || first.contains("[$")
        let bare = first.replacing(quotedText, with: "").replacing(bracketed, with: "").replacing(escaped, with: "")
            .replacing(padding, with: "").replacing(repeatFill, with: "").trimmingCharacters(in: .whitespaces)
        let lower = bare.lowercased()
        if symbol, hasDigits, (try? plainNumber.wholeMatch(in: lower)) != nil { return .currency }
        if (try? plainNumber.wholeMatch(in: lower)) != nil { return .number }
        if (try? percent.wholeMatch(in: lower)) != nil { return .percent }
        if lower.contains("h") || lower.contains("s") { return .time }
        if lower.contains("y") || lower.contains("d") || lower.contains("m") { return .date }
        return .custom
    }

    /// A code's first section: up to the first `;` outside quotes and escapes.
    static func firstSection(_ code: String) -> String {
        var quoted = false, escape = false
        var result = ""
        for ch in code {
            if escape {
                escape = false
            } else if ch == "\\" {
                escape = true
            } else if ch == "\"" {
                quoted.toggle()
            } else if ch == ";" && !quoted {
                return result
            }
            result.append(ch)
        }
        return result
    }

    /// `SS_FORMAT`'s input: `value` (a number, or text) drawn with `code` in `locale`'s conventions.
    static func formatRequest(_ value: SheetCellValue, code: String, locale: Data) -> Data {
        var request: [String: Any] = ["code": code]
        switch value {
        case .number(let number): request["value"] = number
        case .text(let text): request["value"] = ["text": text]
        }
        if let json = try? JSONSerialization.jsonObject(with: locale) as? [String: Any], !json.isEmpty { request["locale"] = json }
        return (try? JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])) ?? Data()
    }
}

/// Merging keeps only the upper-left value (editing-commands.md, Alignment): whether a merge would
/// drop others.
enum SheetMerge {
    /// At most this many cells per viewport read.
    static let maxCells = 10_000

    /// The parts of `range` that can hold values (its overlap with `used`), in reads of at most
    /// `maxCells` cells.
    static func reads(_ range: SheetRange, used: SheetRange?) -> [SheetRange] {
        guard let used else { return [] }
        let top = max(range.row, used.row), left = max(range.col, used.col)
        let bottom = min(range.row + range.rows, used.row + used.rows), right = min(range.col + range.cols, used.col + used.cols)
        guard bottom > top, right > left else { return [] }
        let area = SheetRange(row: top, col: left, rows: bottom - top, cols: right - left)
        var out: [SheetRange] = []
        let colsPerRead = min(area.cols, maxCells)
        let rowsPerRead = max(1, maxCells / colsPerRead)
        var c = area.col
        while c < area.col + area.cols {
            let cols = min(colsPerRead, area.col + area.cols - c)
            var r = area.row
            while r < area.row + area.rows {
                let rows = min(rowsPerRead, area.row + area.rows - r)
                out.append(SheetRange(row: r, col: c, rows: rows, cols: cols))
                r += rows
            }
            c += cols
        }
        return out
    }

    /// Whether any of `cells` in `range`, other than its upper-left one, holds a value or a formula.
    static func losesValues(_ range: SheetRange, cells: [SheetViewport.Cell]) -> Bool {
        cells.contains { cell in
            (cell.kind != .empty || cell.formula)
                && cell.row >= range.row && cell.row < range.row + range.rows && cell.col >= range.col && cell.col < range.col + range.cols
                && !(cell.row == range.row && cell.col == range.col)
        }
    }
}

/// The wide ribbon ("Wide windows: the ribbon"; tabs by the user's decision of 2026-10-13):
/// Docs-style tabs, Home, Cells and Data, each a row of groups. Every control is bound to the
/// command ids of editing-commands.md it runs, and is enabled when one of them is enabled in
/// `SS_COMMANDS` (a menu's items each follow their own). Each control has a declared `width`
/// (points, as Android's dp) the screen draws it at, so `OfficeRibbonFit` decides here what the
/// screen shows: every tab fits in one row at 960 pt, and collapses into More below that.
enum SheetRibbon {
    enum Tab: String, CaseIterable, Hashable {
        case home, cells, data
        /// GridCraft v0.20.0's tools: Quick Analysis totals, auditing, outlines, Pick from List, Move Cells and Solver.
        case analyze

        var title: String {
            switch self {
            case .home: AppLocalized("Home (Format tab)")
            case .cells: AppLocalized("Cells")
            case .data: AppLocalized("Data")
            case .analyze: AppLocalized("Analyze")
            }
        }
    }

    enum Group: Hashable {
        case clipboard, font, alignment, number, rows, columns, sheets, size, sortFilter, fill, clear, insert
        case analysis, audit, structure, solve
    }

    /// Docs' 44 pt button, a 48 pt icon menu, Docs' 56 pt swatch button, a 72 pt labelled button.
    /// The font and size fields are at least `fontField` and `sizeField` wide and grow with their
    /// text (a long font name, large text); the ribbon measures what it draws and OfficeRibbonFit
    /// decides from that.
    static let button = 44.0
    static let menu = 48.0
    static let swatch = 56.0
    static let labelled = 72.0
    static let fontField = 100.0
    static let sizeField = 64.0

    enum Tool: String, CaseIterable, Hashable {
        // Home
        case cut, copy, paste, font, size, bold, italic, underline, fontColor = "color", fillColor = "fillcolor", borders, align, merge
        case numberFormat = "number"
        // Cells
        case insertRows = "insertrows", deleteRows = "deleterows", insertColumns = "insertcolumns", deleteColumns = "deletecolumns"
        case insertSheet = "insertsheet", deleteSheet = "deletesheet"
        case rowHeight = "rowheight", columnWidth = "columnwidth", autofitRows = "autofitrows", autofitColumns = "autofitcolumns"
        // Data
        case sortAscending = "sortascending", sortDescending = "sortdescending", filter
        case fillDown = "filldown", fillRight = "fillright", fillSeries = "fillseries"
        case clearContents = "clearcontents", clearFormats = "clearformats", clearAll = "clearall"
        /// R5 wave 2: Insert ▾, a menu with Chart… and PivotTable… (one menu, as Android's).
        case insert
        // Analyze
        /// Totals… (Quick Analysis) and Text to Numbers.
        case totals, toNumbers = "tonumbers"
        /// Precedents ▾ and Dependents ▾: Trace (arrows on the grid) and Go To (select them).
        case precedents, dependents
        case traceError = "traceerror", removeArrows = "removearrows"
        /// Outline… (group, ungroup, levels) and Pick from List (a list validation's entries, with search).
        case outline, pickList = "picklist"
        case moveCells = "movecells", solver

        /// The command ids the control runs.
        var commands: [String] {
            switch self {
            case .cut: ["edit.cut"]
            case .copy: ["edit.copy"]
            /// Paste ▾: Paste and Paste Values, as Excel's Paste split button.
            case .paste: ["edit.paste", "edit.pasteSpecial"]
            case .font: ["home.fontName"]
            case .size: ["home.fontSize"]
            case .bold: ["home.bold"]
            case .italic: ["home.italic"]
            /// Underline ▾: Underline and Strikethrough (Excel keeps strikethrough off its ribbon).
            case .underline: ["home.underline", "home.strikethrough"]
            case .fontColor: ["home.fontColor"]
            case .fillColor: ["home.fillColor"]
            case .borders: ["home.borders"]
            /// Align ▾: left, center, right, top, middle, bottom and Wrap Text.
            case .align: ["home.alignLeft", "home.alignCenter", "home.alignRight", "home.alignTop", "home.alignMiddle", "home.alignBottom", "home.wrapText"]
            case .merge: ["home.mergeCells", "home.unmergeCells"]
            case .numberFormat: ["home.numberFormat"]
            case .insertRows: ["home.insertRows"]
            case .deleteRows: ["home.deleteRows"]
            case .insertColumns: ["home.insertColumns"]
            case .deleteColumns: ["home.deleteColumns"]
            case .insertSheet: ["home.insertSheet"]
            case .deleteSheet: ["home.deleteSheet"]
            case .rowHeight: ["home.rowHeight"]
            case .columnWidth: ["home.columnWidth"]
            case .autofitRows: ["home.autofitRowHeight"]
            case .autofitColumns: ["home.autofitColumnWidth"]
            case .sortAscending: ["data.sortAscending"]
            case .sortDescending: ["data.sortDescending"]
            case .filter: ["data.filter"]
            case .fillDown: ["edit.fillDown"]
            case .fillRight: ["edit.fillRight"]
            /// R5: Fill › Series… opens the Fill Series dialog.
            case .fillSeries: ["edit.fillSeries"]
            case .clearContents: ["edit.clearContents"]
            case .clearFormats: ["edit.clearFormats"]
            case .clearAll: ["edit.clearAll"]
            case .insert: ["insert.chart", "insert.pivotTable"]
            case .totals: ["analysis.addTotal"]
            case .toNumbers: ["formulas.convertToNumber"]
            case .precedents: ["formulas.tracePrecedents", "formulas.selectPrecedents"]
            case .dependents: ["formulas.traceDependents", "formulas.selectDependents"]
            case .traceError: ["formulas.traceError"]
            case .removeArrows: ["formulas.removeArrows"]
            case .outline: ["data.group", "data.ungroup", "data.hideDetail", "data.showDetail", "data.showLevels", "data.outlineSettings"]
            case .pickList: ["data.validationList"]
            case .moveCells: ["range.move"]
            case .solver: ["data.solver", "data.solverSaveModel", "data.solverLoadModel", "data.solverReset", "data.solverReport"]
            }
        }

        /// The declared width, points.
        var width: Double {
            switch self {
            case .cut, .copy, .bold, .italic: SheetRibbon.button
            case .paste, .underline, .borders, .align, .merge, .numberFormat, .insert: SheetRibbon.menu
            case .fontColor, .fillColor: SheetRibbon.swatch
            case .font: SheetRibbon.fontField
            case .size: SheetRibbon.sizeField
            default: SheetRibbon.labelled
            }
        }

        /// The accessibility identifier.
        var id: String { "sheets.ribbon." + rawValue }
    }

    /// History isn't in the ribbon: Undo and Redo are in the top bar at every width.
    static let tabs: [(tab: Tab, groups: [(group: Group, tools: [Tool])])] = [
        (.home, [
            (.clipboard, [.cut, .copy, .paste]),
            (.font, [.font, .size, .bold, .italic, .underline, .fontColor, .fillColor, .borders]),
            (.alignment, [.align, .merge]),
            (.number, [.numberFormat]),
        ]),
        (.cells, [
            (.rows, [.insertRows, .deleteRows]),
            (.columns, [.insertColumns, .deleteColumns]),
            (.sheets, [.insertSheet, .deleteSheet]),
            (.size, [.rowHeight, .columnWidth, .autofitRows, .autofitColumns]),
        ]),
        (.data, [
            (.sortFilter, [.sortAscending, .sortDescending, .filter]),
            (.fill, [.fillDown, .fillRight, .fillSeries]),
            (.clear, [.clearContents, .clearFormats, .clearAll]),
            (.insert, [.insert]),
        ]),
        (.analyze, [
            (.analysis, [.totals, .toNumbers]),
            (.audit, [.precedents, .dependents, .traceError, .removeArrows]),
            (.structure, [.outline, .pickList]),
            (.solve, [.moveCells, .solver]),
        ]),
    ]

    /// A tab's groups of tools.
    static func groups(_ tab: Tab) -> [[Tool]] {
        tabs.first { $0.tab == tab }?.groups.map(\.tools) ?? []
    }

    /// A tab's groups' declared item widths, as `OfficeRibbonFit.fit` takes them.
    static func widths(_ tab: Tab) -> [[Double]] { groups(tab).map { $0.map(\.width) } }

    /// The ribbon row's horizontal padding, both sides (Docs' `OfficeRibbon.sideInset` twice).
    static let rowPadding = 32.0

    /// The formats a menu control holds that show an on state on the control itself (R5): Underline ▾
    /// holds Underline and Strikethrough, Alignment ▾ holds Wrap Text.
    static func onToggles(_ tool: Tool) -> [SheetFormats.Toggle] {
        switch tool {
        case .underline: [.underline, .strike]
        case .align: [.wrap]
        default: []
        }
    }

    /// Whether the control shows as on: one of its toggles is on in the active cell.
    static func isOn(_ tool: Tool, _ format: SheetCellFormat) -> Bool {
        onToggles(tool).contains { $0.isOn(format) }
    }

    /// What VoiceOver reads as the control's value: the names of its toggles that are on ("" when none).
    static func onWords(_ tool: Tool, _ format: SheetCellFormat) -> String {
        SheetsDroppedList.joined(onToggles(tool).filter { $0.isOn(format) }.map(SheetsFormatWords.toggle))
    }

    /// A control is enabled when any of its commands is.
    static func enabled(_ tool: Tool, _ commands: SheetsCommandState) -> Bool {
        tool.commands.contains(where: commands.isEnabled)
    }
}
