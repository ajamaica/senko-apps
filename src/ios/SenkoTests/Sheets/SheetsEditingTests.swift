import XCTest
@testable import Senko

/// The clipboard as a test holds it.
@MainActor
private final class MemoryPasteboard: SheetsPasteboard {
    var text: String?
    var html: String?
    var hasText: Bool { text != nil }

    func write(text: String, html: String?) {
        self.text = text
        self.html = html
    }

    func read() -> (text: String?, html: String?) { (text, html) }
}

/// Autosave that never fires (closing still saves).
private struct HeldAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// R3 Part 1 (R3b): editing the grid and U-3. The rules without the engine (U-3's list, the
/// ask-once state, Edit a Copy's format, CSV's one sheet, the menu from `SS_COMMANDS`, the
/// clipboard, sheet-name reasons, the selection's forms), then every command the grid sends,
/// run through the model on the real engine and checked in the viewport afterwards.
@MainActor
final class SheetsEditingTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func fixture(_ path: String) -> URL {
        SheetsConformanceTests.root.appendingPathComponent(path)
    }

    private func warning(_ code: String, _ effect: SheetWarning.Effect, _ summary: String?) -> SheetWarning {
        SheetWarning(code: code, message: "message of \(code)", effect: effect, summary: summary)
    }

    /// A blank workbook in the test folder, open in a model with a test clipboard.
    private func blankModel(_ name: String = "Book") async throws -> (SheetsDocumentModel, MemoryPasteboard) {
        let url = try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        let board = MemoryPasteboard()
        model.pasteboard = board
        return (model, board)
    }

    /// The shown text of a rectangle, row by row ("" for empty cells).
    private func texts(_ model: SheetsDocumentModel, _ a1: String, sheet: Int? = nil) async throws -> [[String]] {
        let range = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: sheet ?? model.sheet, row: range.row, col: range.col,
                                                                         rows: range.rows, cols: range.cols))
        var grid = Array(repeating: Array(repeating: "", count: range.cols), count: range.rows)
        for cell in view.cells where cell.row >= range.row && cell.col >= range.col {
            grid[cell.row - range.row][cell.col - range.col] = cell.text
        }
        return grid
    }

    private func fill(_ model: SheetsDocumentModel, _ values: [[Any]], at a1: String = "A1") async throws {
        let outcome = await model.applyForTesting("range.setValues", ["range": a1, "values": values, "sheet": model.sheet])
        guard case .done = outcome else { return XCTFail("range.setValues: \(outcome)") }
    }

    // MARK: Rules

    func testTheDroppedListForEachKindOfFile() throws {
        try requireEnglishStrings()
        XCTAssertEqual(SheetsDroppedList.build(warnings: [], fileExtension: "xlsx"), [])
        // Dropped summaries, deduplicated, in the engine's order; kept and changed aren't listed.
        let mixed = [warning("date_filters", .dropped, "Date filters"), warning("external_links_kept", .kept, "Links to other workbooks"),
                     warning("no_styles", .changed, "Formatting (the file has none)"), warning("charts", .dropped, "Chart formatting"),
                     warning("date_filters", .dropped, "Date filters")]
        XCTAssertEqual(SheetsDroppedList.build(warnings: mixed, fileExtension: "xlsx"), ["Date filters", "Chart formatting"])
        // An unknown upstream warning is `other` / `dropped`.
        let other = warning("other", .dropped, "Content Senko can't keep")
        XCTAssertEqual(SheetsDroppedList.build(warnings: [other], fileExtension: "xlsx"), ["Content Senko can't keep"])
        // A warning without a summary falls back to its message.
        XCTAssertEqual(SheetsDroppedList.build(warnings: [warning("other", .dropped, nil)], fileExtension: "xlsx"), ["message of other"])
        // A macro workbook named .xlsx gets "Macros"; an .xlsm keeps them, so no list.
        let macros = [warning("macros_kept", .kept, "Macros")]
        XCTAssertEqual(SheetsDroppedList.build(warnings: macros, fileExtension: "xlsx"), ["Macros"])
        XCTAssertEqual(SheetsDroppedList.build(warnings: macros, fileExtension: "XLSX"), ["Macros"])
        XCTAssertEqual(SheetsDroppedList.build(warnings: macros, fileExtension: "xlsm"), [])
        XCTAssertEqual(SheetsDroppedList.build(warnings: macros + [warning("macros_missing", .dropped, "Macros")], fileExtension: "xlsx"), ["Macros"])
        // The list is kept by code: a save's own warnings are matched by code, in any language.
        XCTAssertEqual(SheetsDroppedList.codes(warnings: macros, fileExtension: "xlsx"), ["macros_left_out"])
        XCTAssertEqual(SheetsDroppedList.codes(warnings: macros, fileExtension: "xlsm"), [])
        XCTAssertEqual(SheetsDroppedList.codes(warnings: mixed, fileExtension: "xlsx"), ["date_filters", "charts"])
        XCTAssertEqual(SheetsDroppedList.entries(warnings: macros + [warning("macros_missing", .dropped, "Macros")], fileExtension: "xlsx").map(\.code),
                       ["macros_missing"], "a dropped macro warning already lists them")
        // The once-shown note, worded from effect and summary.
        XCTAssertEqual(SheetsDroppedList.notice(warnings: mixed, fileExtension: "xlsx"),
                       "Saving will remove: Date filters, Chart formatting.\nSaving will change: Formatting (the file has none).\nKept, but not active here: Links to other workbooks.")
        XCTAssertEqual(SheetsDroppedList.notice(warnings: macros, fileExtension: "xlsx"), "Saving will remove: Macros.")
        XCTAssertEqual(SheetsDroppedList.notice(warnings: macros, fileExtension: "xlsm"), "Kept, but not active here: Macros.")
        XCTAssertNil(SheetsDroppedList.notice(warnings: [], fileExtension: "csv"))
    }

    func testEditACopysFormat() {
        let macros = [warning("macros_kept", .kept, "Macros")]
        XCTAssertEqual(SheetsDroppedList.copyFormat(fileExtension: "xlsx", warnings: macros), "xlsm")
        XCTAssertEqual(SheetsDroppedList.copyFormat(fileExtension: "xlsx", warnings: [warning("charts", .dropped, "Chart formatting")]), "xlsx")
        XCTAssertEqual(SheetsDroppedList.copyFormat(fileExtension: "xlsm", warnings: macros), "xlsm")
        XCTAssertEqual(SheetsDroppedList.copyFormat(fileExtension: "csv", warnings: []), "csv")
        XCTAssertEqual(SheetsDroppedList.copyFormat(fileExtension: "tsv", warnings: []), "tsv")
    }

    func testTheMenuFollowsSSCommands() throws {
        try requireEnglishStrings()
        let ids = SheetsAction.allCases.map(\.commandID)
        var all = Dictionary(uniqueKeysWithValues: ids.map { ($0, true) })
        all["edit.pasteSpecial"] = false
        all["data.sortDescending"] = false
        all["home.deleteColumns"] = nil
        let commands = SheetsCommandState(enabled: all)
        func entries(_ selection: SheetSelection, canPaste: Bool = true, _ state: SheetsCommandState = commands) -> [SheetsMenuEntry] {
            SheetsMenu.entries(selection: selection, commands: state, canPaste: canPaste)
        }
        func leaves(_ list: [SheetsMenuEntry]) -> [String: Bool] {
            Dictionary(uniqueKeysWithValues: list.flatMap(\.leaves).map { ($0.title, $0.enabled) })
        }
        let one = SheetSelection(cell: SheetCell(row: 2, col: 1))
        let single = leaves(entries(one))
        XCTAssertEqual(single, ["Cut": true, "Copy": true, "Paste": true, "Fill": true, "Series…": true, "Clear Contents": true,
                                "Entire Rows Above": true, "Entire Columns Left": true, "Entire Rows": true, "Entire Columns": false,
                                "Sort Ascending": true, "Sort Descending": false, "Filter": true,
                                "Insert Chart…": true, "Insert PivotTable…": true],
                       "Paste Values hides while disabled; a missing command is disabled")
        XCTAssertEqual(entries(one).flatMap(\.children).compactMap { $0.action == nil ? $0.title : nil }, ["Insert", "Delete"])
        XCTAssertEqual(leaves(entries(one, canPaste: false))["Paste"], false, "nothing on the clipboard")
        all["edit.pasteSpecial"] = true
        XCTAssertEqual(leaves(entries(one, SheetsCommandState(enabled: all)))["Paste Values"], true, "shown while enabled")

        let block = SheetSelection(active: SheetCell(row: 0, col: 0), range: SheetRange(row: 0, col: 0, rows: 3, cols: 2))
        XCTAssertEqual(leaves(entries(block))["Fill Down"], true)
        XCTAssertEqual(leaves(entries(block))["Fill Right"], true)
        let column = SheetSelection(active: SheetCell(row: 0, col: 0), range: SheetRange(row: 0, col: 0, rows: 3, cols: 1))
        XCTAssertNil(leaves(entries(column))["Fill Right"], "one column: no Fill Right")
        XCTAssertNil(leaves(entries(one))["Fill Down"])

        let rows = SheetSelection.rows(1, 2)
        XCTAssertEqual(Set(leaves(entries(rows)).keys).intersection(["Insert Rows Above", "Delete Rows", "Entire Rows"]), ["Insert Rows Above", "Delete Rows"])
        // As on Android: no Fill Down on whole rows, no Fill Right on whole columns.
        XCTAssertNil(leaves(entries(rows))["Fill Down"])
        XCTAssertEqual(leaves(entries(rows))["Fill Right"], true)
        let columns = SheetSelection.columns(3, 1)
        XCTAssertEqual(leaves(entries(columns))["Insert Columns Left"], true)
        XCTAssertEqual(leaves(entries(columns))["Delete Columns"], false)
        XCTAssertNil(leaves(entries(columns))["Fill Right"])
        XCTAssertEqual(leaves(entries(columns))["Fill Down"], true)

        // A tap on the selection opens the bar with only Cut, Copy, Paste and Fill.
        XCTAssertEqual(SheetsMenu.quick(entries(block)).compactMap(\.action), [.cut, .copy, .paste, .fill])

        // SS_COMMANDS' own shape.
        let json = Data(#"[{"id":"edit.undo","enabled":false,"label":"Undo"},{"id":"edit.copy","enabled":true},{"enabled":true}]"#.utf8)
        let parsed = try XCTUnwrap(SheetsCommandState(json: json))
        XCTAssertFalse(parsed.isEnabled("edit.undo"))
        XCTAssertTrue(parsed.isEnabled("edit.copy"))
        XCTAssertFalse(parsed.isEnabled("edit.cut"), "missing")
        XCTAssertNil(SheetsCommandState(json: Data("{}".utf8)))
    }

    func testTheClipboardMapping() throws {
        let items = SheetsClipboard.items(text: "Tea\t3\n", html: "<table></table>")
        XCTAssertEqual(items.count, 1, "one item with two representations")
        XCTAssertEqual(items[0]["public.utf8-plain-text"] as? String, "Tea\t3\n")
        XCTAssertEqual(items[0]["public.html"] as? String, "<table></table>")
        XCTAssertEqual(SheetsClipboard.items(text: "x", html: nil)[0].count, 1)
        XCTAssertEqual(SheetsClipboard.items(text: "x", html: "")[0].count, 1)

        let params = SheetsClipboard.pasteParams(at: SheetCell(row: 0, col: 3), text: "a\tb", html: "<b>", sheet: 1)
        XCTAssertEqual(params["at"] as? String, "D1")
        XCTAssertEqual(params["text"] as? String, "a\tb")
        XCTAssertEqual(params["html"] as? String, "<b>")
        XCTAssertEqual(params["sheet"] as? Int, 1)
        XCTAssertNil(SheetsClipboard.pasteParams(at: SheetCell(row: 0, col: 0), text: nil, html: nil, sheet: 0)["text"])

        XCTAssertEqual(SheetsClipboard.pastedRange(["pasted": "D1:E2"], at: SheetCell(row: 0, col: 3)), SheetRange(row: 0, col: 3, rows: 2, cols: 2))
        XCTAssertEqual(SheetsClipboard.pastedRange(["rows": 2, "cols": 3], at: SheetCell(row: 4, col: 1)), SheetRange(row: 4, col: 1, rows: 2, cols: 3))
        XCTAssertNil(SheetsClipboard.pastedRange(nil, at: SheetCell(row: 0, col: 0)))
    }

    func testSheetNameReasonsReadAsSentences() throws {
        try requireEnglishStrings()
        func message(_ reason: String?, _ engine: String = "engine words") -> String {
            SheetNameReason.message(for: SheetsEngine.BridgeError(status: 1, code: "invalid", message: engine, reason: reason))
        }
        XCTAssertEqual(message("empty"), "Enter a name for the sheet.")
        XCTAssertEqual(message("too_long"), "Use a name of 31 characters or fewer.")
        XCTAssertEqual(message("invalid_char"), "A sheet name can't contain [ ] : * ? / or \\.")
        XCTAssertEqual(message("apostrophe"), "A sheet name can't start or end with an apostrophe.")
        XCTAssertEqual(message("reserved"), "“History” is reserved. Choose another name.")
        XCTAssertEqual(message("duplicate"), "Another sheet already has this name.")
        XCTAssertEqual(message("something_new"), "engine words", "an unknown reason shows the engine's message")
        XCTAssertEqual(message(nil), "engine words")
    }

    func testTheSelectionsForms() {
        let block = SheetSelection(active: SheetCell(row: 1, col: 1), range: SheetRange(row: 1, col: 1, rows: 2, cols: 3))
        XCTAssertEqual(block.a1, "B2:D3")
        XCTAssertEqual(block.rowsA1, "2:3")
        XCTAssertEqual(block.columnsA1, "B:D")
        XCTAssertFalse(block.wholeRows || block.wholeColumns || block.isSingleCell)
        XCTAssertEqual(SheetSelection(cell: SheetCell(row: 0, col: 0)).a1, "A1")
        XCTAssertTrue(SheetSelection.rows(4, 2).wholeRows)
        XCTAssertEqual(SheetSelection.rows(4, 2).rowsA1, "3:5")
        XCTAssertEqual(SheetSelection.rows(4, 2).active, SheetCell(row: 2, col: 0), "the first cell is active")
        XCTAssertEqual(SheetSelection.columns(3, 1).active, SheetCell(row: 0, col: 1))
        XCTAssertEqual(SheetSelection.columns(0, 0).a1, "A1:A1048576")
        XCTAssertTrue(SheetSelection.columns(0, 0).wholeColumns)
        // A merge the range meets is inside it whole, also one reached only through another.
        let merges = [SheetRange(row: 0, col: 2, rows: 2, cols: 2), SheetRange(row: 1, col: 1, rows: 3, cols: 1)]
        XCTAssertEqual(SheetSelection.covering(SheetRange(row: 0, col: 0, rows: 1, cols: 3), merges: merges),
                       SheetRange(row: 0, col: 0, rows: 4, cols: 4))
        XCTAssertEqual(SheetSelection.covering(SheetRange(row: 5, col: 0, rows: 1, cols: 1), merges: merges), SheetRange(row: 5, col: 0, rows: 1, cols: 1))
        // The fill handle grows the source down or right, whichever the drag went further.
        let source = SheetRange(row: 0, col: 0, rows: 2, cols: 1)
        XCTAssertEqual(SheetSelection.fillTarget(source: source, to: SheetCell(row: 4, col: 1)), SheetRange(row: 0, col: 0, rows: 5, cols: 1))
        XCTAssertEqual(SheetSelection.fillTarget(source: source, to: SheetCell(row: 2, col: 3)), SheetRange(row: 0, col: 0, rows: 2, cols: 4))
        XCTAssertNil(SheetSelection.fillTarget(source: source, to: SheetCell(row: 1, col: 0)))
    }

    // MARK: U-3 and the sheet rules, on the engine

    /// The ask-once state: one prompt at a time; Keep Editing runs the action and never asks again;
    /// Cancel runs nothing. Every content-changing grid action asks; Copy doesn't.
    func testTheAskOnceState() async throws {
        let url = root.appendingPathComponent("Filtered.xlsx")
        try FileManager.default.copyItem(at: fixture("viewer/v01-date-filter.xlsx"), to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        model.pasteboard = MemoryPasteboard()
        XCTAssertFalse(model.changesAllowed)
        var ran: [String] = []
        model.perform(.copy)
        XCTAssertNil(model.changePrompt, "copy changes nothing")
        for action in [SheetsAction.clearContents, .insertRows, .fill, .sortAscending] {
            model.perform(action)
            XCTAssertNotNil(model.changePrompt, "\(action) asks")
            model.cancelChange()
        }
        model.addSheet()
        XCTAssertNotNil(model.changePrompt, "a sheet operation asks")
        model.cancelChange()
        model.requestChange { ran.append("first") }
        model.requestChange { ran.append("second") }
        XCTAssertEqual(ran, [], "nothing runs while it asks")
        model.keepEditing()
        XCTAssertEqual(ran, ["first"], "the action that asked; a second ask while one is open is dropped")
        XCTAssertTrue(model.changesAllowed)
        model.requestChange { ran.append("third") }
        XCTAssertEqual(ran, ["first", "third"], "no second prompt in this open")
        XCTAssertNil(model.changePrompt)
        await model.close()
    }

    /// CSV and TSV hold one sheet: Add, Duplicate and Unhide are off; Rename stays.
    func testTheCSVSheetRules() async throws {
        let url = root.appendingPathComponent("Data.csv")
        try FileManager.default.copyItem(at: fixture("files/f08-data.csv"), to: url)
        let csv = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        XCTAssertTrue(csv.oneSheetOnly)
        XCTAssertFalse(csv.canAddSheets)
        XCTAssertFalse(csv.canDuplicateSheet(0))
        XCTAssertFalse(csv.canDeleteSheet(0), "the last visible sheet")
        XCTAssertFalse(csv.canHideSheet(0))
        csv.addSheet()
        csv.duplicateSheet(0)
        await csv.lane.idle()
        XCTAssertEqual(csv.sheets.count, 1)
        let refusal = await csv.renameSheet(0, to: "Figures")
        XCTAssertNil(refusal)
        XCTAssertEqual(csv.sheets.map(\.name), ["Figures"])
        await csv.close()
        XCTAssertTrue(SheetsOneSheetRule.applies(to: "tsv"))
        XCTAssertFalse(SheetsOneSheetRule.applies(to: "xlsx"))

        let (book, _) = try await blankModel()
        XCTAssertFalse(book.oneSheetOnly)
        XCTAssertTrue(book.canAddSheets)
        XCTAssertTrue(book.canDuplicateSheet(0))
        await book.close()
    }

    /// iPad: the window holding an open spreadsheet is found, to bring it forward.
    func testTheWindowHoldingASpreadsheetIsFound() throws {
        let url = root.appendingPathComponent("Shared.xlsx")
        let token = try XCTUnwrap(OfficeOpenDocuments.claimSheet(url))
        defer { OfficeOpenDocuments.releaseSheet(token) }
        XCTAssertNil(OfficeOpenDocuments.sceneSession(holding: url), "no window known yet")
        let session = try XCTUnwrap(UIApplication.shared.openSessions.first)
        OfficeOpenDocuments.sheetScene(token, session: session.persistentIdentifier)
        XCTAssertEqual(OfficeOpenDocuments.sceneSession(holding: url)?.persistentIdentifier, session.persistentIdentifier)
        XCTAssertFalse(OfficeOpenDocuments.raiseSheet(url, except: session.persistentIdentifier), "not the asking window itself")
        OfficeOpenDocuments.releaseSheet(token)
        XCTAssertNil(OfficeOpenDocuments.sceneSession(holding: url))
    }

    // MARK: Every command the grid sends, on the engine

    func testSelectionIsMirroredToTheEngine() async throws {
        let (model, _) = try await blankModel()
        let revision = model.revision
        model.select(range: SheetRange(row: 1, col: 1, rows: 2, cols: 2), active: SheetCell(row: 1, col: 1))
        await model.lane.idle()
        XCTAssertEqual(model.currentSelection.a1, "B2:C3")
        let output = try await model.engine.run(SheetsDocumentModel.command("cell.get", [:]), revision: model.revision)
        XCTAssertEqual(SheetsDocumentModel.result(of: output)?["cell"] as? String, "B2", "the engine's active cell follows")
        XCTAssertEqual(model.revision, revision, "a selection changes nothing")
        // A drag in progress isn't mirrored; its end is.
        model.select(range: SheetRange(row: 4, col: 0, rows: 1, cols: 1), active: SheetCell(row: 4, col: 0), settled: false)
        await model.lane.idle()
        let unsettled = try await model.engine.run(SheetsDocumentModel.command("cell.get", [:]), revision: model.revision)
        XCTAssertEqual(SheetsDocumentModel.result(of: unsettled)?["cell"] as? String, "B2")
        await model.close()
    }

    /// GridCraft's range commands act on its active sheet: a tab switch makes the shown sheet
    /// active (as Android does). That is view state: no save, no undo step, no U-3 prompt.
    func testATabSwitchActivatesTheShownSheetWithoutAnEdit() async throws {
        let (model, _) = try await blankModel()
        try await fill(model, [["Qty"], [3], [1]])
        model.addSheet()
        await model.lane.idle()
        XCTAssertEqual(model.sheet, 1)
        try await fill(model, [["Other"], [9], [8]])
        _ = await model.flush()
        let history = try await model.engine.run(SheetsDocumentModel.command("history.list", [:]), revision: model.revision)
        let steps = (SheetsDocumentModel.result(of: history)?["undo"] as? [String])?.count
        model.show(sheet: 0)
        await model.lane.idle()
        XCTAssertEqual(model.saveState, .saved, "a tab switch saves nothing")
        XCTAssertFalse(model.hasPendingSave)
        let after = try await model.engine.run(SheetsDocumentModel.command("history.list", [:]), revision: model.revision)
        XCTAssertEqual((SheetsDocumentModel.result(of: after)?["undo"] as? [String])?.count, steps, "no undo step")
        let inspect = try await model.engine.sheets()
        XCTAssertEqual(inspect.active, 0)
        model.select(SheetCell(row: 1, col: 0))
        model.perform(.sortAscending)
        await model.lane.idle()
        let sorted = try await texts(model, "A1:A3", sheet: 0)
        XCTAssertEqual(sorted.map { $0[0] }, ["Qty", "1", "3"], "the shown sheet sorts")
        let other = try await texts(model, "A1:A3", sheet: 1)
        XCTAssertEqual(other.map { $0[0] }, ["Other", "9", "8"], "the other sheet doesn't")
        await model.close()

        // A file with a dropped list and several sheets: switching tabs writes nothing and doesn't ask.
        var checked = false
        for name in ["viewer/v03-unkept-parts.xlsx", "reader/r01-shared-parts.xlsx", "reader/r04-pivot-cache.xlsx",
                     "viewer/v01-date-filter.xlsx", "reader/r02-cf-hyperlinks.xlsx"] where !checked {
            let url = root.appendingPathComponent((name as NSString).lastPathComponent)
            try FileManager.default.copyItem(at: fixture(name), to: url)
            let before = try Data(contentsOf: url)
            let warned = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
            if !warned.droppedList.isEmpty, warned.visibleSheets.count > 1 {
                let other = try XCTUnwrap(warned.visibleSheets.first { $0.index != warned.sheet }?.index)
                warned.show(sheet: other)
                await warned.lane.idle()
                XCTAssertEqual(warned.sheet, other)
                XCTAssertNil(warned.changePrompt, "\(name): a tab switch doesn't ask")
                checked = true
            }
            await warned.close()
            XCTAssertEqual(try Data(contentsOf: url), before, "\(name): never written")
        }
        XCTAssertTrue(checked, "a fixture with a dropped list and two sheets")
    }

    /// I1: a failed sheet switch is shown, and Sort still acts on the sheet the user sees (it
    /// carries `sheet`, through `selection.set`), not on GridCraft's last active one.
    func testAFailedActivationIsShownAndSortStaysOnTheShownSheet() async throws {
        try requireEnglishStrings()
        let (model, _) = try await blankModel()
        try await fill(model, [["Qty"], [3], [1]])
        model.addSheet()
        await model.lane.idle()
        try await fill(model, [["Other"], [9], [8]])
        model.failActivationForTesting = true
        model.show(sheet: 0)
        await model.lane.idle()
        XCTAssertEqual(model.sheet, 0)
        XCTAssertEqual(model.errorMessage, "Senko couldn't switch to that sheet.")
        model.errorMessage = nil
        model.failActivationForTesting = false
        model.select(SheetCell(row: 1, col: 0))
        model.perform(.sortAscending)
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        let shown = try await texts(model, "A1:A3", sheet: 0)
        XCTAssertEqual(shown.map { $0[0] }, ["Qty", "1", "3"])
        let other = try await texts(model, "A1:A3", sheet: 1)
        XCTAssertEqual(other.map { $0[0] }, ["Other", "9", "8"], "the other sheet is untouched")
        await model.close()
    }

    /// I1: a Sort asked for on one sheet, with a tab switch queued just before it, sorts the sheet
    /// the user saw when they asked, never the one the switch activated.
    func testAQuickTabSwitchDoesNotMoveASort() async throws {
        let (model, _) = try await blankModel()
        try await fill(model, [["Qty"], [3], [1]])
        model.addSheet()
        await model.lane.idle()
        try await fill(model, [["Other"], [9], [8]])
        model.show(sheet: 0)
        await model.lane.idle()
        model.select(SheetCell(row: 1, col: 0))
        await model.lane.idle()
        // Queued back to back: the switch to sheet 2 runs first in the lane, then the sort asked on sheet 1.
        model.show(sheet: 1)
        model.perform(.sortAscending)
        // And a Paste Values asked right after on the new sheet lands there.
        await model.lane.idle()
        XCTAssertEqual(model.sheet, 1)
        XCTAssertNil(model.errorMessage)
        let first = try await texts(model, "A1:A3", sheet: 0)
        XCTAssertEqual(first.map { $0[0] }, ["Qty", "1", "3"], "the sheet the user saw is sorted")
        let second = try await texts(model, "A1:A3", sheet: 1)
        XCTAssertEqual(second.map { $0[0] }, ["Other", "9", "8"], "the newly shown sheet is untouched")
        // Filter and Paste Values on the shown sheet still land on it.
        model.select(SheetCell(row: 0, col: 0))
        model.perform(.copy)
        await model.lane.idle()
        model.select(SheetCell(row: 0, col: 2))
        model.perform(.pasteValues)
        await model.lane.idle()
        let pasted = try await texts(model, "C1", sheet: 1)
        XCTAssertEqual(pasted, [["Other"]])
        let untouched = try await texts(model, "C1", sheet: 0)
        XCTAssertEqual(untouched, [[""]])
        await model.close()
    }

    /// M10 and R3a2: a chart file asks once; after Keep Editing and a save, GridCraft wrote the
    /// charts itself, so the next open has nothing to ask about. Edit a Copy's copy is checked
    /// again on open, and edits freely.
    func testAChartFileAsksOnceThenNotAfterItsSave() async throws {
        try requireEnglishStrings()
        let url = root.appendingPathComponent("Charts.xlsx")
        try FileManager.default.copyItem(at: fixture("reader/r01-shared-parts.xlsx"), to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        XCTAssertTrue(model.droppedList.contains("Chart formatting"), "\(model.droppedList)")
        let copy = try await XCTUnwrapAsync(await model.editCopy(in: DocumentStore(root: root)))
        model.requestChange {}
        model.keepEditing()
        await model.setCell(SheetCell(row: 30, col: 0), sheet: model.sheet, input: "edited")
        await model.close()
        let reopened = try await SheetsDocumentModel.open(url, scheduler: HeldAutosave())
        XCTAssertFalse(reopened.droppedList.contains("Chart formatting"), "\(reopened.droppedList)")
        XCTAssertEqual(reopened.droppedList, [], "no second prompt")
        XCTAssertTrue(reopened.changesAllowed)
        await reopened.close()
        let copied = try await SheetsDocumentModel.open(copy, scheduler: HeldAutosave())
        XCTAssertEqual(copied.droppedList, [], "the copy, saved by GridCraft, has nothing to ask about")
        XCTAssertTrue(copied.changesAllowed)
        await copied.close()
    }

    func testCopyAndPasteThroughTheClipboard() async throws {
        let (model, board) = try await blankModel()
        try await fill(model, [["Tea", 3], ["Rice", 1.5]])
        model.select(range: SheetRange(row: 0, col: 0, rows: 2, cols: 2), active: SheetCell(row: 0, col: 0))
        await model.lane.idle()
        let revision = model.revision
        model.perform(.copy)
        await model.lane.idle()
        XCTAssertEqual(board.text, "Tea\t3\nRice\t1.5\n")
        XCTAssertTrue(board.html?.hasPrefix("<table") == true)
        XCTAssertEqual(model.copied, SheetRange(row: 0, col: 0, rows: 2, cols: 2), "the marching ants")
        XCTAssertTrue(model.commands.isEnabled("edit.pasteSpecial"))
        XCTAssertTrue(model.menuEntries().flatMap(\.leaves).contains { $0.action == .pasteValues })
        XCTAssertEqual(model.revision, revision, "a copy changes nothing")

        model.select(SheetCell(row: 0, col: 3))
        model.perform(.paste)
        await model.lane.idle()
        let pasted = try await texts(model, "D1:E2")
        XCTAssertEqual(pasted, [["Tea", "3"], ["Rice", "1.5"]])
        XCTAssertEqual(model.selectionRange, SheetRange(row: 0, col: 3, rows: 2, cols: 2), "the pasted range is selected")
        XCTAssertNil(model.copied, "the paste ends the marching ants")
        XCTAssertTrue(model.canUndo)

        // Paste Values (GridCraft's copy, values only).
        model.select(SheetCell(row: 5, col: 0))
        model.perform(.pasteValues)
        await model.lane.idle()
        let values = try await texts(model, "A6:B7")
        XCTAssertEqual(values, [["Tea", "3"], ["Rice", "1.5"]])

        // Text from another app pastes as typed.
        board.text = "x\t=1+1\ny\t2"
        board.html = nil
        model.select(SheetCell(row: 9, col: 0))
        model.perform(.paste)
        await model.lane.idle()
        let typed = try await texts(model, "A10:B11")
        XCTAssertEqual(typed, [["x", "2"], ["y", "2"]])
        XCTAssertEqual(model.selectionRange, SheetRange(row: 9, col: 0, rows: 2, cols: 2))

        // Cut moves at the paste; a new edit ends the marching ants and GridCraft's copy.
        model.select(SheetCell(row: 9, col: 0))
        model.perform(.cut)
        await model.lane.idle()
        XCTAssertNotNil(model.copied)
        model.select(SheetCell(row: 14, col: 0))
        model.perform(.paste)
        await model.lane.idle()
        let moved = try await texts(model, "A10:A15")
        XCTAssertEqual(moved.map { $0[0] }, ["", "y", "", "", "", "x"])
        model.perform(.copy)
        await model.lane.idle()
        XCTAssertNotNil(model.copied)
        await model.setCell(SheetCell(row: 20, col: 0), sheet: 0, input: "new")
        XCTAssertNil(model.copied)
        XCTAssertFalse(model.commands.isEnabled("edit.pasteSpecial"), "the edit cleared GridCraft's copy")
        await model.close()
    }

    /// Whole columns keep their place: a column copied from C pastes at E1 (its empty top rows
    /// included), and Fill Down on a column starts from row 1.
    func testWholeColumnsCopyPasteAndFillFromRowOne() async throws {
        let (model, board) = try await blankModel()
        try await fill(model, [["x"], ["y"]], at: "C3")
        XCTAssertEqual(model.layout?.used, SheetRange(row: 2, col: 2, rows: 2, cols: 1))
        let c = SheetSelection.columns(2, 2)
        model.select(range: c.range, active: c.active)
        XCTAssertEqual(model.selection, SheetCell(row: 0, col: 2), "the column's first cell is active")
        XCTAssertEqual(model.commandRange(model.currentSelection), "C1:C4", "only the trailing end is clipped")
        model.perform(.copy)
        await model.lane.idle()
        XCTAssertEqual(board.text?.components(separatedBy: "\n").prefix(4).map { $0 }, ["", "", "x", "y"])
        let e = SheetSelection.columns(4, 4)
        model.select(range: e.range, active: e.active)
        model.perform(.paste)
        await model.lane.idle()
        let pasted = try await texts(model, "E1:E4")
        XCTAssertEqual(pasted.map { $0[0] }, ["", "", "x", "y"], "the data keeps its rows")

        try await fill(model, [[5]], at: "A1")
        let a = SheetSelection.columns(0, 0)
        model.select(range: a.range, active: a.active)
        model.perform(.fillDown)
        await model.lane.idle()
        let filled = try await texts(model, "A1:A5")
        XCTAssertEqual(filled.map { $0[0] }, ["5", "5", "5", "5", ""], "from row 1 to the data's last row")
        // Whole rows: the same, along the row.
        let row = SheetSelection.rows(2, 2)
        model.select(range: row.range, active: row.active)
        XCTAssertEqual(model.commandRange(model.currentSelection), "A3:E3")
        await model.close()
    }

    /// Sort and Filter cut whole columns to the used range at both ends: the first used row is the
    /// header, and no blank rows lead.
    func testSortingAWholeColumnStartsAtItsData() async throws {
        let (model, _) = try await blankModel()
        try await fill(model, [["Qty"], [3], [1], [2]], at: "C3")
        let c = SheetSelection.columns(2, 2)
        model.select(range: c.range, active: c.active)
        XCTAssertEqual(model.sortRange(model.currentSelection), "C3:C6")
        model.perform(.sortAscending)
        await model.lane.idle()
        let sorted = try await texts(model, "C1:C6")
        XCTAssertEqual(sorted.map { $0[0] }, ["", "", "Qty", "1", "2", "3"])
        XCTAssertNil(model.errorMessage)
        model.perform(.filter)
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        await model.close()
    }

    func testFillHandleAndFillDownAndRight() async throws {
        let (model, _) = try await blankModel()
        try await fill(model, [["Mon"], [2]])
        model.select(SheetCell(row: 0, col: 0))
        model.perform(.fill)
        XCTAssertTrue(model.filling)
        XCTAssertTrue(model.grid.filling)
        model.fill(to: SheetRange(row: 0, col: 0, rows: 3, cols: 1))
        await model.lane.idle()
        XCTAssertFalse(model.filling, "one fill ends fill mode")
        let series = try await texts(model, "A1:A3")
        XCTAssertEqual(series.map { $0[0] }, ["Mon", "Tue", "Wed"])
        XCTAssertEqual(model.selectionRange, SheetRange(row: 0, col: 0, rows: 3, cols: 1))
        model.perform(.fill)
        model.endFill()
        XCTAssertFalse(model.filling, "a tap elsewhere ends it")

        try await fill(model, [[5, 6]], at: "C1")
        model.select(range: SheetRange(row: 0, col: 2, rows: 3, cols: 2), active: SheetCell(row: 0, col: 2))
        model.perform(.fillDown)
        await model.lane.idle()
        let down = try await texts(model, "C1:D3")
        XCTAssertEqual(down, [["5", "6"], ["5", "6"], ["5", "6"]])
        model.select(range: SheetRange(row: 0, col: 0, rows: 1, cols: 3), active: SheetCell(row: 0, col: 0))
        model.perform(.fillRight)
        await model.lane.idle()
        let right = try await texts(model, "A1:C1")
        XCTAssertEqual(right, [["Mon", "Mon", "Mon"]])
        await model.close()
    }

    func testInsertDeleteAndClear() async throws {
        let (model, _) = try await blankModel()
        try await fill(model, [["a", "b"], ["c", "d"], ["e", "f"]])
        model.select(SheetCell(row: 1, col: 0))
        model.perform(.insertRows)
        await model.lane.idle()
        let inserted = try await texts(model, "A1:A4")
        XCTAssertEqual(inserted.map { $0[0] }, ["a", "", "c", "e"])
        let label = await model.history
        XCTAssertNotNil(label)

        let rows = SheetSelection.rows(1, 1)
        model.select(range: rows.range, active: rows.active)
        model.perform(.deleteRows)
        await model.lane.idle()
        let deleted = try await texts(model, "A1:A3")
        XCTAssertEqual(deleted.map { $0[0] }, ["a", "c", "e"])
        XCTAssertEqual(model.selectionRange, SheetRange(row: 1, col: 0, rows: 1, cols: 1), "the selection moves to the nearest remaining cell")

        let columns = SheetSelection.columns(0, 0)
        model.select(range: columns.range, active: columns.active)
        model.perform(.insertColumns)
        await model.lane.idle()
        let shifted = try await texts(model, "A1:C1")
        XCTAssertEqual(shifted, [["", "a", "b"]])
        model.select(range: columns.range, active: columns.active)
        model.perform(.deleteColumns)
        await model.lane.idle()
        let back = try await texts(model, "A1:B1")
        XCTAssertEqual(back, [["a", "b"]])

        model.select(range: SheetRange(row: 0, col: 0, rows: 2, cols: 1), active: SheetCell(row: 0, col: 0))
        model.perform(.clearContents)
        await model.lane.idle()
        let cleared = try await texts(model, "A1:B2")
        XCTAssertEqual(cleared, [["", "b"], ["", "d"]])
        // Each action is one undo step.
        model.undo()
        await model.lane.idle()
        let undone = try await texts(model, "A1:B2")
        XCTAssertEqual(undone, [["a", "b"], ["c", "d"]])
        await model.close()
    }

    func testSortAndFilterFromOneCellActOnTheData() async throws {
        let (model, _) = try await blankModel()
        try await fill(model, [["Item", "Qty"], ["Tea", 3], ["Rice", 1], ["Milk", 2]])
        model.select(SheetCell(row: 2, col: 1))
        model.perform(.sortAscending)
        await model.lane.idle()
        let ascending = try await texts(model, "A1:B4")
        XCTAssertEqual(ascending, [["Item", "Qty"], ["Rice", "1"], ["Milk", "2"], ["Tea", "3"]], "the header stays")
        model.select(SheetCell(row: 1, col: 0))
        model.perform(.sortDescending)
        await model.lane.idle()
        let descending = try await texts(model, "A2:A4")
        XCTAssertEqual(descending.map { $0[0] }, ["Tea", "Rice", "Milk"])
        model.perform(.filter)
        await model.lane.idle()
        XCTAssertNil(model.errorMessage)
        let output = try await model.engine.run(SheetsDocumentModel.command("history.list", [:]), revision: model.revision)
        let undo = SheetsDocumentModel.result(of: output)?["undo"] as? [String]
        XCTAssertEqual(undo?.count, 4, "the setup, then one step each")
        await model.close()
    }

    func testTheSheetTabs() async throws {
        let (model, _) = try await blankModel()
        XCTAssertFalse(model.canDeleteSheet(0), "the last visible sheet")
        model.addSheet()
        await model.lane.idle()
        XCTAssertEqual(model.sheets.map(\.name), ["Sheet1", "Sheet2"])
        XCTAssertEqual(model.sheet, 1, "the new sheet shows")
        XCTAssertTrue(model.canDeleteSheet(1))

        // Rename: a refusal comes back as a sentence; nothing changes.
        let refused = await model.renameSheet(1, to: "a/b")
        XCTAssertEqual(refused, "A sheet name can't contain [ ] : * ? / or \\.")
        let taken = await model.renameSheet(1, to: "sheet1")
        XCTAssertEqual(taken, "Another sheet already has this name.")
        let empty = await model.renameSheet(1, to: "")
        XCTAssertEqual(empty, "Enter a name for the sheet.")
        let renamed = await model.renameSheet(1, to: "Data")
        XCTAssertNil(renamed)
        XCTAssertEqual(model.sheets.map(\.name), ["Sheet1", "Data"])
        XCTAssertEqual(model.sheet, 1, "a rename keeps the sheet shown")

        await model.setCell(SheetCell(row: 0, col: 0), sheet: 1, input: "on Data")
        model.duplicateSheet(1)
        await model.lane.idle()
        XCTAssertEqual(model.sheets.map(\.name), ["Sheet1", "Data", "Data (2)"])
        XCTAssertEqual(model.sheet, 2)
        let copied = try await texts(model, "A1", sheet: 2)
        XCTAssertEqual(copied, [["on Data"]])

        XCTAssertNil(model.moveTarget(0, by: -1))
        model.moveSheet(2, by: -1)
        await model.lane.idle()
        XCTAssertEqual(model.sheets.map(\.name), ["Sheet1", "Data (2)", "Data"])
        XCTAssertEqual(model.sheets[model.sheet].name, "Data (2)", "the moved sheet stays shown")
        model.moveSheet(1, by: 1)
        await model.lane.idle()
        XCTAssertEqual(model.sheets.map(\.name), ["Sheet1", "Data", "Data (2)"])

        model.hideSheet(2)
        await model.lane.idle()
        XCTAssertEqual(model.hiddenSheets.map(\.info.name), ["Data (2)"])
        XCTAssertNotEqual(model.sheet, 2, "a hidden sheet leaves the tabs")
        XCTAssertFalse(model.canDeleteSheet(2), "hidden sheets offer only Unhide")
        XCTAssertTrue(model.canUnhideSheet(2))
        model.unhideSheet(2)
        await model.lane.idle()
        XCTAssertEqual(model.hiddenSheets.count, 0)
        XCTAssertEqual(model.sheet, 2)

        model.deleteSheet(2)
        await model.lane.idle()
        XCTAssertEqual(model.sheets.map(\.name), ["Sheet1", "Data"])
        XCTAssertTrue(model.sheets.indices.contains(model.sheet))
        model.undo()
        await model.lane.idle()
        XCTAssertEqual(model.sheets.map(\.name), ["Sheet1", "Data", "Data (2)"], "undo brings the sheet back")
        XCTAssertNil(model.errorMessage)
        await model.close()
        // Everything was saved on close.
        let reopened = try await SheetsDocumentModel.open(model.url)
        XCTAssertEqual(reopened.sheets.map(\.name), ["Sheet1", "Data", "Data (2)"])
        await reopened.close()
    }

    /// A duplicate of a sheet with a 31-character name gets a name that fits: GridCraft shortens the
    /// original's name to make room for " (2)".
    func testADuplicateOfALongNameGetsANameThatFits() async throws {
        let (model, _) = try await blankModel()
        let long = String(repeating: "N", count: 31)
        let renamed = await model.renameSheet(0, to: long)
        XCTAssertNil(renamed)
        model.duplicateSheet(0)
        await model.lane.idle()
        XCTAssertEqual(model.sheets.map(\.name), [long, String(repeating: "N", count: 27) + " (2)"])
        XCTAssertNil(model.errorMessage)
        await model.close()
    }
}

extension SheetsDocumentModel {
    /// Test hook: the newest undo label.
    var history: String? {
        get async {
            guard let output = try? await engine.run(Self.command("history.list", [:]), revision: revision) else { return nil }
            return (Self.result(of: output)?["undo"] as? [String])?.first
        }
    }
}

private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
