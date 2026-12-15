import Foundation
import UIKit

/// R3 Part 2 (R3d) on the open spreadsheet: formatting, sizes, number formats, merge, the keyboard
/// and the pointer. Every format is one command on the selection, after U-3's question, through the
/// lane (one undo step); the viewport, the active cell's format and `SS_COMMANDS` are read again
/// afterwards (`refreshAfterEdit`). Android: SheetsModel.kt's formatting part.
extension SheetsDocumentModel {
    // MARK: Format state

    /// The active cell's format: GridCraft's style, with the colours the viewport resolved.
    var format: SheetCellFormat {
        _ = cellsLoaded
        let drawn = cache.cell(selection.row, selection.col)
        return cellFormat.withColors(font: drawn?.style.fontRGB, fill: drawn?.style.fillRGB)
    }

    /// The device locale's currency, for Currency and Accounting.
    var money: SheetNumberFormats.Money { SheetNumberFormats.money(locale()) }

    /// The active cell's font, or the workbook's default.
    var displayedFont: String? { cellFormat.font ?? layout?.font.family }

    /// The active cell's font size in whole points (the workbook's default when the cell has none).
    var displayedPoints: Int? { (cellFormat.size ?? layout?.font.size).map { Int($0.rounded()) } }

    /// The active row's height and column's width, in points.
    var rowHeightPoints: Double {
        guard let layout else { return 15 }
        return SheetAxis(defaultSize: layout.defaultRowHeight, runs: layout.rowHeights, count: SheetLimits.rows).size(of: selection.row)
    }

    var columnWidthPoints: Double {
        guard let layout else { return 48 }
        return SheetAxis(defaultSize: layout.defaultColWidth, runs: layout.colWidths, count: SheetLimits.cols).size(of: selection.col)
    }

    /// Whether a format command is enabled now (`SS_COMMANDS`) and the screen takes edits.
    func canFormat(_ command: String) -> Bool { acceptsInput && commands.isEnabled(command) }

    /// Whether a ribbon control is enabled: one of its commands is.
    func canUse(_ tool: SheetRibbon.Tool) -> Bool { acceptsInput && SheetRibbon.enabled(tool, commands) }

    // MARK: Formats

    /// The range a format acts on: the selection as it is (whole rows and columns are line formats
    /// in GridCraft; Select All sends the whole sheet).
    var formatRange: String {
        #if DEBUG
        if let range = formatRangeForTesting { return range }
        #endif
        return currentSelection.a1
    }

    /// Runs one format command on the selection the user sees now, after U-3's question.
    /// `failed` takes a refusal instead of the alert; `after` runs when it succeeded.
    func runFormat(_ command: SheetFormatCommand, failed: (@MainActor (SheetsEngine.BridgeError) -> Void)? = nil,
                   after: (@MainActor ([String: Any]?) -> Void)? = nil) {
        guard acceptsInput else { return }
        if editing { commitEditing(move: nil) }
        let sheet = self.sheet
        var params: [String: Any] = command.params.mapValues(\.base)
        params["sheet"] = sheet
        let step = Self.step(command.id, params)
        requestChange { [weak self] in
            self?.endFill()
            self?.enqueueEdit([step], alert: failed == nil, then: { [weak self] outcome in
                switch outcome {
                case .done(let result): after?(result)
                case .failed(let error):
                    guard let failed else { return }
                    if error.code == "limit" { self?.errorMessage = Self.message(for: error) } else { failed(error) }
                case .skipped: break
                }
            })
        }
    }

    /// Bold, italic, underline, strikethrough and wrap: the whole selection takes the opposite of
    /// the active cell's state.
    func toggle(_ toggle: SheetFormats.Toggle) {
        runFormat(SheetFormats.toggle(toggle, range: formatRange, format: cellFormat))
    }

    func align(_ align: SheetFormats.Align) { runFormat(SheetFormats.align(align, range: formatRange)) }

    /// `name` nil: the workbook's default font.
    func setFont(_ name: String?) {
        guard let font = name ?? layout?.font.family else { return }
        runFormat(SheetFormats.fontName(range: formatRange, name: font))
    }

    /// `points` nil: the workbook's default size.
    func setFontSize(_ points: Double?) {
        guard let size = points ?? layout?.font.size else { return }
        runFormat(SheetFormats.fontSize(range: formatRange, points: size))
    }

    func setFontColor(_ rgb: String?) { runFormat(SheetFormats.fontColor(range: formatRange, rgb: rgb)) }

    func setFill(_ rgb: String?) { runFormat(SheetFormats.fillColor(range: formatRange, rgb: rgb)) }

    func setBorders(_ border: SheetFormats.Border) { runFormat(SheetFormats.borders(range: formatRange, border: border)) }

    /// Clear Formats and Clear All (the ribbon's Clear), on the selection cut to the used range.
    func clearFormats() { runFormat(SheetFormatCommand(id: "edit.clearFormats", params: ["range": commandRange(currentSelection)])) }

    func clearAll() { runFormat(SheetFormatCommand(id: "edit.clearAll", params: ["range": commandRange(currentSelection)])) }

    /// The ribbon's Paste (the system's paste button hands over the clipboard's text): pasted at the
    /// active cell, after U-3's question.
    func paste(text: String) {
        guard acceptsInput, !text.isEmpty, commands.isEnabled("edit.paste") else { return }
        if editing { commitEditing(move: nil) }
        let selection = currentSelection, sheet = self.sheet
        requestChange { [weak self] in
            self?.endFill()
            self?.paste((text, nil), at: selection.active, sheet: sheet)
        }
    }

    // MARK: Merge

    /// Merge works on a cell range of more than one cell.
    var canMerge: Bool {
        let selection = currentSelection
        return !selection.wholeRows && !selection.wholeColumns && !selection.isSingleCell
    }

    /// Unmerge: the selection holds or touches a merge.
    var canUnmerge: Bool {
        let range = selectionRange
        return cellFormat.merged || cache.merges.contains { merge in
            merge.row < range.row + range.rows && merge.row + merge.rows > range.row
                && merge.col < range.col + range.cols && merge.col + merge.cols > range.col
        }
    }

    /// Merge Cells. GridCraft keeps only the upper-left value and drops the others without asking,
    /// so when another cell of the range holds a value (read from the viewport, in the lane, in
    /// reads of at most 10,000 cells) the screen asks first (`merging`): Merge goes on
    /// (`confirmMerge`), Cancel does nothing.
    func merge() {
        guard acceptsInput, canMerge else { return }
        if editing { commitEditing(move: nil) }
        let range = selectionRange, sheet = self.sheet, used = layout?.used
        requestChange { [weak self] in
            self?.lane.submit { [weak self] in
                guard let self, self.acceptsInput else { return }
                var loses = false
                do {
                    for part in SheetMerge.reads(range, used: used) {
                        let view = try await self.engine.viewport(SheetViewport.Request(sheet: sheet, row: part.row, col: part.col,
                                                                                         rows: part.rows, cols: part.cols))
                        if SheetMerge.losesValues(range, cells: view.cells) {
                            loses = true
                            break
                        }
                    }
                } catch let error as SheetsEngine.BridgeError {
                    self.errorMessage = Self.message(for: error)
                    return
                } catch {
                    self.errorMessage = error.localizedDescription
                    return
                }
                // The selection moved while it read: nothing.
                guard range == self.selectionRange, sheet == self.sheet else { return }
                if loses {
                    self.merging = true
                } else {
                    self.runFormat(SheetFormats.merge(range: SheetSelection.a1(range)))
                }
            }
        }
    }

    func confirmMerge() {
        merging = false
        guard canMerge else { return }
        runFormat(SheetFormats.merge(range: formatRange))
    }

    func cancelMerge() { merging = false }

    func unmerge() { runFormat(SheetFormats.unmerge(range: formatRange)) }

    // MARK: Sizes

    /// The rows a row height acts on: the selection's, cut to the used range when whole columns or
    /// the sheet are selected (never a million row heights).
    var sizeRows: String {
        let selection = currentSelection
        guard selection.wholeColumns, let range = SheetRange(a1: commandRange(selection)) else { return selection.rowsA1 }
        return SheetSelection(active: selection.active, range: range).rowsA1
    }

    /// The columns a column width acts on: the selection's, cut to the used range when whole rows
    /// or the sheet are selected.
    var sizeColumns: String {
        let selection = currentSelection
        guard selection.wholeRows, let range = SheetRange(a1: commandRange(selection)) else { return selection.columnsA1 }
        return SheetSelection(active: selection.active, range: range).columnsA1
    }

    /// Row height in points (sent as points × 4/3).
    func setRowHeight(_ points: Double) { runFormat(SheetFormats.rowHeight(rows: sizeRows, points: points)) }

    func setColumnWidth(_ points: Double) { runFormat(SheetFormats.columnWidth(cols: sizeColumns, points: points)) }

    func autofitRows() { runFormat(SheetFormats.autofitRows(sizeRows)) }

    func autofitColumns() { runFormat(SheetFormats.autofitColumns(sizeColumns)) }

    /// A header border dragged with the pointer: that line (every selected line when it is one of
    /// them) to `points`.
    func resize(_ line: SheetGridView.Line, points: Double) {
        let selection = currentSelection
        switch line {
        case .column(let col):
            let inSelection = selection.wholeColumns && col >= selection.range.col && col < selection.range.col + selection.range.cols
            let cols = inSelection ? selection.columnsA1 : SheetCell.columnName(col) + ":" + SheetCell.columnName(col)
            runFormat(SheetFormats.columnWidth(cols: cols, points: min(SheetFormats.columnPoints.upperBound, max(0, points))))
        case .row(let row):
            let inSelection = selection.wholeRows && row >= selection.range.row && row < selection.range.row + selection.range.rows
            let rows = inSelection ? selection.rowsA1 : "\(row + 1):\(row + 1)"
            runFormat(SheetFormats.rowHeight(rows: rows, points: min(SheetFormats.rowPoints.upperBound, max(0, points))))
        }
    }

    // MARK: Number formats

    /// A number format for the selection: `category`'s named format, the device locale's currency
    /// or accounting code, or Custom's `custom` code as typed, whose refusal shows under its field
    /// (`customError`), or as an alert when no field is on screen.
    func setNumberFormat(_ category: SheetNumberFormats.Category, custom: String? = nil) {
        customError = nil
        customReason = nil
        let code = custom ?? ""
        if category == .custom && code.trimmingCharacters(in: .whitespaces).isEmpty { return }
        let params = SheetNumberFormats.params(category, range: formatRange, money: money, custom: custom)
        let command = SheetFormatCommand(id: "home.numberFormat", params: params)
        guard category == .custom else { return runFormat(command) }
        runFormat(command, failed: { [weak self] error in
            guard let self else { return }
            // R5 wave 2: the refusal's `reason` as a short message of the app's own; the engine's words
            // only for a reason this build doesn't know.
            let words = SheetNumberFormats.refusal(error.reason) ?? error.message
            if self.customFields > 0 {
                self.customReason = error.reason
                self.customError = words
            } else {
                let refused = AppLocalized("Senko couldn’t use that format code.")
                self.errorMessage = words.isEmpty ? refused : refused + "\n" + words
            }
        }, after: { [weak self] _ in self?.customApplied += 1 })
    }

    /// The awaited Custom code was taken: the ribbon's dialog closes.
    var customDone: Bool { customAwaiting.map { customApplied > $0 } ?? false }

    /// The ribbon's Custom… dialog opens, or goes with the ribbon: nothing is awaited any more.
    func resetCustom() {
        customAwaiting = nil
        customError = nil
        customReason = nil
    }

    /// A Custom code field came on screen (`shown`) or went away.
    func customField(shown: Bool) { customFields = max(0, customFields + (shown ? 1 : -1)) }

    /// Reads each number category's example for the active cell (`SS_FORMAT` in the lane, with the
    /// session locale's conventions): numbers in every category; text in General, Text and Custom;
    /// nothing for an empty cell.
    func loadExamples() {
        examplesTask?.cancel()
        guard let value = cellValue else {
            numberExamples = [:]
            return
        }
        let current = cellFormat.numberCode, money = self.money, localeJSON = SheetsLocale.json(for: locale())
        let task = lane.submit { [weak self] () -> [SheetNumberFormats.Category: String] in
            var out: [SheetNumberFormats.Category: String] = [:]
            for category in SheetNumberFormats.Category.allCases {
                if case .text = value, SheetNumberFormats.isNumeric(category) { continue }
                guard self != nil, !Task.isCancelled else { break }
                let request = SheetNumberFormats.formatRequest(value, code: SheetNumberFormats.exampleCode(category, money: money, current: current),
                                                               locale: localeJSON)
                guard let output = try? await SheetsEngine.format(request),
                      let json = try? JSONSerialization.jsonObject(with: output.bytes) as? [String: Any],
                      let text = json["text"] as? String else { continue }
                out[category] = text
            }
            return out
        }
        examplesTask = Task { [weak self] in
            let examples = await task.value
            guard !Task.isCancelled else { return }
            self?.numberExamples = examples
        }
    }

    // MARK: Keyboard (OfficeShortcuts.sheets)

    /// Runs a Sheets shortcut. True when the key is taken (also when it does nothing now: Paste
    /// Values with nothing copied, a format before the file loads). A second delivery of one press
    /// of ⌘B, ⌘I, ⌘U, ⌘A or the clipboard keys within 50 ms (the key command and the system's menu
    /// both deliver it) is dropped. Held keys repeat only for `repeatsWhileHeld` (the key commands'
    /// `repeatBehavior`, R5).
    @discardableResult
    func shortcut(_ command: OfficeShortcuts.SheetCommand) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastShortcut, last.command == command, now - last.time < 0.05, Self.doublyDelivered.contains(command) { return true }
        lastShortcut = (command, now)
        // Moving, extending and Copy work while Ask Senko holds the sheet; each edit checks
        // `acceptsInput` itself.
        guard isOpen else { return true }
        let rightToLeft = layout?.rightToLeft == true
        switch command {
        case .bold: toggle(.bold)
        case .italic: toggle(.italic)
        case .underline: toggle(.underline)
        case .cut: if isEnabled(.cut) { perform(.cut) }
        case .copy: if isEnabled(.copy) { perform(.copy) }
        case .paste: if isEnabled(.paste) { perform(.paste) }
        case .pasteValues: if commands.isEnabled("edit.pasteSpecial") { perform(.pasteValues) }
        case .undo: undo()
        case .redo: redo()
        case .fillDown: fillKey(down: true)
        case .fillRight: fillKey(down: false)
        case .clear: if commands.isEnabled("edit.clearContents") { perform(.clearContents) }
        case .editCell: beginEditing()
        case .cancel: return escape()
        case .selectAll: selectAll()
        case .moveDown: move(rows: 1, cols: 0)
        case .moveUp: move(rows: -1, cols: 0)
        case .moveRight: move(rows: 0, cols: 1)
        case .moveLeft: move(rows: 0, cols: -1)
        case .extendDown: extend(rows: 1, cols: 0)
        case .extendUp: extend(rows: -1, cols: 0)
        case .extendRight: extend(rows: 0, cols: rightToLeft ? -1 : 1)
        case .extendLeft: extend(rows: 0, cols: rightToLeft ? 1 : -1)
        }
        return true
    }

    /// R5: the shortcuts that repeat while their key is held: moving and extending the selection,
    /// Undo and Redo. Formats (⌘B toggles back and forth), the clipboard, Fill, Clear, Edit, Cancel and
    /// Select All run once per press, as in Excel.
    static func repeatsWhileHeld(_ command: OfficeShortcuts.SheetCommand) -> Bool {
        switch command {
        case .undo, .redo, .moveDown, .moveUp, .moveRight, .moveLeft, .extendDown, .extendUp, .extendRight, .extendLeft: true
        case .bold, .italic, .underline, .cut, .copy, .paste, .pasteValues, .fillDown, .fillRight, .clear, .editCell, .cancel,
             .selectAll: false
        }
    }

    /// The commands iPadOS can deliver twice for one press (the responder's key command, and the
    /// main menu's standard action).
    static let doublyDelivered: Set<OfficeShortcuts.SheetCommand> = [.bold, .italic, .underline, .cut, .copy, .paste, .selectAll]

    /// Esc: ends an edit, fill mode, or the copy marker (and GridCraft's copy); false when there
    /// was nothing to end.
    @discardableResult
    func escape() -> Bool {
        if editing {
            cancelEditing()
        } else if filling {
            endFill()
        } else if copied != nil {
            clearCopyMarker()
            lane.submit { [weak self] in
                // Ending the copy isn't an edit: it runs while Ask Senko holds the sheet too.
                guard let self, self.isOpen else { return }
                if let output = try? await self.engine.run(Self.command("edit.clearClipboard", [:]), revision: self.revision) {
                    self.revision = output.revision
                }
                await self.refreshCommands()
            }
        } else {
            return false
        }
        return true
    }

    /// ⌘D and ⌘R: Fill Down (Right) over the selection; a one-row (one-column) selection fills from
    /// the row above (the column to the left), as Excel does. Nothing above or left: nothing.
    func fillKey(down: Bool) {
        guard let range = SheetRange(a1: commandRange(currentSelection)) else { return }
        var target = range
        if down, range.rows == 1, range.row > 0 {
            target = SheetRange(row: range.row - 1, col: range.col, rows: 2, cols: range.cols)
        } else if !down, range.cols == 1, range.col > 0 {
            target = SheetRange(row: range.row, col: range.col - 1, rows: range.rows, cols: 2)
        }
        guard down ? target.rows >= 2 : target.cols >= 2, commands.isEnabled(down ? "edit.fillDown" : "edit.fillRight") else { return }
        let sheet = self.sheet
        if editing { commitEditing(move: nil) }
        requestChange { [weak self] in
            self?.endFill()
            self?.enqueueEdit([Self.step(down ? "edit.fillDown" : "edit.fillRight", ["range": SheetSelection.a1(target), "sheet": sheet])])
        }
    }

    /// ⌘A: the whole sheet; the active cell stays.
    func selectAll() {
        guard isOpen else { return }
        select(range: SheetRange(row: 0, col: 0, rows: SheetLimits.rows, cols: SheetLimits.cols), active: selection)
    }

    /// ⇧-arrows: the corner opposite the active cell moves one shown line; the active cell stays.
    /// Whole rows, columns and the sheet become cells first.
    func extend(rows: Int, cols: Int) {
        guard isOpen, let layout else { return }
        let current = currentSelection
        let base = current.wholeRows || current.wholeColumns ? SheetSelection(cell: selection) : current
        let range = base.range
        let farRow = base.active.row == range.row ? range.row + range.rows - 1 : range.row
        let farCol = base.active.col == range.col ? range.col + range.cols - 1 : range.col
        let rowAxis = SheetAxis(defaultSize: layout.defaultRowHeight, runs: layout.rowHeights, count: SheetLimits.rows)
        let colAxis = SheetAxis(defaultSize: layout.defaultColWidth, runs: layout.colWidths, count: SheetLimits.cols)
        func step(_ index: Int, _ by: Int, _ axis: SheetAxis, _ limit: Int) -> Int {
            guard by != 0 else { return index }
            var next = index + by
            // Hidden lines are skipped, as the arrows do.
            while next > 0, next < limit - 1, axis.size(of: next) == 0 { next += by }
            return min(limit - 1, max(0, next))
        }
        extend(to: SheetCell(row: step(farRow, rows, rowAxis, SheetLimits.rows), col: step(farCol, cols, colAxis, SheetLimits.cols)), from: base)
    }

    /// ⇧-click (and ⇧-arrows): the range from the active cell, which stays, to `cell`.
    func extend(to cell: SheetCell) {
        let current = currentSelection
        extend(to: cell, from: current.wholeRows || current.wholeColumns ? SheetSelection(cell: selection) : current)
    }

    private func extend(to cell: SheetCell, from base: SheetSelection) {
        guard isOpen else { return }
        let active = base.active
        let range = SheetRange(row: min(active.row, cell.row), col: min(active.col, cell.col),
                               rows: abs(active.row - cell.row) + 1, cols: abs(active.col - cell.col) + 1)
        guard range != selectionRange else { return }
        select(range: range, active: active)
        grid.scroll(to: cell)
    }
}
