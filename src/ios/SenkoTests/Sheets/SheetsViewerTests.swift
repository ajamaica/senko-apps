import XCTest
@testable import Senko

/// Autosave work the test fires by hand.
@MainActor
private final class ManualSheetsScheduler: DocAutosaveScheduler {
    private(set) var scheduled: [(delay: TimeInterval, work: @Sendable @MainActor () -> Void, cancelled: Box)] = []

    final class Box: @unchecked Sendable { var cancelled = false }

    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork {
        let box = Box()
        scheduled.append((seconds, work, box))
        return Handle(box: box)
    }

    /// The scheduled work not cancelled since.
    var live: Int { scheduled.filter { !$0.cancelled.cancelled }.count }

    func fireLive() {
        for item in scheduled where !item.cancelled.cancelled {
            item.cancelled.cancelled = true
            item.work()
        }
    }

    private struct Handle: DocScheduledWork {
        let box: Box
        func cancel() { box.cancelled = true }
    }
}

/// The Sheets viewer (R2b): the Office list's Sheets tab, New Spreadsheet, the read-only ruling,
/// editing through the engine, undo and redo, and the debounced save.
@MainActor
final class SheetsViewerTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Settings suites this test made; tearDown removes them.
    private var suites: [String] = []

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        suites = []
    }

    private func suite(_ prefix: String) -> UserDefaults {
        let name = "\(prefix)-\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    /// A blank workbook saved as `name`.xlsx in the test folder.
    private func blank(_ name: String) async throws -> URL {
        try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
    }

    /// The source of a cell, from a fresh engine on the file.
    private func source(_ url: URL, _ a1: String, sheet: Int = 0) async throws -> String? {
        let engine = try await SheetsEngine(name: url.lastPathComponent, file: Data(contentsOf: url))
        defer { Task { try? await engine.close() } }
        let output = try await engine.run(SheetsDocumentModel.command("cell.get", ["cell": a1, "sheet": sheet]), revision: 1)
        let result = (try JSONSerialization.jsonObject(with: output.bytes) as? [String: Any])?["result"] as? [String: Any]
        let text = (result?["formula"] as? String) ?? (result?["input"] as? String)
        return text?.isEmpty == true ? nil : text
    }

    private func fixture(_ path: String) -> URL {
        SheetsConformanceTests.root.appendingPathComponent(path)
    }

    // MARK: List and naming

    func testTheSheetsListShowsSpreadsheetsOnlyAndDocsKeepsDocx() throws {
        let store = DocumentStore(root: root)
        for name in ["Budget.xlsx", "Macros.XLSM", "Data.csv", "Letter.docx", "notes.txt", ".Budget.xlsx.tmp"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Folder.xlsx"), withIntermediateDirectories: true)
        XCTAssertEqual(Set(try store.list(.spreadsheets).map(\.url.lastPathComponent)), ["Budget.xlsx", "Macros.XLSM", "Data.csv"])
        XCTAssertEqual(try store.list().map(\.url.lastPathComponent), ["Letter.docx"])
        XCTAssertEqual(DocumentStore.Kind.of(URL(fileURLWithPath: "/a/b.CSV")), .spreadsheets)
        XCTAssertEqual(DocumentStore.Kind.of(URL(fileURLWithPath: "/a/b.xls")), .spreadsheets, "R5 wave 2: .xls opens")
        XCTAssertNil(DocumentStore.Kind.of(URL(fileURLWithPath: "/a/b.xlsb")))
    }

    func testSpreadsheetNamesFollowTheDocumentRules() throws {
        let store = DocumentStore(root: root)
        let bytes = Data("x".utf8)
        let first = try store.create(title: "Spreadsheet", template: bytes, extension: "xlsx")
        let second = try store.create(title: "spreadsheet", template: bytes, extension: "xlsx")
        XCTAssertEqual([first.lastPathComponent, second.lastPathComponent], ["Spreadsheet.xlsx", "spreadsheet 2.xlsx"])
        // A document of the same title doesn't take a spreadsheet's name.
        XCTAssertEqual(try store.create(title: "Spreadsheet", template: bytes).lastPathComponent, "Spreadsheet.docx")
        // Rename and duplicate keep the extension; a typed extension isn't doubled.
        let renamed = try store.rename(first, to: "Q3/Q4 Budget.xlsx")
        XCTAssertEqual(renamed.lastPathComponent, "Q3-Q4 Budget.xlsx")
        let csv = try store.create(title: "Data", template: bytes, extension: "csv")
        XCTAssertEqual(try store.duplicate(csv).lastPathComponent, "Data copy.csv")
        XCTAssertEqual(DocumentStore.sanitized("Report.docx"), "Report")
    }

    func testNewSpreadsheetIsABlankWorkbookNamedSpreadsheet() async throws {
        try requireEnglishStrings()
        let defaults = suite("sheets-viewer")
        let model = OfficeDocumentsModel(store: DocumentStore(root: root), defaults: defaults)
        XCTAssertEqual(model.tab, .docs)
        let url = try await XCTUnwrapAsync(await model.createSpreadsheet())
        let again = try await XCTUnwrapAsync(await model.createSpreadsheet())
        XCTAssertEqual([url.lastPathComponent, again.lastPathComponent], ["Spreadsheet.xlsx", "Spreadsheet 2.xlsx"])
        XCTAssertEqual(model.tab, .sheets)
        XCTAssertEqual(Set(model.spreadsheets.map(\.title)), ["Spreadsheet", "Spreadsheet 2"])
        XCTAssertEqual(model.documents, [])
        // The last tab comes back.
        XCTAssertEqual(OfficeDocumentsModel(store: DocumentStore(root: root), defaults: defaults).tab, .sheets)
        // A real workbook: it opens, editable, with one sheet.
        let sheet = try await SheetsDocumentModel.open(url)
        XCTAssertTrue(sheet.changesAllowed)
        XCTAssertEqual(sheet.droppedList, [])
        XCTAssertEqual(sheet.sheets.count, 1)
        await sheet.close()
        let hidden = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(hidden, [], "no temp file left")
    }

    func testImportChecksSpreadsheetsWithTheEngine() async throws {
        let model = OfficeDocumentsModel(store: DocumentStore(root: root), defaults: suite("sheets-import"))
        let csv = try await XCTUnwrapAsync(await model.importFile(at: fixture("files/f08-data.csv")))
        XCTAssertEqual(csv.lastPathComponent, "f08-data.csv")
        XCTAssertEqual(model.tab, .sheets)
        let broken = root.deletingLastPathComponent().appendingPathComponent("Broken.xlsx")
        try Data("not a workbook".utf8).write(to: broken)
        let refused = await model.importFile(at: broken)
        XCTAssertNil(refused)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.spreadsheets.map(\.title), ["f08-data"])
    }

    func testSpreadsheetLinksInTheDocumentsFolderOpenInOffice() {
        let folder = OfficeEnvironment.documentsURL
        XCTAssertNotNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Budget.xlsx")))
        XCTAssertNotNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Data.CSV")))
        XCTAssertNotNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Macro.xlsm")))
        XCTAssertNotNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Old.xls")), "R5 wave 2: an .xls opens in Sheets")
        XCTAssertNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Old.xlsb")))
        XCTAssertNil(OfficeLinks.editableDocument(folder.appendingPathComponent("Sub/Budget.xlsx")))
    }

    // MARK: U-3, warn once, then edit

    /// A file whose save drops content asks before its first edit: Cancel changes nothing, Keep
    /// Editing goes ahead (and never asks again), Edit a Copy makes "‹name› copy" in the same format.
    func testAFileWithDroppedContentAsksBeforeItsFirstEdit() async throws {
        let copied = root.appendingPathComponent("Orders.xlsx")
        try FileManager.default.copyItem(at: fixture("viewer/v01-date-filter.xlsx"), to: copied)
        let before = try Data(contentsOf: copied)
        let model = try await SheetsDocumentModel.open(copied, scheduler: ManualSheetsScheduler())
        XCTAssertEqual(model.droppedList, ["Date filters"])
        XCTAssertEqual(model.notice, "Saving will remove: Date filters.")
        XCTAssertFalse(model.changesAllowed)
        // Nothing reaches the engine before the answer.
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "changed")
        model.beginEditing(typing: "9")
        XCTAssertFalse(model.editing)
        XCTAssertNotNil(model.changePrompt)
        model.cancelChange()
        XCTAssertNil(model.changePrompt)
        XCTAssertFalse(model.editing)
        _ = await model.flush()
        XCTAssertEqual(try Data(contentsOf: copied), before, "never written")
        XCTAssertFalse(model.canUndo)

        // Edit a Copy: the copy, in the source format; the original untouched.
        model.beginEditing(typing: "9")
        let copy = try await XCTUnwrapAsync(await model.editCopy(in: DocumentStore(root: root)))
        XCTAssertNil(model.changePrompt)
        XCTAssertFalse(model.editing, "the action that asked isn't applied")
        XCTAssertEqual(copy.lastPathComponent, "Orders copy.xlsx")
        let second = try await XCTUnwrapAsync(await model.editCopy(in: DocumentStore(root: root)))
        XCTAssertEqual(second.lastPathComponent, "Orders copy 2.xlsx", "the next free name, as Make a Copy")
        // Keep Editing: the edit goes ahead, autosave works, and nothing asks again.
        model.beginEditing(typing: "9")
        model.keepEditing()
        XCTAssertTrue(model.editing)
        XCTAssertEqual(model.draft, "9")
        model.commitEditing()
        model.beginEditing(typing: "8")
        XCTAssertNil(model.changePrompt)
        XCTAssertTrue(model.editing)
        model.cancelEditing()
        await model.close()
        XCTAssertNotEqual(try Data(contentsOf: copied), before, "saved after Keep Editing")
        let reopened = try await SheetsDocumentModel.open(copied)
        XCTAssertEqual(reopened.droppedList, [], "the save dropped the date filter: nothing left to warn about")
        await reopened.close()

        // The copy is checked again on open (as on Android): GridCraft saved it without the date
        // filter, so its list is empty and it edits without asking.
        let editable = try await SheetsDocumentModel.open(copy)
        XCTAssertEqual(editable.droppedList, [])
        XCTAssertTrue(editable.changesAllowed)
        editable.beginEditing(typing: "1")
        XCTAssertTrue(editable.editing)
        editable.cancelEditing()
        await editable.close()
        XCTAssertEqual(try Data(contentsOf: fixture("viewer/v01-date-filter.xlsx")).count, before.count)
    }

    /// A macro workbook named `.xlsx` lists "Macros" (its save would leave them out), and Edit a
    /// Copy writes `.xlsm`, which keeps them. The same bytes named `.xlsm` edit freely and keep them.
    func testAMacroWorkbookNamedXlsxAsksAndItsCopyIsAnXlsm() async throws {
        let renamed = root.appendingPathComponent("Budget.xlsx")
        try FileManager.default.copyItem(at: fixture("files/f05-macro.xlsm"), to: renamed)
        let before = try Data(contentsOf: renamed)
        let xlsx = try await SheetsDocumentModel.open(renamed, scheduler: ManualSheetsScheduler())
        XCTAssertEqual(xlsx.openWarnings.map(\.code), ["macros_kept"])
        XCTAssertEqual(xlsx.saveFormat, "xlsx")
        XCTAssertEqual(xlsx.droppedList, ["Macros"])
        XCTAssertEqual(xlsx.notice, "Saving will remove: Macros.")
        xlsx.beginEditing(typing: "9")
        XCTAssertNotNil(xlsx.changePrompt)
        let copy = try await XCTUnwrapAsync(await xlsx.editCopy(in: DocumentStore(root: root)))
        XCTAssertEqual(copy.lastPathComponent, "Budget copy.xlsm")
        await xlsx.close()
        XCTAssertEqual(try Data(contentsOf: renamed), before, "never written")
        let kept = try await SheetsEngine(name: copy.lastPathComponent, file: Data(contentsOf: copy))
        XCTAssertEqual(kept.openSheetWarnings.map(\.code), ["macros_kept"], "the copy keeps the VBA project")
        try await kept.close()

        let macro = root.appendingPathComponent("Budget.xlsm")
        try FileManager.default.copyItem(at: fixture("files/f05-macro.xlsm"), to: macro)
        let xlsm = try await SheetsDocumentModel.open(macro, scheduler: ManualSheetsScheduler())
        XCTAssertEqual(xlsm.droppedList, [], "an .xlsm keeps its macros: nothing to ask")
        XCTAssertEqual(xlsm.notice, "Kept, but not active here: Macros.")
        XCTAssertTrue(xlsm.changesAllowed)
        await xlsm.setCell(SheetCell(row: 9, col: 0), sheet: 0, input: "kept")
        let saved = await xlsm.flush()
        XCTAssertTrue(saved)
        XCTAssertNil(xlsm.saveNote, "an .xlsm save keeps the macros: nothing to say")
        await xlsm.close()
        let reopened = try await SheetsEngine(name: macro.lastPathComponent, file: Data(contentsOf: macro))
        XCTAssertEqual(reopened.openSheetWarnings.map(\.code), ["macros_kept"], "the VBA project is still in the file")
        try await reopened.close()
    }

    /// A save's own warnings (what it removed beyond the open's and U-3's list) are shown once each,
    /// worded from their summary; what U-3 already listed isn't repeated.
    func testASavesNewWarningsAreShownOnce() async throws {
        // A macro .xlsx after Keep Editing: its saves leave the macros out, as the prompt said.
        let url = root.appendingPathComponent("Copy.xlsx")
        try FileManager.default.copyItem(at: fixture("files/f05-macro.xlsm"), to: url)
        let model = try await SheetsDocumentModel.open(url, changesAllowed: true, scheduler: ManualSheetsScheduler())
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "1")
        let first = await model.flush()
        XCTAssertTrue(first)
        XCTAssertNil(model.saveNote, "U-3 already listed the macros")
        await model.close()

        // Workbook bytes with several sheets under a .csv name: the CSV save keeps the active one.
        let csv = root.appendingPathComponent("Sizes.csv")
        try FileManager.default.copyItem(at: fixture("files/f10-sizes.xlsx"), to: csv)
        let several = try await SheetsDocumentModel.open(csv, scheduler: ManualSheetsScheduler())
        XCTAssertGreaterThan(several.sheets.count, 1)
        await several.setCell(SheetCell(row: 0, col: 0), sheet: several.sheet, input: "1")
        _ = await several.flush()
        XCTAssertEqual(several.saveNote, "This save removed: Other sheets.")
        several.saveNote = nil
        await several.setCell(SheetCell(row: 0, col: 0), sheet: several.sheet, input: "2")
        _ = await several.flush()
        XCTAssertNil(several.saveNote, "only once")
        await several.close()
    }

    // MARK: Editing and saving

    func testAnEditShowsItsValueAndSavesOnceAfterTheDebounce() async throws {
        let store = DocumentStore(root: root)
        let url = try store.create(title: "Spreadsheet", template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        let scheduler = ManualSheetsScheduler()
        let model = try await SheetsDocumentModel.open(url, scheduler: scheduler)
        let before = try Data(contentsOf: url)
        XCTAssertFalse(model.canUndo)
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "=1+2")
        await model.setCell(SheetCell(row: 1, col: 0), sheet: 0, input: "Total")
        XCTAssertEqual(scheduler.scheduled.map { $0.delay }, [1, 1])
        XCTAssertEqual(scheduler.live, 1, "a second edit restarts the wait")
        XCTAssertEqual(model.saveState, .dirty)
        XCTAssertEqual(try Data(contentsOf: url), before, "nothing written before the debounce")
        XCTAssertTrue(model.canUndo)
        XCTAssertFalse(model.canRedo)

        scheduler.fireLive()
        try await waitUntil { model.saveState == .saved }
        await model.close()

        let reopened = try await SheetsDocumentModel.open(url)
        let view = try await reopened.engine.viewport(SheetViewport.Request(sheet: 0, row: 0, col: 0, rows: 2, cols: 1))
        XCTAssertEqual(view.cells.map(\.text), ["3", "Total"])
        XCTAssertEqual(view.cells.first?.formula, true)
        await reopened.close()
    }

    func testUndoRedoAndTheFormulaBarsRawContent() async throws {
        let url = try DocumentStore(root: root).create(title: "Undo", template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "=2*21")
        model.select(SheetCell(row: 0, col: 0))
        try await waitUntil { model.selectedInput == "=2*21" }
        XCTAssertTrue(model.selectedFormula)
        model.beginEditing()
        XCTAssertEqual(model.draft, "=2*21")
        model.cancelEditing()
        XCTAssertFalse(model.editing)

        model.undo()
        try await waitUntil { model.canRedo }
        func a1() async throws -> String? {
            try await model.engine.viewport(SheetViewport.Request(sheet: 0, row: 0, col: 0, rows: 1, cols: 1)).cells.first?.text
        }
        let undone = try await a1()
        XCTAssertNil(undone)
        model.redo()
        try await waitUntil { !model.canRedo }
        let redone = try await a1()
        XCTAssertEqual(redone, "42")
        await model.close()
    }

    func testEditsTypedQuicklyKeepTheirOrderAndMoveDown() async throws {
        let url = try DocumentStore(root: root).create(title: "Fast", template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        model.select(SheetCell(row: 0, col: 1))
        for value in ["1", "2", "=B1+B2"] {
            model.beginEditing(typing: value)
            model.draft = value
            model.commitEditing()
        }
        XCTAssertEqual(model.selection, SheetCell(row: 3, col: 1))
        try await waitUntil { model.canUndo && model.saveState == .dirty }
        await model.setCell(SheetCell(row: 5, col: 5), sheet: 0, input: "x")
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: 0, row: 0, col: 1, rows: 3, cols: 1))
        XCTAssertEqual(view.cells.map(\.text), ["1", "2", "3"])
        XCTAssertNil(model.errorMessage)
        await model.close()
    }

    func testCSVSavesAsCSV() async throws {
        let url = root.appendingPathComponent("f08-data.csv")
        try FileManager.default.copyItem(at: fixture("files/f08-data.csv"), to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        XCTAssertEqual(model.saveFormat, "csv")
        await model.setCell(SheetCell(row: 3, col: 0), sheet: 0, input: "East")
        await model.close()
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("Region,Sales"), text)
        XCTAssertTrue(text.contains("East"), text)
    }

    // MARK: Geometry

    func testAxesPlaceLinesAndFindThemBack() {
        let axis = SheetAxis(defaultSize: 15, runs: [SheetSizeRun(start: 2, count: 2, size: 30), SheetSizeRun(start: 5, count: 1, size: 15, hidden: true)],
                             count: 10_000)
        XCTAssertEqual(axis.offset(of: 0), 0)
        XCTAssertEqual(axis.offset(of: 2), 30)
        XCTAssertEqual(axis.offset(of: 4), 90)
        XCTAssertEqual(axis.offset(of: 6), 105, "row 6 follows row 4 directly: row 5 is hidden")
        XCTAssertEqual(axis.size(of: 5), 0)
        XCTAssertEqual(axis.index(at: 0), 0)
        XCTAssertEqual(axis.index(at: 44), 2)
        XCTAssertEqual(axis.index(at: 100), 4)
        XCTAssertEqual(axis.index(at: 105), 6, "never the hidden row")
        XCTAssertEqual(axis.index(at: 120), 7)
        XCTAssertEqual(axis.index(at: 1e9), 9_999)
        XCTAssertEqual(axis.length, 15 * 10_000 + 30 - 15)
        XCTAssertEqual(SheetCell(row: 0, col: 0).a1, "A1")
        XCTAssertEqual(SheetCell(row: 9, col: 26).a1, "AA10")
        XCTAssertEqual(SheetCell.columnName(16_383), "XFD")
    }

    func testTheGridDrawsAStyledWorkbookWithoutTouchingTheMainThreadEngine() async throws {
        let model = try await SheetsDocumentModel.open(fixture("files/f09-styles.xlsx"))
        model.grid.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        model.grid.layoutIfNeeded()
        try await waitUntil { model.cache.cell(0, 0) != nil }
        XCTAssertEqual(model.cache.cell(0, 0)?.text, "Bold Arial")
        XCTAssertEqual(model.cache.cell(1, 0)?.style.fill, UIColor(sheet: SheetColor(rgb: 0xFFFF00)))
        // VoiceOver reads cells as a data table.
        let all = model.grid.accessibilityElements ?? []
        let elements = all.compactMap { $0 as? SheetCellElement }
        let a1 = try XCTUnwrap(elements.first { $0.accessibilityIdentifier == "sheets.cell.A1" })
        XCTAssertEqual(a1.accessibilityLabel, "A1")
        XCTAssertEqual(a1.accessibilityValue, "Bold Arial")
        XCTAssertEqual(model.grid.accessibilityRowCount(), model.grid.rows.count)
        // The column and row headers are header elements (R2 carry-over); a cell offers the menu.
        let headers = all.compactMap { $0 as? SheetHeaderElement }
        let columnA = try XCTUnwrap(headers.first { $0.accessibilityIdentifier == "sheets.header.column.A" })
        XCTAssertTrue(columnA.accessibilityTraits.contains(.header))
        XCTAssertNotNil(headers.first { $0.accessibilityIdentifier == "sheets.header.row.1" })
        XCTAssertTrue((all.first as? SheetHeaderElement)?.accessibilityIdentifier == "sheets.header.column.A", "column headers come first")
        let headerForB = model.grid.accessibilityHeaderElements(forColumn: 1)?.first as? SheetHeaderElement
        XCTAssertEqual(headerForB?.accessibilityIdentifier, "sheets.header.column.B")
        let actions = a1.accessibilityCustomActions?.map(\.name) ?? []
        XCTAssertGreaterThanOrEqual(actions.count, 8, "the menu's enabled items: \(actions)")
        // A tile draws.
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256))
        _ = renderer.image { context in
            if let input = model.grid.renderInput {
                SheetRenderer.drawCells(in: CGRect(x: 0, y: 0, width: 256, height: 256), input, rowLimit: 0..<100, colLimit: 0..<30,
                                        context: context.cgContext)
            }
        }
        // Under Ask Senko's sheet and the keyboard the cells give way to the sheet's field.
        model.grid.accessibilityElementsHidden = true
        XCTAssertEqual(model.grid.accessibilityElements?.count, 0)
        model.grid.accessibilityElementsHidden = false
        XCTAssertEqual(model.grid.accessibilityElements?.count, all.count)
        await model.close()
    }

    /// Scrolling a 10,000-row sheet: 300 frames of a fast fling (300 points a frame, 18,000 points
    /// a second), each laid out and drawn on the main thread as Core Animation would. Prints the
    /// main thread's work per frame; cells arrive between frames from the Sheets queue.
    func testScrollingATenThousandRowSheetTiming() async throws {
        try await scrollTiming(dark: false)
    }

    /// The same in dark mode, with a dark font colour on a column and a dark number-format colour
    /// on the negatives, so every drawn cell goes through the palette's 3:1 lightening.
    func testScrollingATenThousandRowSheetTimingInDarkMode() async throws {
        try await scrollTiming(dark: true)
    }

    /// Prints the frame times, and holds the 95th percentile to a generous ceiling (32 ms) so a
    /// regression that makes scrolling unusable fails even in a Debug build.
    private func scrollTiming(dark: Bool) async throws {
        let engine = try await SheetsEngine()
        var revision: UInt64 = 1
        for chunk in 0..<10 {
            let values: [[Any]] = (0..<1000).map { r in
                let row = chunk * 1000 + r
                return ["Item \(row)", row, Double(row) * 1.25, row % 7 == 0 ? "Seven" : "", row * 3, "Note \(row % 13)", -Double(row) / 3, row % 2 == 0]
            }
            let commands: [[String: Any]] = [["id": "range.setValues", "params": ["range": "A\(chunk * 1000 + 1)", "values": values]]]
            revision = try await engine.edit(JSONSerialization.data(withJSONObject: commands), revision: revision).revision
        }
        let styling: [[String: Any]] = [
            ["id": "home.numberFormat", "params": ["range": "C1:C10000", "code": "#,##0.00;[Red]-#,##0.00"]],
            ["id": "home.fillColor", "params": ["range": "A1:H1", "color": "#DDEBF7"]],
            ["id": "home.bold", "params": ["range": "A1:H1", "on": true]],
            ["id": "home.fontColor", "params": ["range": "E1:E10000", "color": "#1F3864"]],
            ["id": "home.numberFormat", "params": ["range": "G1:G10000", "code": "0.00;[Color 9]-0.00"]],
        ]
        _ = try await engine.edit(JSONSerialization.data(withJSONObject: styling), revision: revision)
        let saved = try await engine.save(as: "xlsx")
        try await engine.close()
        let url = root.appendingPathComponent(dark ? "BigDark.xlsx" : "Big.xlsx")
        try saved.bytes.write(to: url)

        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.addSubview(model.grid)
        model.grid.overrideUserInterfaceStyle = dark ? .dark : .light
        model.grid.frame = CGRect(x: 0, y: 0, width: 402, height: 620)
        window.isHidden = false
        model.grid.layoutIfNeeded()
        try await waitUntil { model.cache.cell(0, 0) != nil }
        func drawPending(_ view: UIView) {
            view.layer.displayIfNeeded()
            for child in view.subviews where !child.isHidden { drawPending(child) }
        }
        drawPending(model.grid)
        var frames: [Double] = []
        var blank = 0
        let scroll = model.grid.scrollView
        for step in 1...300 {
            let start = CACurrentMediaTime()
            scroll.contentOffset = CGPoint(x: 0, y: Double(step) * 300)
            model.grid.layoutIfNeeded()
            drawPending(model.grid)
            frames.append((CACurrentMediaTime() - start) * 1000)
            let row = model.grid.rows.index(at: scroll.contentOffset.y / model.zoom)
            if model.cache.cell(row, 0) == nil { blank += 1 }
            try await Task.sleep(for: .milliseconds(16))
        }
        let sorted = frames.sorted()
        let median = sorted[sorted.count / 2], p95 = sorted[sorted.count * 95 / 100], worst = sorted.last ?? 0
        XCTAssertEqual(model.grid.palette.dark, dark)
        print(String(format: "SENKO-TIMING ios grid scroll 10000 rows (\(dark ? "dark" : "light")): frames %d, main-thread ms median %.2f p95 %.2f max %.2f, frames whose top row hadn't arrived %d, reached row %d",
                     frames.count, median, p95, worst, blank, model.grid.rows.index(at: scroll.contentOffset.y / model.zoom)))
        // Parity ruling (R5): the timing tests log their numbers and assert only a generous ceiling.
        XCTAssertLessThan(p95, 32, "p95 main-thread work per frame")
        XCTAssertGreaterThan(model.grid.rows.index(at: scroll.contentOffset.y / model.zoom), 5_000, "it really scrolled (M8)")
        await model.close()
    }

    /// R5: the same fling scaled up to a 100,000-row sheet (10 columns: a million cells, just under the
    /// engine's 1,048,576-cell limit). An `.xlsx` that size passes GridCraft's 2,097,152-element XML cap
    /// on save, so the sheet comes in as CSV and the model styles it as the 10,000-row test does. Three
    /// runs of 200 frames: from the top, from row 50,000 and up from the end, so the far rows, the long
    /// axis and the cache's eviction are all exercised. Prints the main thread's work per frame, how many
    /// frames showed a top row that hadn't arrived yet, and how long the workbook took to open.
    func testScrollingAHundredThousandRowSheetTiming() async throws {
        let rowCount = 100_000
        var text = ""
        text.reserveCapacity(rowCount * 80)
        for row in 0..<rowCount {
            text += "Item \(row),\(row),\(Double(row) * 1.25),\(row % 7 == 0 ? "Seven" : ""),\(row * 3),Note \(row % 13),"
            text += "\(-Double(row) / 3),\(row % 2 == 0 ? "TRUE" : "FALSE"),R\(row % 101),\(Double(row % 997) / 7)\n"
        }
        let url = root.appendingPathComponent("Huge.csv")
        try Data(text.utf8).write(to: url)
        let opening = CACurrentMediaTime()
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        let openMs = (CACurrentMediaTime() - opening) * 1000
        for (id, params) in [("home.numberFormat", ["range": "C1:C\(rowCount)", "code": "#,##0.00;[Red]-#,##0.00"]),
                             ("home.fillColor", ["range": "A1:J1", "color": "#DDEBF7"]),
                             ("home.bold", ["range": "A1:J1", "on": true]),
                             ("home.fontColor", ["range": "E1:E\(rowCount)", "color": "#1F3864"]),
                             ("home.numberFormat", ["range": "G1:G\(rowCount)", "code": "0.00;[Color 9]-0.00"])] as [(String, [String: Any])] {
            let outcome = await model.applyForTesting(id, params)
            guard case .done = outcome else { return XCTFail("\(id): \(outcome)") }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        defer { window.isHidden = true }
        window.addSubview(model.grid)
        model.grid.frame = CGRect(x: 0, y: 0, width: 402, height: 620)
        window.isHidden = false
        model.grid.layoutIfNeeded()
        try await waitUntil { model.cache.cell(0, 0) != nil }
        func drawPending(_ view: UIView) {
            view.layer.displayIfNeeded()
            for child in view.subviews where !child.isHidden { drawPending(child) }
        }
        drawPending(model.grid)
        var frames: [Double] = []
        var blank = 0
        let scroll = model.grid.scrollView
        let rows = model.grid.rows
        var reached = 0
        // From the top, from the middle, and up from the end: 200 frames each, 300 points a frame.
        let starts = [0.0, rows.offset(of: 50_000) * model.zoom, rows.offset(of: rowCount - 1) * model.zoom]
        var moved: [Double] = []
        for (run, origin) in starts.enumerated() {
            let direction: Double = run == 2 ? -1 : 1
            // The offset the run starts from, as the scroll view took it (fix round 2, N4).
            scroll.contentOffset = CGPoint(x: 0, y: origin)
            model.grid.layoutIfNeeded()
            let before = scroll.contentOffset.y
            for step in 1...200 {
                let start = CACurrentMediaTime()
                scroll.contentOffset = CGPoint(x: 0, y: max(0, origin + direction * Double(step) * 300))
                model.grid.layoutIfNeeded()
                drawPending(model.grid)
                frames.append((CACurrentMediaTime() - start) * 1000)
                let row = model.grid.rows.index(at: scroll.contentOffset.y / model.zoom)
                if model.cache.cell(row, 0) == nil { blank += 1 }
                reached = max(reached, row)
                try await Task.sleep(for: .milliseconds(16))
            }
            moved.append(scroll.contentOffset.y - before)
        }
        let sorted = frames.sorted()
        let median = sorted[sorted.count / 2], p95 = sorted[sorted.count * 95 / 100], worst = sorted.last ?? 0
        print(String(format: "SENKO-TIMING ios grid scroll 100000 rows: open ms %.0f, frames %d, main-thread ms median %.2f p95 %.2f max %.2f, frames whose top row hadn't arrived %d, rows %d",
                     openMs, frames.count, median, p95, worst, blank, model.grid.rows.count))
        // Parity ruling (R5): the timing tests log their numbers and assert only a generous ceiling.
        XCTAssertLessThan(p95, 32, "p95 main-thread work per frame")
        XCTAssertGreaterThan(reached, 96_000, "it reached the sheet's last rows (M8)")
        // Each run really moved 200 frames of 300 points: down, down, then up (fix round 2, N4).
        XCTAssertEqual(moved.count, 3)
        XCTAssertGreaterThan(moved[0], 59_000, "\(moved)")
        XCTAssertGreaterThan(moved[1], 59_000, "\(moved)")
        XCTAssertLessThan(moved[2], -59_000, "\(moved)")
        await model.close()
    }

    // MARK: Fix round 1: the lane

    /// I1: a double tap on a formula cell right after another cell opens the formula, never the
    /// other cell's text or the shown value, and committing it unchanged writes nothing.
    func testADoubleTapOnAFormulaEditsItsSourceAndKeepsIt() async throws {
        let url = try await blank("Lane")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "Rent")
        await model.setCell(SheetCell(row: 1, col: 1), sheet: 0, input: "1200")
        await model.setCell(SheetCell(row: 2, col: 1), sheet: 0, input: "450.5")
        await model.setCell(SheetCell(row: 4, col: 1), sheet: 0, input: "=SUM(B2:B4)")
        model.select(SheetCell(row: 0, col: 0))
        try await waitUntil { model.selectedInput == "Rent" }
        let revision = model.revision
        // The grid's double tap: select, then edit, in one go.
        model.select(SheetCell(row: 4, col: 1))
        XCTAssertNotEqual(model.selectedInput, "Rent", "never the last cell's source")
        model.beginEditing()
        XCTAssertFalse(model.editing, "the field waits for the source")
        try await waitUntil { model.editing }
        XCTAssertEqual(model.draft, "=SUM(B2:B4)")
        model.commitEditing()
        await model.lane.idle()
        XCTAssertEqual(model.revision, revision, "an unchanged draft writes nothing")
        // An edit that does change it still goes through.
        model.select(SheetCell(row: 4, col: 1))
        model.beginEditing()
        try await waitUntil { model.editing }
        model.draft = "=SUM(B2:B3)"
        model.commitEditing()
        let closed = await model.close()
        XCTAssertTrue(closed)
        let kept = try await source(url, "B5")
        XCTAssertEqual(kept, "=SUM(B2:B3)")
    }

    /// I1: a value shown formatted ("1,234.50") edits as its source (1234.5).
    func testEditingAFormattedValueStartsFromItsSource() async throws {
        let engine = try await SheetsEngine()
        _ = try await engine.edit(Data(##"[{"id":"cell.set","params":{"cell":"A1","input":"1234.5"}},{"id":"home.numberFormat","params":{"range":"A1","code":"#,##0.00"}}]"##.utf8),
                                  revision: 1)
        let bytes = try await engine.save(as: "xlsx").bytes
        try await engine.close()
        let url = try DocumentStore(root: root).create(title: "Formatted", template: bytes, extension: "xlsx")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        model.grid.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        model.grid.layoutIfNeeded()
        try await waitUntil { model.cache.cell(0, 0) != nil }
        XCTAssertEqual(model.cache.cell(0, 0)?.text, "1,234.50")
        model.select(SheetCell(row: 0, col: 1))
        model.select(SheetCell(row: 0, col: 0))
        model.beginEditing()
        try await waitUntil { model.editing }
        XCTAssertEqual(model.draft, "1234.5")
        model.cancelEditing()
        await model.close()
    }

    /// I2: Back right after a commit (no wait): the value is in the file.
    func testBackRightAfterACommitSavesIt() async throws {
        let url = try await blank("Back")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        model.beginEditing(typing: "42")
        model.commitEditing()
        let closed = await model.close()
        XCTAssertTrue(closed)
        let saved = try await source(url, "A1")
        XCTAssertEqual(saved, "42")
        // Closed: nothing more is taken.
        model.beginEditing(typing: "x")
        XCTAssertFalse(model.editing)
    }

    /// I2: an autosave fired just before Back, and an open draft at Back, both land before the close.
    func testBackDuringAnAutosaveWaitsAndSavesTheDraft() async throws {
        let url = try await blank("Held")
        let scheduler = ManualSheetsScheduler()
        let model = try await SheetsDocumentModel.open(url, scheduler: scheduler)
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "first")
        scheduler.fireLive()
        model.select(SheetCell(row: 1, col: 0))
        model.beginEditing(typing: "second")
        let closed = await model.close()
        XCTAssertTrue(closed)
        let first = try await source(url, "A1"), second = try await source(url, "A2")
        XCTAssertEqual([first, second], ["first", "second"])
    }

    /// Rapid commit, select and undo: in order, with no alert, and the undo leaves the cell empty.
    func testRapidCommitSelectAndUndoStayInOrder() async throws {
        let url = try await blank("Rapid")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "keep")
        model.select(SheetCell(row: 0, col: 1))
        model.beginEditing(typing: "gone")
        model.commitEditing()
        model.select(SheetCell(row: 3, col: 3))
        model.undo()
        // A second ⌘Z past what's queued, and a third with an empty history, stay quiet (M3).
        model.undo()
        model.undo()
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        let closed = await model.close()
        XCTAssertTrue(closed)
        let a1 = try await source(url, "A1"), b1 = try await source(url, "B1")
        XCTAssertNil(b1)
        XCTAssertNil(a1, "two undos took both edits back")
    }

    /// I3: Share right after an edit shares a file that holds it.
    func testShareRightAfterAnEditFlushesFirst() async throws {
        let url = try await blank("Share")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        model.beginEditing(typing: "=6*7")
        model.commitEditing()
        XCTAssertEqual(model.saveState, .dirty, "unsaved from the moment it's committed")
        let flushed = await model.flush()
        XCTAssertTrue(flushed)
        XCTAssertEqual(model.saveState, .saved)
        let shared = try await source(url, "A1")
        XCTAssertEqual(shared, "=6*7")
        await model.close()
    }

    /// I3/I4: a save that fails says so, and the flush says false (Share then sends nothing).
    func testAFailedSaveIsShownAndFlushRefuses() async throws {
        let folder = root.appendingPathComponent("Gone", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = try DocumentStore(root: folder).create(title: "Lost", template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        try FileManager.default.removeItem(at: folder)
        model.beginEditing(typing: "1")
        model.commitEditing()
        let flushed = await model.flush()
        XCTAssertFalse(flushed)
        XCTAssertNotNil(model.saveFailure, "its own Couldn't Save alert")
        XCTAssertNil(model.errorMessage)
        if case .failed = model.saveState {} else { XCTFail("\(model.saveState)") }
        model.saveFailure = nil
        let closed = await model.close()
        XCTAssertFalse(closed, "Back keeps the screen and asks")
        XCTAssertNotNil(model.closeFailure)
        XCTAssertFalse(model.closing)
        let discarded = await model.close(discarding: true)
        XCTAssertTrue(discarded)
    }

    /// M1: the first formula typed into a CSV notes that CSV keeps values.
    func testAFormulaInACSVGetsTheNoteOnce() async throws {
        let url = root.appendingPathComponent("f08-data.csv")
        try FileManager.default.copyItem(at: fixture("files/f08-data.csv"), to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        model.beginEditing(typing: "=1+1")
        model.commitEditing()
        XCTAssertNotNil(model.toast)
        model.toast = nil
        model.beginEditing(typing: "=2+2")
        model.commitEditing()
        XCTAssertNil(model.toast)
        await model.close()
    }

    /// M5: a delete waits for a save writing the file, so the file stays gone.
    func testDiscardWaitsForARunningSave() async throws {
        let url = try await blank("Doomed")
        let scheduler = ManualSheetsScheduler()
        let model = try await SheetsDocumentModel.open(url, scheduler: scheduler)
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "x")
        scheduler.fireLive()
        await model.discard()
        try FileManager.default.removeItem(at: url)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// M4: one window per spreadsheet.
    func testASecondClaimOnAnOpenSpreadsheetIsRefused() {
        let url = root.appendingPathComponent("One.xlsx")
        let first = OfficeOpenDocuments.claimSheet(url)
        XCTAssertNotNil(first)
        XCTAssertNil(OfficeOpenDocuments.claimSheet(root.appendingPathComponent("ONE.xlsx")))
        XCTAssertTrue(OfficeOpenDocuments.isSheetOpen(url))
        OfficeOpenDocuments.releaseSheet(first!)
        let again = OfficeOpenDocuments.claimSheet(url)
        XCTAssertNotNil(again)
        OfficeOpenDocuments.releaseSheet(again!)
        XCTAssertEqual(OfficeOpenDocuments.openSheets, 0)
    }

    /// M6: imports over 64 MiB are refused before reading; a checked import keeps its bytes.
    func testImportsAreCappedAndKeepTheCheckedCopy() async throws {
        try requireEnglishStrings()
        let model = OfficeDocumentsModel(store: DocumentStore(root: root), defaults: suite("sheets-cap"))
        let big = root.deletingLastPathComponent().appendingPathComponent("Big.csv")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(OfficeDocumentsModel.maxImportBytes + 1))
        try handle.close()
        let refused = await model.importFile(at: big)
        XCTAssertNil(refused)
        XCTAssertEqual(model.errorMessage, "This spreadsheet is larger than 64 MB, so Senko can't import it.")
        model.errorMessage = nil
        let imported = try await XCTUnwrapAsync(await model.importFile(at: fixture("files/f09-styles.xlsx")))
        XCTAssertEqual(try Data(contentsOf: imported), try Data(contentsOf: fixture("files/f09-styles.xlsx")))
        let hidden = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(hidden, [], "no staged file left")
    }

    // MARK: Fix round 2

    /// Extra undos past the end are dropped at the start of their lane step, from the history state,
    /// not from GridCraft's message.
    func testUndoPastTheEndIsDecidedByHistoryNotText() async throws {
        let url = try await blank("History")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        XCTAssertFalse(model.canUndo)
        model.undo()
        await model.lane.idle()
        XCTAssertEqual(model.skippedHistorySteps, 0, "an empty history doesn't even queue")
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "1")
        let revision = model.revision
        for _ in 0..<3 { model.undo() }
        await model.lane.idle()
        XCTAssertEqual(model.skippedHistorySteps, 2)
        XCTAssertEqual(model.revision, revision + 1, "one undo ran")
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.canRedo)
        await model.close()
    }

    /// A draft typed while a sheet switch waits in the lane lands on the sheet it was typed on.
    func testADraftOpenAtASheetSwitchStaysOnItsSheet() async throws {
        let url = root.appendingPathComponent("f10-sizes.xlsx")
        try FileManager.default.copyItem(at: fixture("files/f10-sizes.xlsx"), to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        XCTAssertEqual(model.sheet, 0)
        model.select(SheetCell(row: 6, col: 4))
        model.show(sheet: 1)
        // Typed after the switch was asked for, before it ran.
        model.beginEditing(typing: "stays")
        await model.lane.idle()
        XCTAssertEqual(model.sheet, 1)
        let closed = await model.close()
        XCTAssertTrue(closed)
        let first = try await source(url, "E7", sheet: 0), second = try await source(url, "E7", sheet: 1)
        XCTAssertEqual(first, "stays")
        XCTAssertNil(second)
    }

    /// A failed source read for an edit says so (here the session is gone under the model).
    func testAFailedSourceReadForAnEditShowsAnAlert() async throws {
        try requireEnglishStrings()
        let url = try await blank("Unreadable")
        let model = try await SheetsDocumentModel.open(url, scheduler: ManualSheetsScheduler())
        try await model.engine.close()
        model.select(SheetCell(row: 2, col: 2))
        model.beginEditing()
        XCTAssertTrue(model.loadingEdit)
        await model.lane.idle()
        XCTAssertFalse(model.loadingEdit)
        XCTAssertFalse(model.editing)
        XCTAssertEqual(model.errorMessage, "Senko couldn't read this cell, so it can't be edited right now.")
    }

    /// iPad: the Office list won't rename or delete a spreadsheet open in another window.
    func testTheListWontRenameOrDeleteASpreadsheetOpenElsewhere() throws {
        try requireEnglishStrings()
        let model = OfficeDocumentsModel(store: DocumentStore(root: root), defaults: suite("sheets-open"))
        let url = try DocumentStore(root: root).create(title: "Shared", template: Data("x".utf8), extension: "xlsx")
        model.refresh()
        let token = try XCTUnwrap(OfficeOpenDocuments.claimSheet(url))
        defer { OfficeOpenDocuments.releaseSheet(token) }
        let row = try XCTUnwrap(model.spreadsheets.first)
        model.delete(row)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(model.errorMessage, "This spreadsheet is open in another window. Close it there first.")
        model.errorMessage = nil
        model.rename(url: url, to: "Other")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(model.errorMessage)
    }

    /// A staging file a killed import left is removed at the next import (a fresh one is kept).
    func testStaleImportStagingIsRemoved() async throws {
        let store = DocumentStore(root: root)
        let stale = try store.stagingURL(), fresh = try store.stagingURL()
        try Data("x".utf8).write(to: stale)
        try Data("y".utf8).write(to: fresh)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: stale.path)
        let model = OfficeDocumentsModel(store: store, defaults: suite("sheets-staging"))
        _ = await model.importFile(at: fixture("files/f08-data.csv"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path), "another window's import in progress")
    }

    // MARK: Helpers

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("timed out waiting")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
