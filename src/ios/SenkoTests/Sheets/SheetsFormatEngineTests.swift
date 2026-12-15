import XCTest
@testable import Senko

/// Autosave that never fires (closing still saves).
private struct HeldFormatAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// The clipboard as a test holds it.
@MainActor
private final class FormatPasteboard: SheetsPasteboard {
    var text: String?
    var html: String?
    var hasText: Bool { text != nil }
    func write(text: String, html: String?) { (self.text, self.html) = (text, html) }
    func read() -> (text: String?, html: String?) { (text, html) }
}

/// R3 Part 2 (R3d) on the real engine: every format command the editor sends, run through the model
/// (U-3, the lane, one undo step) and checked afterwards in the viewport, in `cell.get`, in the layout
/// or in the saved file. Android mirror: SheetsFormatEngineTest.kt and SheetsFormatModelTest.kt.
@MainActor
final class SheetsFormatEngineTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func blankModel(_ name: String = "Book", locale: String = "en_US") async throws -> SheetsDocumentModel {
        let url = try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldFormatAutosave())
        model.pasteboard = FormatPasteboard()
        model.locale = { Locale(identifier: locale) }
        return model
    }

    private func fill(_ model: SheetsDocumentModel, _ values: [[Any]], at a1: String = "A1") async throws {
        let outcome = await model.applyForTesting("range.setValues", ["range": a1, "values": values, "sheet": model.sheet])
        guard case .done = outcome else { return XCTFail("range.setValues: \(outcome)") }
    }

    private func select(_ model: SheetsDocumentModel, _ a1: String) async throws {
        let range = try XCTUnwrap(SheetRange(a1: a1))
        model.select(range: range, active: SheetCell(row: range.row, col: range.col))
        await model.lane.idle()
    }

    /// GridCraft's own style of a cell (`cell.get`), as the controls read it.
    private func style(_ model: SheetsDocumentModel, _ a1: String, sheet: Int? = nil) async throws -> SheetCellFormat {
        let output = try await model.engine.run(SheetsDocumentModel.command("cell.get", ["cell": a1, "sheet": sheet ?? model.sheet]),
                                                revision: model.revision)
        return SheetCellFormat.of(SheetsDocumentModel.result(of: output))
    }

    /// A cell's drawn style (the viewport, which resolves colours).
    private func drawn(_ model: SheetsDocumentModel, _ a1: String) async throws -> SheetStyle? {
        let cell = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: model.sheet, row: cell.row, col: cell.col, rows: 1, cols: 1))
        return view.cells.first.flatMap(view.style(of:)) ?? view.styles.first
    }

    private func texts(_ model: SheetsDocumentModel, _ a1: String) async throws -> [String] {
        let range = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: model.sheet, row: range.row, col: range.col, rows: range.rows, cols: range.cols))
        var out = Array(repeating: "", count: range.rows * range.cols)
        for cell in view.cells { out[(cell.row - range.row) * range.cols + cell.col - range.col] = cell.text }
        return out
    }

    private func undoCount(_ model: SheetsDocumentModel) async throws -> Int {
        let output = try await model.engine.run(SheetsDocumentModel.command("history.list", [:]), revision: model.revision)
        return (SheetsDocumentModel.result(of: output)?["undo"] as? [Any])?.count ?? -1
    }

    // MARK: Fonts, fills, borders, alignment

    func testBoldIsOneStepOnTheSelectionAndTheControlsFollow() async throws {
        let model = try await blankModel()
        try await fill(model, [["Tea", 3], ["Rice", 1.5]])
        try await select(model, "A1:B2")
        let before = try await undoCount(model)
        model.toggle(.bold)
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        for a1 in ["A1", "B2"] {
            let format = try await style(model, a1)
            XCTAssertTrue(format.bold, a1)
        }
        XCTAssertTrue(model.cellFormat.bold, "the controls read the active cell again")
        let after = try await undoCount(model)
        XCTAssertEqual(after, before + 1, "one undo step")
        // Bold again turns it off (the opposite of the active cell's state), then Undo brings it back.
        model.toggle(.bold)
        await model.lane.idle()
        let off = try await style(model, "B2")
        XCTAssertFalse(off.bold)
        model.undo()
        await model.lane.idle()
        let back = try await style(model, "B2")
        XCTAssertTrue(back.bold)
        await model.close()
    }

    func testEveryFontFillBorderAndAlignmentCommandLands() async throws {
        let model = try await blankModel()
        try await fill(model, [["Tea", 3]])
        try await select(model, "A1:B1")
        model.toggle(.italic)
        model.toggle(.underline)
        model.toggle(.strike)
        model.setFont("Arial")
        model.setFontSize(14)
        model.setFontColor("C00000")
        model.setFill("FFFF00")
        model.setBorders(.outside)
        model.align(.center)
        model.align(.top)
        model.toggle(.wrap)
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        let format = try await style(model, "B1")
        XCTAssertTrue(format.italic)
        XCTAssertTrue(format.underline)
        XCTAssertTrue(format.strike)
        XCTAssertEqual(format.font, "Arial")
        XCTAssertEqual(format.size, 14)
        XCTAssertEqual(format.horizontal, .center)
        XCTAssertEqual(format.vertical, .top)
        XCTAssertTrue(format.wrap)
        let shown = try await drawn(model, "B1")
        XCTAssertEqual(shown?.font?.color, SheetColor(rgb: 0xC00000))
        XCTAssertEqual(shown?.fill, SheetColor(rgb: 0xFFFF00))
        XCTAssertNotNil(shown?.borders?.top)
        XCTAssertNotNil(shown?.borders?.right)
        // The controls show the viewport's colours once its cells are in (the grid asks for what it shows).
        model.grid.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        model.grid.layoutIfNeeded()
        model.grid.cellsChanged()
        try await waitUntil { self.colorsShown(model) }
        XCTAssertEqual(model.format.color, "C00000")
        XCTAssertEqual(model.format.fill, "FFFF00")
        // No border, automatic colour, no fill.
        model.setBorders(.none)
        model.setFontColor(nil)
        model.setFill(nil)
        await model.lane.idle()
        let plain = try await drawn(model, "B1")
        XCTAssertNil(plain?.borders?.top)
        XCTAssertNil(plain?.fill)
        XCTAssertNil(plain?.font?.color)
        // Clear Formats keeps the value; Clear All empties the cell.
        model.clearFormats()
        await model.lane.idle()
        let cleared = try await style(model, "B1")
        XCTAssertFalse(cleared.italic)
        let values = try await texts(model, "A1:B1")
        XCTAssertEqual(values, ["Tea", "3"])
        model.clearAll()
        await model.lane.idle()
        let empty = try await texts(model, "A1:B1")
        XCTAssertEqual(empty, ["", ""])
        await model.close()
    }

    private func colorsShown(_ model: SheetsDocumentModel) -> Bool { model.format.color != nil }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A format goes to the shown sheet (its `sheet` param), never another one.
    func testAFormatOnTheSecondSheetStaysThere() async throws {
        let model = try await blankModel()
        try await fill(model, [["One"]])
        model.addSheet()
        await model.lane.idle()
        XCTAssertEqual(model.sheet, 1)
        try await fill(model, [["Two"]])
        try await select(model, "A1")
        model.toggle(.bold)
        await model.lane.idle()
        let second = try await style(model, "A1", sheet: 1)
        let first = try await style(model, "A1", sheet: 0)
        XCTAssertTrue(second.bold)
        XCTAssertFalse(first.bold)
        await model.close()
    }

    /// A whole column is sent whole: GridCraft keeps it as a column format, so a cell typed later is bold.
    func testABoldColumnBoldsACellTypedLater() async throws {
        let model = try await blankModel()
        model.select(range: SheetSelection.columns(1, 1).range, active: SheetCell(row: 0, col: 1))
        await model.lane.idle()
        XCTAssertEqual(model.formatRange, "B1:B1048576")
        model.toggle(.bold)
        await model.lane.idle()
        await model.setCell(SheetCell(row: 40, col: 1), sheet: 0, input: "later")
        let later = try await style(model, "B41")
        XCTAssertTrue(later.bold)
        await model.close()
    }

    /// Select All, then a format, sends the whole sheet (`A1:XFD1048576`): quick, no bloat, and a cell
    /// typed later far from the data is bold too (Android measured 13 ms and 64 bytes).
    func testSelectAllThenBoldIsQuickAndSmall() async throws {
        let model = try await blankModel()
        try await fill(model, (1...5).map { r in (1...3).map { c in r * c } })
        guard await model.flush() else { return XCTFail("save") }
        let before = try Data(contentsOf: model.url).count
        model.selectAll()
        await model.lane.idle()
        XCTAssertEqual(model.formatRange, "A1:XFD1048576")
        let start = Date()
        model.toggle(.bold)
        await model.lane.idle()
        guard await model.flush() else { return XCTFail("save") }
        let elapsed = Date().timeIntervalSince(start)
        let after = try Data(contentsOf: model.url).count
        print("R3d select-all bold: \(Int(elapsed * 1000)) ms, \(before) -> \(after) bytes")
        XCTAssertLessThan(elapsed, 1.5)
        XCTAssertLessThan(after - before, 4096)
        await model.setCell(SheetCell(row: 19, col: 12), sheet: 0, input: "far")
        for a1 in ["A1", "C5", "M20"] {
            let format = try await style(model, a1)
            XCTAssertTrue(format.bold, a1)
        }
        await model.close()
    }

    // MARK: Merge

    func testMergeAsksBeforeDroppingValues() async throws {
        try requireEnglishStrings()
        let model = try await blankModel()
        try await fill(model, [["Keep", "Lose"], ["", ""]])
        try await select(model, "A1:B2")
        XCTAssertTrue(model.canMerge)
        model.merge()
        await model.lane.idle()
        XCTAssertTrue(model.merging, "Merging keeps only the upper-left value.")
        model.cancelMerge()
        await model.lane.idle()
        let shownNow1 = try await texts(model, "A1:B1")
        XCTAssertEqual(shownNow1, ["Keep", "Lose"], "Cancel changes nothing")
        model.merge()
        await model.lane.idle()
        model.confirmMerge()
        await model.lane.idle()
        let shownNow2 = try await texts(model, "A1:B1")
        XCTAssertEqual(shownNow2, ["Keep", ""])
        XCTAssertTrue(model.cellFormat.merged)
        XCTAssertTrue(model.canUnmerge)
        model.unmerge()
        await model.lane.idle()
        let format = try await style(model, "A1")
        XCTAssertFalse(format.merged)
        // Only the upper-left value: no question.
        try await select(model, "D1:E2")
        try await fill(model, [["Alone"]], at: "D1")
        try await select(model, "D1:E2")
        model.merge()
        await model.lane.idle()
        XCTAssertFalse(model.merging)
        let merged = try await style(model, "D1")
        XCTAssertTrue(merged.merged)
        // One cell or whole columns: no merge.
        try await select(model, "G1")
        XCTAssertFalse(model.canMerge)
        model.select(range: SheetSelection.columns(2, 3).range, active: SheetCell(row: 0, col: 2))
        XCTAssertFalse(model.canMerge)
        await model.close()
    }

    // MARK: Number formats

    func testEachNumberCategorysText() async throws {
        let model = try await blankModel()
        let cases: [(SheetNumberFormats.Category, String)] = [
            (.general, "1234.5"), (.number, "1234.50"), (.currency, "$1,234.50"), (.percent, "123450.00%"),
            (.time, "12:00:00 PM"),
        ]
        for (category, text) in cases {
            try await fill(model, [[1234.5]])
            try await select(model, "A1")
            model.setNumberFormat(category)
            await model.lane.idle()
            let shown = try await texts(model, "A1")
            XCTAssertEqual(shown, [text], "\(category)")
            XCTAssertEqual(SheetNumberFormats.category(model.cellFormat.numberCode, money: model.money), category, "\(category) reads back")
        }
        // Dates show in the device's short form (the session locale), so only the year is checked here.
        model.setNumberFormat(.date)
        await model.lane.idle()
        let date = try await texts(model, "A1")
        XCTAssertTrue(date[0].contains("1903"), date[0])
        XCTAssertEqual(SheetNumberFormats.category(model.cellFormat.numberCode, money: model.money), .date)
        model.setNumberFormat(.accounting)
        await model.lane.idle()
        XCTAssertEqual(model.cellFormat.numberCode, SheetNumberFormats.accountingCode(SheetNumberFormats.usDollar))
        // Text keeps what is typed afterwards as text.
        try await select(model, "B1")
        model.setNumberFormat(.text)
        await model.lane.idle()
        await model.setCell(SheetCell(row: 0, col: 1), sheet: 0, input: "007")
        let typed = try await texts(model, "B1")
        XCTAssertEqual(typed, ["007"])
        // Custom, as typed.
        try await select(model, "A1")
        model.setNumberFormat(.custom, custom: "0.000")
        await model.lane.idle()
        let custom = try await texts(model, "A1")
        XCTAssertEqual(custom, ["1234.500"])
        XCTAssertEqual(model.customApplied, 1)
        await model.close()
    }

    func testTheEuroLocalesCurrencyAndAccounting() async throws {
        let model = try await blankModel(locale: "de_DE")
        try await fill(model, [[1234.5]])
        try await select(model, "A1")
        model.setNumberFormat(.currency)
        await model.lane.idle()
        XCTAssertEqual(model.cellFormat.numberCode, "#,##0.00 \"€\"")
        let shown = try await texts(model, "A1")
        XCTAssertEqual(shown, ["1,234.50 €"], "the session's own separators")
        model.setNumberFormat(.accounting)
        await model.lane.idle()
        XCTAssertEqual(model.cellFormat.numberCode, SheetNumberFormats.accountingCode(SheetNumberFormats.money(Locale(identifier: "de_DE"))))
        await model.close()
    }

    func testTheExamplesComeFromSSFormat() async throws {
        let model = try await blankModel()
        try await fill(model, [[0.25, "Tea"]])
        try await select(model, "A1")
        model.loadExamples()
        try await waitUntil { model.numberExamples[.currency] != nil }
        XCTAssertEqual(model.numberExamples[.currency], "$0.25")
        XCTAssertEqual(model.numberExamples[.percent], "25.00%")
        XCTAssertEqual(model.numberExamples[.general], "0.25")
        try await select(model, "B1")
        model.loadExamples()
        try await waitUntil { model.numberExamples[.currency] == nil && model.numberExamples[.text] != nil }
        XCTAssertEqual(model.numberExamples[.text], "Tea", "text gets General, Text and Custom")
        try await select(model, "C1")
        model.loadExamples()
        XCTAssertEqual(model.numberExamples, [:], "an empty cell gets none")
        await model.close()
    }

    /// A refused Custom code shows under the field that sent it, and nothing changes; with no field on
    /// screen it is an alert. Only a taken code counts.
    func testACustomRefusalShowsUnderTheField() async throws {
        try requireEnglishStrings()
        let model = try await blankModel()
        try await fill(model, [[1]])
        try await select(model, "A1")
        model.formatRangeForTesting = "not a range"
        model.customField(shown: true)
        model.setNumberFormat(.custom, custom: "0.0")
        await model.lane.idle()
        XCTAssertNotNil(model.customError)
        XCTAssertNil(model.errorMessage, "no alert while a field shows")
        XCTAssertEqual(model.customApplied, 0)
        model.customField(shown: false)
        model.setNumberFormat(.custom, custom: "0.0")
        await model.lane.idle()
        XCTAssertNil(model.customError)
        XCTAssertTrue(model.errorMessage?.hasPrefix("Senko couldn’t use that format code.") == true, model.errorMessage ?? "nil")
        model.errorMessage = nil
        model.formatRangeForTesting = nil
        // The ribbon's dialog waits for the real result.
        model.customAwaiting = model.customApplied
        XCTAssertFalse(model.customDone)
        model.setNumberFormat(.custom, custom: "0.0")
        XCTAssertFalse(model.customDone, "not before the lane ran it")
        await model.lane.idle()
        XCTAssertTrue(model.customDone)
        model.resetCustom()
        XCTAssertFalse(model.customDone)
        await model.close()
    }

    // MARK: Sizes

    func testRowHeightsColumnWidthsAndAutoFit() async throws {
        let model = try await blankModel()
        try await fill(model, [["A rather long text", 2]])
        try await select(model, "A1:B2")
        model.setRowHeight(30)
        model.setColumnWidth(75)
        await model.lane.idle()
        XCTAssertEqual(model.rowHeightPoints, 30, accuracy: 0.01)
        XCTAssertEqual(model.columnWidthPoints, 75, accuracy: 0.01)
        let layout = try XCTUnwrap(model.layout)
        let rows = SheetAxis(defaultSize: layout.defaultRowHeight, runs: layout.rowHeights, count: 10)
        XCTAssertEqual(rows.size(of: 1), 30, accuracy: 0.01, "both rows")
        model.autofitRows()
        model.autofitColumns()
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        XCTAssertNotEqual(model.rowHeightPoints, 30, "auto-fit replaces the custom height")
        XCTAssertGreaterThan(model.columnWidthPoints, 0)
        // A pointer drag on a header border; GridCraft keeps 40 pt as 39.75.
        model.resize(.column(3), points: 40)
        await model.lane.idle()
        let after = try XCTUnwrap(model.layout)
        let cols = SheetAxis(defaultSize: after.defaultColWidth, runs: after.colWidths, count: 10)
        XCTAssertEqual(cols.size(of: 3), 40, accuracy: 0.5)
        // Whole columns size only the used rows.
        model.select(range: SheetSelection.columns(0, 1).range, active: SheetCell(row: 0, col: 0))
        XCTAssertEqual(model.sizeRows, "1:1")
        XCTAssertEqual(model.sizeColumns, "A:B")
        await model.close()
    }

    // MARK: Keyboard

    func testTheShortcutsOnTheModel() async throws {
        let model = try await blankModel()
        try await fill(model, [["Top", 1], ["", ""]])
        // ⌘B bolds and unbolds; a second delivery of one press is dropped.
        try await select(model, "A1")
        XCTAssertTrue(model.shortcut(.bold))
        model.shortcut(.bold)
        await model.lane.idle()
        let bold = try await style(model, "A1")
        XCTAssertTrue(bold.bold, "the double delivery is one press")
        // ⌘D on one row fills from the row above.
        try await select(model, "A2:B2")
        model.shortcut(.fillDown)
        await model.lane.idle()
        let filled = try await texts(model, "A2:B2")
        XCTAssertEqual(filled, ["Top", "1"])
        // ⇧-arrows extend from the active cell.
        try await select(model, "A1")
        model.shortcut(.extendDown)
        model.shortcut(.extendRight)
        XCTAssertEqual(model.currentSelection.a1, "A1:B2")
        XCTAssertEqual(model.selection, SheetCell(row: 0, col: 0))
        model.shortcut(.extendUp)
        XCTAssertEqual(model.currentSelection.a1, "A1:B1")
        // Esc ends the copy marker (and GridCraft's copy: Paste Values turns off).
        model.shortcut(.copy)
        await model.lane.idle()
        XCTAssertNotNil(model.copied)
        XCTAssertTrue(model.commands.isEnabled("edit.pasteSpecial"))
        XCTAssertTrue(model.shortcut(.cancel))
        await model.lane.idle()
        XCTAssertNil(model.copied)
        XCTAssertFalse(model.commands.isEnabled("edit.pasteSpecial"))
        XCTAssertFalse(model.escape(), "nothing left to end")
        // ⌘A selects the whole sheet; Delete clears the selection's contents.
        model.shortcut(.selectAll)
        XCTAssertEqual(model.currentSelection.a1, "A1:XFD1048576")
        model.shortcut(.clear)
        await model.lane.idle()
        let cleared = try await texts(model, "A1:B2")
        XCTAssertEqual(cleared, ["", "", "", ""])
        // F2 edits; Esc cancels the edit.
        try await select(model, "C3")
        model.shortcut(.editCell)
        await model.lane.idle()
        XCTAssertTrue(model.editing)
        model.shortcut(.cancel)
        XCTAssertFalse(model.editing)
        await model.close()
    }

    /// The pointer's fill square with ⌥ or ⌃ held copies instead of continuing the series.
    func testACopyFillRepeats() async throws {
        let model = try await blankModel()
        try await fill(model, [[1], [2]])
        try await select(model, "A1:A2")
        model.fill(to: SheetRange(row: 0, col: 0, rows: 4, cols: 1), copy: true)
        await model.lane.idle()
        let shownNow3 = try await texts(model, "A1:A4")
        XCTAssertEqual(shownNow3, ["1", "2", "1", "2"])
        try await select(model, "A1:A2")
        model.fill(to: SheetRange(row: 0, col: 0, rows: 4, cols: 1))
        await model.lane.idle()
        let shownNow4 = try await texts(model, "A1:A4")
        XCTAssertEqual(shownNow4, ["1", "2", "3", "4"])
        await model.close()
    }

    // MARK: U-3 and saving

    /// Every format asks U-3 first: Cancel sends nothing; Keep Editing applies it once.
    func testAFormatAsksBeforeItChangesAFileWithDroppedContent() async throws {
        try requireEnglishStrings()
        let source = SheetsConformanceTests.root.appendingPathComponent("viewer/v01-date-filter.xlsx")
        let url = root.appendingPathComponent("v01-date-filter.xlsx")
        try FileManager.default.copyItem(at: source, to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldFormatAutosave())
        XCTAssertFalse(model.droppedList.isEmpty)
        try await select(model, "B2")
        let before = model.revision
        model.toggle(.bold)
        XCTAssertNotNil(model.changePrompt)
        model.cancelChange()
        await model.lane.idle()
        XCTAssertEqual(model.revision, before, "Cancel sends nothing")
        // The Custom field: Cancel takes nothing; Keep Editing takes the code once.
        model.setNumberFormat(.custom, custom: "0.0")
        XCTAssertNotNil(model.changePrompt)
        model.cancelChange()
        await model.lane.idle()
        XCTAssertEqual(model.customApplied, 0)
        model.setNumberFormat(.custom, custom: "0.0")
        model.keepEditing()
        await model.lane.idle()
        XCTAssertEqual(model.customApplied, 1)
        model.toggle(.bold)
        XCTAssertNil(model.changePrompt, "asked once")
        await model.lane.idle()
        let format = try await style(model, "B2")
        XCTAssertTrue(format.bold)
        await model.close()
    }

    func testBoldIsSavedAndShowsOnReopen() async throws {
        let model = try await blankModel()
        try await fill(model, [["Tea"]])
        try await select(model, "A1")
        model.toggle(.bold)
        await model.lane.idle()
        let url = model.url
        await model.close()
        let reopened = try await SheetsDocumentModel.open(url, scheduler: HeldFormatAutosave())
        try await select(reopened, "A1")
        XCTAssertTrue(reopened.cellFormat.bold)
        await reopened.close()
    }
}
