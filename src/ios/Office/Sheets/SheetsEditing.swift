import Foundation
import UIKit
import UniformTypeIdentifiers

// The editing rules of the Sheets screen (R3 Part 1) that don't need the engine: the selection's
// A1 forms, U-3's list, Edit a Copy's format, the one-sheet rule of CSV, the menu's items and
// their enabled states, the clipboard's two representations, and the sheet-name reasons.
// Android: SheetsEditing.kt.

/// The selected rectangle and its active cell. Whole rows span every column, and whole columns
/// every row.
struct SheetSelection: Equatable {
    var active: SheetCell
    var range: SheetRange

    init(active: SheetCell, range: SheetRange) {
        self.active = active
        self.range = range
    }

    /// One cell (or the merge holding it).
    init(cell: SheetCell, merge: SheetRange? = nil) {
        active = merge.map { SheetCell(row: $0.row, col: $0.col) } ?? cell
        range = merge ?? SheetRange(row: cell.row, col: cell.col, rows: 1, cols: 1)
    }

    /// Rows `first...last` (either order), every column; the active cell is the first one.
    static func rows(_ first: Int, _ last: Int) -> SheetSelection {
        let top = min(first, last), bottom = max(first, last)
        return SheetSelection(active: SheetCell(row: top, col: 0), range: SheetRange(row: top, col: 0, rows: bottom - top + 1, cols: SheetLimits.cols))
    }

    /// Columns `first...last` (either order), every row; the active cell is the first one.
    static func columns(_ first: Int, _ last: Int) -> SheetSelection {
        let left = min(first, last), right = max(first, last)
        return SheetSelection(active: SheetCell(row: 0, col: left), range: SheetRange(row: 0, col: left, rows: SheetLimits.rows, cols: right - left + 1))
    }

    var wholeRows: Bool { range.col == 0 && range.cols >= SheetLimits.cols }
    var wholeColumns: Bool { range.row == 0 && range.rows >= SheetLimits.rows }
    var isSingleCell: Bool { range.rows == 1 && range.cols == 1 }

    /// `A1`, `A1:C3`; whole rows and columns too (the engine reads `A1:XFD3` as `1:3`).
    var a1: String { Self.a1(range) }

    /// How the selection reads: `B2`, `B2:D4`, `2:3` (whole rows) or `B:D` (whole columns).
    var name: String {
        if wholeColumns { return columnsA1 }
        if wholeRows { return rowsA1 }
        return a1
    }

    /// `2:3`, the rows a row command takes.
    var rowsA1: String { "\(range.row + 1):\(range.row + range.rows)" }

    /// `B:D`, the columns a column command takes.
    var columnsA1: String { SheetCell.columnName(range.col) + ":" + SheetCell.columnName(range.col + range.cols - 1) }

    static func a1(_ range: SheetRange) -> String {
        let start = SheetCell(row: range.row, col: range.col)
        let end = SheetCell(row: range.row + range.rows - 1, col: range.col + range.cols - 1)
        return start == end ? start.a1 : start.a1 + ":" + end.a1
    }

    /// The range grown until no merge crosses its edge (a selection over a merge covers it whole).
    static func covering(_ range: SheetRange, merges: [SheetRange]) -> SheetRange {
        var result = range
        var grew = true
        while grew {
            grew = false
            for merge in merges {
                let meets = merge.row < result.row + result.rows && merge.row + merge.rows > result.row
                    && merge.col < result.col + result.cols && merge.col + merge.cols > result.col
                guard meets else { continue }
                let top = min(result.row, merge.row), left = min(result.col, merge.col)
                let bottom = max(result.row + result.rows, merge.row + merge.rows)
                let right = max(result.col + result.cols, merge.col + merge.cols)
                let grown = SheetRange(row: top, col: left, rows: bottom - top, cols: right - left)
                if grown != result {
                    result = grown
                    grew = true
                }
            }
        }
        return result
    }

    /// The fill handle's target: the source grown down or right (whichever the drag went further)
    /// to reach `cell`; nil when the drag stays inside the source or goes up or left.
    static func fillTarget(source: SheetRange, to cell: SheetCell) -> SheetRange? {
        let down = cell.row - (source.row + source.rows - 1)
        let right = cell.col - (source.col + source.cols - 1)
        guard down > 0 || right > 0 else { return nil }
        if down >= right {
            return SheetRange(row: source.row, col: source.col, rows: source.rows + down, cols: source.cols)
        }
        return SheetRange(row: source.row, col: source.col, rows: source.rows, cols: source.cols + right)
    }
}

/// U-3, "warn once, then edit": what a save of this open file removes.
enum SheetsDroppedList {
    /// GridCraft's code for a VBA project it kept without running (warnings.md).
    static let macrosKept = "macros_kept"

    /// The save warning that leaves a VBA project out of an `.xlsx`.
    static let macrosLeftOut = "macros_left_out"

    /// What a save of this open file removes, by warning code: each `dropped` warning (its
    /// `summary`, deduplicated, in the engine's order), plus `macros_left_out` for a macro
    /// workbook that saves as `.xlsx`, unless a dropped macro warning already lists them.
    static func entries(warnings: [SheetWarning], fileExtension: String) -> [(code: String, summary: String)] {
        var list: [(code: String, summary: String)] = []
        for warning in warnings where warning.effect == .dropped {
            let summary = summary(of: warning)
            if !list.contains(where: { $0.summary == summary }) { list.append((warning.code, summary)) }
        }
        let macrosListed = warnings.contains { $0.effect == .dropped && $0.code.hasPrefix("macros_") }
        if isMacroWorkbook(warnings), SheetsDocumentModel.saveFormat(ofExtension: fileExtension) != "xlsm", !macrosListed {
            list.append((macrosLeftOut, AppLocalized("Macros")))
        }
        return list
    }

    /// U-3's list: the entries' summaries.
    static func build(warnings: [SheetWarning], fileExtension: String) -> [String] {
        entries(warnings: warnings, fileExtension: fileExtension).map(\.summary)
    }

    /// The codes U-3 already told the user about (every dropped warning's, and `macros_left_out`
    /// when listed), so a save's note never repeats them, in any language.
    static func codes(warnings: [SheetWarning], fileExtension: String) -> Set<String> {
        Set(warnings.filter { $0.effect == .dropped }.map(\.code)).union(entries(warnings: warnings, fileExtension: fileExtension).map(\.code))
    }

    /// The warning's short noun phrase in the app's language, by code (warnings.md); the engine's
    /// English summary for a code the table doesn't list, and its message when an older engine sent none.
    static func summary(of warning: SheetWarning) -> String {
        let summary = warning.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if summary.isEmpty { return warning.message }
        return SheetWarningText.summary(code: warning.code) ?? summary
    }

    /// Items of a list in a sentence, joined the language's way ("、" in Japanese and Chinese).
    static func joined(_ items: [String]) -> String {
        items.joined(separator: AppLocalized("list separator"))
    }

    /// A workbook holding a VBA project.
    static func isMacroWorkbook(_ warnings: [SheetWarning]) -> Bool {
        warnings.contains { $0.code == macrosKept }
    }

    /// The format Edit a Copy saves: the source's own, except that a macro workbook named `.xlsx`
    /// becomes `.xlsm`, which keeps its macros.
    static func copyFormat(fileExtension: String, warnings: [SheetWarning]) -> String {
        let format = SheetsDocumentModel.saveFormat(ofExtension: fileExtension)
        return format == "xlsx" && isMacroWorkbook(warnings) ? "xlsm" : format
    }

    /// The open's warnings as one note, worded from `effect` and `summary` (never from message text).
    static func notice(warnings: [SheetWarning], fileExtension: String) -> String? {
        let dropped = build(warnings: warnings, fileExtension: fileExtension)
        // A macro workbook named .xlsx lists its macros as removed, not as kept.
        let macrosRemoved = codes(warnings: warnings, fileExtension: fileExtension).contains(macrosLeftOut)
        var kept: [String] = [], changed: [String] = []
        for warning in warnings {
            let summary = summary(of: warning)
            switch warning.effect {
            case .kept where !kept.contains(summary) && !(warning.code == macrosKept && macrosRemoved): kept.append(summary)
            case .changed where !changed.contains(summary): changed.append(summary)
            default: break
            }
        }
        var lines: [String] = []
        if !dropped.isEmpty { lines.append(String(format: AppLocalized("Saving will remove: %@."), joined(dropped))) }
        if !changed.isEmpty { lines.append(String(format: AppLocalized("Saving will change: %@."), joined(changed))) }
        if !kept.isEmpty { lines.append(String(format: AppLocalized("Kept, but not active here: %@."), joined(kept))) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

/// CSV and TSV files hold one sheet: their save writes only the active one.
enum SheetsOneSheetRule {
    static func applies(to saveFormat: String) -> Bool { saveFormat == "csv" || saveFormat == "tsv" }

    static var note: String { AppLocalized("A CSV file holds one sheet.") }
}

/// The sheet-name refusals (`BridgeError.reason`, editing-commands.md) as short sentences.
enum SheetNameReason {
    static func message(for error: SheetsEngine.BridgeError) -> String {
        switch error.reason {
        case "empty": AppLocalized("Enter a name for the sheet.")
        case "too_long": AppLocalized("Use a name of 31 characters or fewer.")
        case "invalid_char": AppLocalized("A sheet name can't contain [ ] : * ? / or \\.")
        case "apostrophe": AppLocalized("A sheet name can't start or end with an apostrophe.")
        case "reserved": AppLocalized("“History” is reserved. Choose another name.")
        case "duplicate": AppLocalized("Another sheet already has this name.")
        default: error.message.isEmpty ? AppLocalized("Senko couldn't rename the sheet.") : error.message
        }
    }
}

/// Which commands `SS_COMMANDS` lists as enabled, by id.
struct SheetsCommandState: Equatable {
    private(set) var enabled: [String: Bool] = [:]

    init(enabled: [String: Bool] = [:]) { self.enabled = enabled }

    /// `SS_COMMANDS`' answer: `[{"id","enabled",…}]`. Nil when it isn't one.
    init?(json bytes: Data) {
        guard let list = try? JSONSerialization.jsonObject(with: bytes) as? [[String: Any]] else { return nil }
        for entry in list {
            guard let id = entry["id"] as? String else { continue }
            enabled[id] = entry["enabled"] as? Bool ?? false
        }
    }

    /// A command missing from the list is disabled.
    func isEnabled(_ id: String) -> Bool { enabled[id] ?? false }
}

/// Everything the grid's menu (and VoiceOver's cell actions) can do. Part 2's ribbon and
/// shortcuts reuse the same actions.
enum SheetsAction: String, CaseIterable, Hashable {
    case cut, copy, paste, pasteValues
    case fill, fillDown, fillRight
    /// R5: Series… opens the Fill Series dialog (`edit.fillSeries`).
    case fillSeries
    case clearContents
    case insertRows, insertColumns, deleteRows, deleteColumns
    case sortAscending, sortDescending, filter
    /// Phones (R3 Part 2): opens the format sheet; each format in it is its own command.
    case format
    /// R4: opens Ask Senko on the selection (its edits arrive as the agent's).
    case askSenko
    /// R5 wave 2: Insert › Chart (a type picker, then `insert.chart` on the selection).
    case insertChart
    /// R5 wave 2: Insert › PivotTable (`insert.pivotTable` from the selection, onto a new sheet).
    case insertPivot
    /// R5 wave 2: the PivotTable field panel, on a cell of a PivotTable's report.
    case pivotFields

    /// The `SS_COMMANDS` id that decides whether the action is enabled ("" for Format…, always on).
    var commandID: String {
        switch self {
        case .cut: "edit.cut"
        case .copy: "edit.copy"
        case .paste: "edit.paste"
        case .pasteValues: "edit.pasteSpecial"
        case .fill: "edit.autoFill"
        case .fillDown: "edit.fillDown"
        case .fillRight: "edit.fillRight"
        case .fillSeries: "edit.fillSeries"
        case .clearContents: "edit.clearContents"
        case .insertRows: "home.insertRows"
        case .insertColumns: "home.insertColumns"
        case .deleteRows: "home.deleteRows"
        case .deleteColumns: "home.deleteColumns"
        case .sortAscending: "data.sortAscending"
        case .sortDescending: "data.sortDescending"
        case .filter: "data.filter"
        case .format: ""
        case .askSenko: "senko.ask"
        case .insertChart: "insert.chart"
        case .insertPivot: "insert.pivotTable"
        case .pivotFields: "pivot.fields"
        }
    }

    /// Whether the action changes the workbook (U-3 asks before the first one). Copy and Cut
    /// don't: a cut moves its cells only at the paste. Format… opens the sheet, whose formats ask.
    var changesContent: Bool { !(self == .cut || self == .copy || self == .format || self == .askSenko || self == .pivotFields) }

    var systemImage: String {
        switch self {
        case .cut: "scissors"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .pasteValues: "list.clipboard"
        case .fill: "arrow.down.right.square" // direction: absolute (sheet grid stays left-to-right)
        case .fillDown: "arrow.down.to.line"
        case .fillRight: "arrow.right.to.line" // direction: absolute (fill toward the next column, sheet grid stays left-to-right)
        case .fillSeries: "list.number"
        case .clearContents: "eraser"
        case .insertRows: "plus.rectangle"
        case .insertColumns: "plus.rectangle.portrait"
        case .deleteRows: "minus.rectangle"
        case .deleteColumns: "minus.rectangle.portrait"
        case .sortAscending: "arrow.up"
        case .sortDescending: "arrow.down"
        case .filter: "line.3.horizontal.decrease.circle"
        case .format: "textformat"
        // Drawn as the Senko mark (`SheetsMenu.image`); this symbol is only a fallback.
        case .askSenko: "ellipsis.bubble"
        case .insertChart: "chart.bar"
        case .insertPivot: "tablecells.badge.ellipsis"
        case .pivotFields: "list.bullet.indent"
        }
    }
}

/// One item of the grid's menu, or a group of them.
struct SheetsMenuEntry: Equatable {
    var action: SheetsAction?
    var title: String
    var systemImage: String?
    var enabled = true
    var children: [SheetsMenuEntry] = []

    static func item(_ action: SheetsAction, _ title: String, enabled: Bool) -> SheetsMenuEntry {
        SheetsMenuEntry(action: action, title: title, systemImage: action.systemImage, enabled: enabled)
    }

    /// Every action item, groups flattened.
    var leaves: [SheetsMenuEntry] { children.isEmpty ? [self] : children.flatMap(\.leaves) }
}

enum SheetsMenu {
    /// The grid's menu for a selection: clipboard, fill, clear, insert and delete, sort and filter.
    /// An item is enabled when its command is enabled in `SS_COMMANDS`; Paste Values shows only
    /// while it is. `canPaste`: the system clipboard has text. `format`: phones end the menu with
    /// Format… (wide windows have the ribbon). `ask`: Ask Senko leads the menu (R4).
    static func entries(selection: SheetSelection, commands: SheetsCommandState, canPaste: Bool, format: Bool = false,
                        ask: Bool = false, pivot: Bool = false) -> [SheetsMenuEntry] {
        func item(_ action: SheetsAction, _ title: String, also: Bool = true) -> SheetsMenuEntry {
            .item(action, title, enabled: also && commands.isEnabled(action.commandID))
        }
        var clipboard = [item(.cut, AppLocalized("Cut")), item(.copy, AppLocalized("Copy")), item(.paste, AppLocalized("Paste"), also: canPaste)]
        if commands.isEnabled(SheetsAction.pasteValues.commandID) {
            clipboard.append(item(.pasteValues, AppLocalized("Paste Values")))
        }
        var fill = [item(.fill, AppLocalized("Fill"))]
        // As on Android: no Fill Down on whole rows, no Fill Right on whole columns.
        if selection.range.rows > 1, !selection.wholeRows { fill.append(item(.fillDown, AppLocalized("Fill Down"))) }
        if selection.range.cols > 1, !selection.wholeColumns { fill.append(item(.fillRight, AppLocalized("Fill Right"))) }
        // R5: Series… fills from the selection's first cells, so it needs more than one cell.
        if SheetFillSeries.canFill(selection) { fill.append(item(.fillSeries, AppLocalized("Series…"))) }

        // GridCraft inserts and deletes whole rows and columns only (no shifting of cells).
        let structure: [SheetsMenuEntry]
        if selection.wholeRows {
            structure = [item(.insertRows, AppLocalized("Insert Rows Above")), item(.deleteRows, AppLocalized("Delete Rows"))]
        } else if selection.wholeColumns {
            structure = [item(.insertColumns, AppLocalized("Insert Columns Left")), item(.deleteColumns, AppLocalized("Delete Columns"))]
        } else {
            structure = [
                SheetsMenuEntry(action: nil, title: AppLocalized("Insert"), systemImage: "plus.square", children: [
                    item(.insertRows, AppLocalized("Entire Rows Above")), item(.insertColumns, AppLocalized("Entire Columns Left")),
                ]),
                SheetsMenuEntry(action: nil, title: AppLocalized("Delete"), systemImage: "minus.square", children: [
                    item(.deleteRows, AppLocalized("Entire Rows")), item(.deleteColumns, AppLocalized("Entire Columns")),
                ]),
            ]
        }
        let data = [item(.sortAscending, AppLocalized("Sort Ascending")), item(.sortDescending, AppLocalized("Sort Descending")),
                    item(.filter, AppLocalized("Filter"))]
        var groups = [
            SheetsMenuEntry(action: nil, title: "", children: clipboard),
            SheetsMenuEntry(action: nil, title: "", children: fill + [item(.clearContents, AppLocalized("Clear Contents"))]),
            SheetsMenuEntry(action: nil, title: "", children: structure),
            SheetsMenuEntry(action: nil, title: "", children: data),
            // R5 wave 2: Insert Chart and Insert PivotTable from the selection; on a report, its fields.
            SheetsMenuEntry(action: nil, title: "", children: [item(.insertChart, AppLocalized("Insert Chart…")),
                                                               item(.insertPivot, AppLocalized("Insert PivotTable…"))]
                            + (pivot ? [.item(.pivotFields, AppLocalized("PivotTable Fields"), enabled: true)] : [])),
        ]
        if format {
            groups.append(SheetsMenuEntry(action: nil, title: "", children: [.item(.format, AppLocalized("Format…"), enabled: true)]))
        }
        if ask {
            groups.insert(SheetsMenuEntry(action: nil, title: "", children: [.item(.askSenko, AppLocalized("Ask Senko"), enabled: true)]), at: 0)
        }
        return groups
    }

    /// The actions of the edit-menu bar a tap on the selection opens; a long press opens them all.
    static let quickActions: [SheetsAction] = [.cut, .copy, .paste, .fill]

    /// The entries cut down to `quickActions`, in their order.
    static func quick(_ entries: [SheetsMenuEntry]) -> [SheetsMenuEntry] {
        let leaves = entries.flatMap(\.leaves)
        return quickActions.compactMap { action in leaves.first { $0.action == action } }
    }

    /// The entries as a UIKit menu; untitled groups show inline.
    /// An entry's icon: Ask Senko wears the Senko mark (as Docs' Draft), the rest their SF Symbol.
    @MainActor
    static func image(_ entry: SheetsMenuEntry) -> UIImage? {
        if entry.action == .askSenko, let mark = SenkoMark.uiImage(size: .control) { return mark }
        return entry.systemImage.flatMap { UIImage(systemName: $0) }
    }

    @MainActor
    static func uiMenu(_ entries: [SheetsMenuEntry], perform: @escaping @MainActor (SheetsAction) -> Void) -> UIMenu {
        func element(_ entry: SheetsMenuEntry) -> UIMenuElement {
            if entry.action == .paste {
                // The standard paste command: a paste the system menu starts reads the clipboard
                // without the "Allow Paste" question.
                let item = UICommand(title: entry.title, image: entry.systemImage.flatMap { UIImage(systemName: $0) },
                                     action: #selector(UIResponderStandardEditActions.paste(_:)))
                item.attributes = entry.enabled ? [] : [.disabled]
                return item
            }
            if let action = entry.action {
                let item = UIAction(title: entry.title, image: image(entry)) { _ in perform(action) }
                item.attributes = entry.enabled ? [] : [.disabled]
                item.accessibilityIdentifier = "sheets.menu.\(action.rawValue)"
                return item
            }
            let children = entry.children.map(element)
            return UIMenu(title: entry.title, image: entry.systemImage.flatMap { UIImage(systemName: $0) },
                          options: entry.title.isEmpty ? .displayInline : [], children: children)
        }
        return UIMenu(children: entries.map(element))
    }
}

/// The system clipboard as the Sheets screen uses it: plain text and HTML together.
@MainActor
protocol SheetsPasteboard: AnyObject {
    var hasText: Bool { get }
    func write(text: String, html: String?)
    func read() -> (text: String?, html: String?)
}

enum SheetsClipboard {
    /// One pasteboard item with two representations: the copy's `text` as plain text, and its
    /// `html` when present.
    static func items(text: String, html: String?) -> [[String: Any]] {
        var item: [String: Any] = [UTType.utf8PlainText.identifier: text]
        if let html, !html.isEmpty { item[UTType.html.identifier] = html }
        return [item]
    }

    /// `edit.paste`'s params: `at` the active cell, with the clipboard's text and HTML when present.
    static func pasteParams(at cell: SheetCell, text: String?, html: String?, sheet: Int) -> [String: Any] {
        var params: [String: Any] = ["at": cell.a1, "sheet": sheet]
        if let text { params["text"] = text }
        if let html, !html.isEmpty { params["html"] = html }
        return params
    }

    /// The range a paste filled, from its result: `{"pasted": "D1:E2"}` (GridCraft's own copy) or
    /// `{"rows","cols"}` (text) from `at`.
    static func pastedRange(_ result: [String: Any]?, at cell: SheetCell) -> SheetRange? {
        if let pasted = result?["pasted"] as? String, let range = SheetRange(a1: pasted) { return range }
        if let rows = result?["rows"] as? Int, let cols = result?["cols"] as? Int, rows > 0, cols > 0 {
            return SheetRange(row: cell.row, col: cell.col, rows: rows, cols: cols)
        }
        return nil
    }
}

/// `UIPasteboard.general`.
@MainActor
final class SystemSheetsPasteboard: SheetsPasteboard {
    var hasText: Bool { UIPasteboard.general.hasStrings }

    func write(text: String, html: String?) {
        UIPasteboard.general.setItems(SheetsClipboard.items(text: text, html: html))
    }

    func read() -> (text: String?, html: String?) {
        let board = UIPasteboard.general
        let html = board.data(forPasteboardType: UTType.html.identifier).flatMap { String(data: $0, encoding: .utf8) }
        return (board.string, html)
    }
}
