import CoreText
import PDFKit
import UIKit
import XCTest
@testable import Senko

/// Autosave that never fires (closing still saves).
private struct HeldR5Autosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// R5 wave 1 on iOS (R5b): the Fill Series dialog, the ribbon's on state, PDF export, CSV and TSV
/// import, "Open in Senko" for spreadsheets, the license screen's parser and the held-key repeat.
/// The rules run without the engine; Series, the PDF and the imports run on the real engine.
@MainActor
final class SheetsR5Tests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func blankModel(_ name: String = "Book") async throws -> SheetsDocumentModel {
        let url = try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        return try await SheetsDocumentModel.open(url, scheduler: HeldR5Autosave())
    }

    private func texts(_ model: SheetsDocumentModel, _ a1: String) async throws -> [[String]] {
        let range = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: model.sheet, row: range.row, col: range.col,
                                                                         rows: range.rows, cols: range.cols))
        var grid = Array(repeating: Array(repeating: "", count: range.cols), count: range.rows)
        for cell in view.cells where cell.row >= range.row && cell.col >= range.col {
            grid[cell.row - range.row][cell.col - range.col] = cell.text
        }
        return grid
    }

    private func set(_ model: SheetsDocumentModel, _ values: [[Any]], at a1: String) async throws {
        let outcome = await model.applyForTesting("range.setValues", ["range": a1, "values": values, "sheet": model.sheet])
        guard case .done = outcome else { return XCTFail("range.setValues: \(outcome)") }
    }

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

    // MARK: Fill Series: the rules

    func testTheSeriesParamsFollowTheCommandTable() throws {
        let table = try String(contentsOf: SheetsConformanceTests.root.appendingPathComponent("editing-commands.md"), encoding: .utf8)
        XCTAssertTrue(table.contains("`edit.fillSeries` | `{range, direction?, type?, step?, stop?, dateUnit?}`"))
        let linear = SheetFillSeries.params(range: "A1:A5", sheet: 0, .init(direction: .columns, step: 2))
        XCTAssertEqual(linear["range"] as? String, "A1:A5")
        XCTAssertEqual(linear["sheet"] as? Int, 0)
        XCTAssertEqual(linear["direction"] as? String, "columns")
        XCTAssertEqual(linear["type"] as? String, "linear")
        XCTAssertEqual(linear["step"] as? Double, 2)
        XCTAssertNil(linear["stop"], "no stop: the series runs to the range's end")
        XCTAssertNil(linear["dateUnit"], "only a date series sends its unit")
        let date = SheetFillSeries.params(range: "B1:F1", sheet: 2, .init(direction: .rows, kind: .date, step: 1, stop: 46_100, dateUnit: .month))
        XCTAssertEqual(date["direction"] as? String, "rows")
        XCTAssertEqual(date["type"] as? String, "date")
        XCTAssertEqual(date["dateUnit"] as? String, "month")
        XCTAssertEqual(date["stop"] as? Double, 46_100)
        XCTAssertEqual(SheetFillSeries.Kind.allCases.map(\.rawValue), ["linear", "growth", "date", "autofill"])
        XCTAssertEqual(SheetFillSeries.DateUnit.allCases.map(\.rawValue), ["day", "weekday", "month", "year"])
        // GridCraft's own default direction: rows when the range is wider than tall.
        XCTAssertEqual(SheetFillSeries.defaultDirection(for: SheetRange(row: 0, col: 0, rows: 5, cols: 1)), .columns)
        XCTAssertEqual(SheetFillSeries.defaultDirection(for: SheetRange(row: 0, col: 0, rows: 1, cols: 5)), .rows)
        XCTAssertEqual(SheetFillSeries.defaultDirection(for: SheetRange(row: 0, col: 0, rows: 3, cols: 3)), .columns)
    }

    func testTheSeriesFieldsReadNumbersAndDates() throws {
        let english = Locale(identifier: "en_US"), german = Locale(identifier: "de_DE")
        XCTAssertEqual(SheetFillSeries.number("2.5", locale: english), 2.5)
        XCTAssertEqual(SheetFillSeries.number("1,000", locale: english), 1000)
        XCTAssertEqual(SheetFillSeries.number("2,5", locale: german), 2.5)
        XCTAssertEqual(SheetFillSeries.number("-3", locale: german), -3)
        XCTAssertEqual(SheetFillSeries.number(" 7 ", locale: english), 7)
        XCTAssertNil(SheetFillSeries.number("", locale: english))
        XCTAssertNil(SheetFillSeries.number("ten", locale: english))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City")!
        let newYear = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23)))
        XCTAssertEqual(SheetFillSeries.serial(of: newYear, calendar: calendar), 46_023, "Excel's serial for 2026-01-01, whatever the hour")
        let leapDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 1900, month: 3, day: 1)))
        XCTAssertEqual(SheetFillSeries.serial(of: leapDay, calendar: calendar), 61, "after Excel's phantom 29 February 1900")
        try requireEnglishStrings()
        XCTAssertEqual(SheetFillSeries.problem(step: "x", stop: "", kind: .linear, stopIsDate: false, locale: english),
                       "Enter a number for the step value.")
        XCTAssertEqual(SheetFillSeries.problem(step: "1", stop: "soon", kind: .linear, stopIsDate: false, locale: english),
                       "Enter a number for the stop value, or leave it empty.")
        XCTAssertNil(SheetFillSeries.problem(step: "1", stop: "", kind: .growth, stopIsDate: false, locale: english))
        // Fix round 1, I1: the step and stop are bounded, and no count overflows.
        XCTAssertEqual(SheetFillSeries.problem(step: "1e20", stop: "", kind: .linear, stopIsDate: false, locale: english),
                       "Use a step value between -1E+15 and 1E+15.")
        XCTAssertEqual(SheetFillSeries.problem(step: "1e20", stop: "", kind: .date, unit: .month, stopIsDate: false, locale: english),
                       "Use a step value between -1E+15 and 1E+15.")
        XCTAssertEqual(SheetFillSeries.problem(step: "1e9", stop: "", kind: .date, unit: .weekday, stopIsDate: false, locale: english),
                       "Use a step of at most 10000 for this date unit.")
        XCTAssertEqual(SheetFillSeries.problem(step: "1e9", stop: "", kind: .date, unit: .year, stopIsDate: false, locale: english),
                       "Use a step of at most 100 for this date unit.")
        XCTAssertEqual(SheetFillSeries.problem(step: "1.5", stop: "", kind: .date, unit: .day, stopIsDate: false, locale: english),
                       "A date series steps by whole days, months or years.")
        XCTAssertNil(SheetFillSeries.problem(step: "1e9", stop: "", kind: .linear, stopIsDate: false, locale: english), "a big linear step is fine")
        XCTAssertEqual(SheetFillSeries.problem(step: "1", stop: "1e16", kind: .linear, stopIsDate: false, locale: english),
                       "Use a stop value between -1E+15 and 1E+15.")
        XCTAssertNil(SheetFillSeries.problem(step: "-1200", stop: "", kind: .date, unit: .month, stopIsDate: false, locale: english))
        // Fix round 2, N2: a start value far past any date (9.3e18, 1e20, -9.3e18) never traps either.
        for start in [9.3e18, 1e20, -9.3e18, Double.greatestFiniteMagnitude] {
            XCTAssertEqual(SheetFillSeries.weekdayOf(start), -1)
            XCTAssertEqual(SheetFillSeries.addWeekdays(start, 5), start)
            XCTAssertNil(SheetFillSeries.addMonths(start, 1))
            for unit in SheetFillSeries.DateUnit.allCases {
                let options = SheetFillSeries.Options(direction: .columns, kind: .date, step: 1, stop: 1e15, dateUnit: unit)
                _ = SheetFillSeries.filledLength(start: start, length: 6, options)
                _ = SheetFillSeries.grow(from: SheetCell(row: 0, col: 0), start: start, options, system: .d1904)
            }
        }
        _ = SheetFillSeries.addWeekdays(46_052, Int.min)
        // The counter never traps, whatever reaches it.
        for unit in SheetFillSeries.DateUnit.allCases {
            for step in [1e20, -1e20, 1e9, Double(Int.max)] {
                let options = SheetFillSeries.Options(direction: .columns, kind: .date, step: step, stop: 1e15, dateUnit: unit)
                _ = SheetFillSeries.filledLength(start: 46_000, length: 4, options)
            }
        }
        XCTAssertEqual(SheetFillSeries.addWeekdays(46_052, 10_000), SheetFillSeries.addWeekdays(46_052, 9_995) + 7, "five weekdays on is a week on")
        // The constant-time weekday step matches the day-by-day one GridCraft runs.
        for start in 46_050...46_064 {
            for count in [-12, -7, -5, -1, 1, 2, 5, 6, 11, 23] {
                var day = Double(start), left = abs(count)
                while left > 0 {
                    day += count < 0 ? -1 : 1
                    let w = SheetFillSeries.weekdayOf(day)
                    if w != 0 && w != 6 { left -= 1 }
                }
                XCTAssertEqual(SheetFillSeries.addWeekdays(Double(start), count), day, "\(start) by \(count)")
            }
        }
        // Fix round 1, M4: the 1904 date system (1 January 1904 is serial 0, a Friday).
        XCTAssertEqual(SheetFillSeries.weekdayOf(0, .d1904), 5)
        XCTAssertEqual(SheetFillSeries.addMonths(30, 1, .d1904), 59, "31 January 1904 + 1 month is 29 February 1904")
        XCTAssertEqual(SheetFillSeries.serial(of: leapDay, calendar: calendar, system: .d1904), -1_401)
        XCTAssertNil(SheetFillSeries.problem(step: "1", stop: "ignored", kind: .date, stopIsDate: true, locale: english),
                     "a date series stopping at a picked date ignores the typed stop")
    }

    func testSeriesIsInTheMenuAndTheDataTab() throws {
        try requireEnglishStrings()
        let all = SheetsCommandState(enabled: Dictionary(uniqueKeysWithValues: SheetsAction.allCases.map { ($0.commandID, true) }))
        func leaves(_ selection: SheetSelection, _ state: SheetsCommandState = all) -> [SheetsMenuEntry] {
            SheetsMenu.entries(selection: selection, commands: state, canPaste: true).flatMap(\.leaves)
        }
        let one = SheetSelection(cell: SheetCell(row: 0, col: 0))
        XCTAssertTrue(leaves(one).contains { $0.action == .fillSeries }, "one cell grows to the stop (fix round 1, I2)")
        let block = SheetSelection(active: SheetCell(row: 0, col: 0), range: SheetRange(row: 0, col: 0, rows: 5, cols: 1))
        let series = try XCTUnwrap(leaves(block).first { $0.action == .fillSeries })
        XCTAssertEqual(series.title, "Series…")
        XCTAssertTrue(series.enabled)
        // It sits with the fills, after Fill Down.
        let fills = leaves(block).compactMap(\.action).filter { [.fill, .fillDown, .fillRight, .fillSeries].contains($0) }
        XCTAssertEqual(fills, [.fill, .fillDown, .fillSeries])
        var off = Dictionary(uniqueKeysWithValues: SheetsAction.allCases.map { ($0.commandID, true) })
        off["edit.fillSeries"] = false
        XCTAssertEqual(leaves(block, SheetsCommandState(enabled: off)).first { $0.action == .fillSeries }?.enabled, false)
        XCTAssertTrue(SheetsAction.fillSeries.changesContent, "U-3 asks before the dialog")
        // Data › Fill › Series…, after Fill Down and Fill Right.
        XCTAssertEqual(SheetRibbon.groups(.data)[1], [.fillDown, .fillRight, .fillSeries])
        XCTAssertEqual(SheetRibbon.Tool.fillSeries.commands, ["edit.fillSeries"])
        XCTAssertEqual(SheetRibbon.Tool.fillSeries.width, SheetRibbon.labelled)
        XCTAssertEqual(SheetsFormatWords.tool(.fillSeries).short, "Series…")
        XCTAssertNotNil(UIImage(systemName: SheetsFormatSymbols.tool(.fillSeries)))
        XCTAssertNotNil(UIImage(systemName: SheetsAction.fillSeries.systemImage))
    }

    // MARK: Fill Series on the engine

    func testSeriesFillsThroughTheModelAsOneUndoStep() async throws {
        let model = try await blankModel()
        try await set(model, [[1]], at: "A1")
        try await set(model, [[3]], at: "B1")
        model.select(range: SheetRange(row: 0, col: 0, rows: 5, cols: 1), active: SheetCell(row: 0, col: 0))
        XCTAssertTrue(model.canFillSeries)
        model.perform(.fillSeries)
        await model.lane.idle()
        let request = try XCTUnwrap(model.seriesRequest, "a file with nothing to drop opens the dialog at once")
        XCTAssertEqual(request.range, "A1:A5")
        XCTAssertEqual(request.sheet, 0)
        XCTAssertEqual(request.direction, .columns)
        model.seriesRequest = nil
        _ = await model.fillSeries(request, .init(direction: .columns, step: 2))?.value
        var column = try await texts(model, "A1:A5")
        XCTAssertEqual(column.map { $0[0] }, ["1", "3", "5", "7", "9"])
        await model.lane.idle()
        XCTAssertEqual(model.selectionRange, SheetRange(row: 0, col: 0, rows: 5, cols: 1), "the filled range is selected")
        model.undo()
        await model.lane.idle()
        column = try await texts(model, "A1:A5")
        XCTAssertEqual(column.map { $0[0] }, ["1", "", "", "", ""], "one undo step takes the whole series back")

        // Growth across a row, with a stop.
        model.select(range: SheetRange(row: 0, col: 1, rows: 1, cols: 4), active: SheetCell(row: 0, col: 1))
        model.perform(.fillSeries)
        await model.lane.idle()
        let across = try XCTUnwrap(model.seriesRequest)
        XCTAssertEqual(across.direction, .rows)
        _ = await model.fillSeries(across, .init(direction: .rows, kind: .growth, step: 2, stop: 20))?.value
        let growth = try await texts(model, "B1:E1")
        XCTAssertEqual(growth, [["3", "6", "12", ""]], "24 is past the stop")
        await model.lane.idle()
        XCTAssertEqual(model.selectionRange, SheetRange(row: 0, col: 1, rows: 1, cols: 3), "exactly the filled cells, not the stop's leftovers")
        await model.close()
    }

    func testADateSeriesStepsByMonth() async throws {
        let model = try await blankModel()
        // 46053 is 31 January 2026 (the series reads the number; its format doesn't matter).
        try await set(model, [[46_053]], at: "A1")
        model.select(range: SheetRange(row: 0, col: 0, rows: 4, cols: 1), active: SheetCell(row: 0, col: 0))
        model.perform(.fillSeries)
        await model.lane.idle()
        let request = try XCTUnwrap(model.seriesRequest)
        _ = await model.fillSeries(request, .init(direction: .columns, kind: .date, step: 1, dateUnit: .month))?.value
        let column = try await texts(model, "A1:A4")
        // Each month's step clamps to its last day: 28 February, 31 March, 30 April 2026.
        XCTAssertEqual(column.map { $0[0] }, ["46053", "46081", "46112", "46142"])
        await model.close()
    }

    /// R5 parity ruling: a date series counted from its one first cell, exactly as GridCraft fills it, by
    /// weekday, month and year; the selection after Fill is exactly the filled cells.
    func testWeekdayMonthAndYearSeriesSelectExactlyWhatTheyFilled() async throws {
        // The counting rule without the engine.
        XCTAssertEqual(SheetFillSeries.weekdayOf(46_052), 5, "30 January 2026 is a Friday")
        XCTAssertEqual(SheetFillSeries.weekdayOf(46_053), 6, "31 January 2026 is a Saturday")
        XCTAssertEqual(SheetFillSeries.addMonths(46_053, 1), 46_081, "31 January + 1 month is 28 February 2026")
        XCTAssertEqual(SheetFillSeries.addMonths(45_351, 12), 45_716, "29 February 2024 + 1 year is 28 February 2025")
        XCTAssertEqual(SheetFillSeries.addMonths(46_053.5, 1), 46_081.5, "the time of day is kept")
        XCTAssertNil(SheetFillSeries.addMonths(30, 1), "before Excel's phantom leap day")
        let weekday = SheetFillSeries.Options(direction: .columns, kind: .date, step: 1, stop: 46_057, dateUnit: .weekday)
        XCTAssertEqual(SheetFillSeries.filledLength(start: 46_052, length: 8, weekday), 4, "Fri, Mon, Tue, Wed")
        XCTAssertEqual(SheetFillSeries.filledLength(start: 46_052, length: 8, .init(direction: .columns, kind: .date, step: 2, dateUnit: .weekday)), 8)
        let month = SheetFillSeries.Options(direction: .columns, kind: .date, step: 1, stop: 46_127, dateUnit: .month)
        XCTAssertEqual(SheetFillSeries.filledLength(start: 46_053, length: 8, month), 3, "31 Jan, 28 Feb, 31 Mar")
        let year = SheetFillSeries.Options(direction: .columns, kind: .date, step: 1, stop: 46_000, dateUnit: .year)
        XCTAssertEqual(SheetFillSeries.filledLength(start: 45_351, length: 6, year), 2)
        XCTAssertEqual(SheetFillSeries.filledLength(start: 10, length: 6, .init(direction: .columns, step: -3, stop: 2)), 3, "10, 7, 4")
        XCTAssertEqual(SheetFillSeries.filledRange(SheetRange(row: 2, col: 1, rows: 3, cols: 9), direction: .rows, count: 4),
                       SheetRange(row: 2, col: 1, rows: 3, cols: 4))

        // On the engine: GridCraft fills exactly as many cells as were counted, and they are selected.
        let model = try await blankModel()
        try await set(model, [[46_052, 46_053, 45_351]], at: "A1")
        for (col, options, rows, filled) in [(0, weekday, 8, 4), (1, month, 8, 3), (2, year, 6, 2)] {
            model.select(range: SheetRange(row: 0, col: col, rows: rows, cols: 1), active: SheetCell(row: 0, col: col))
            model.perform(.fillSeries)
            await model.lane.idle()
            let request = try XCTUnwrap(model.seriesRequest)
            model.seriesRequest = nil
            _ = await model.fillSeries(request, options)?.value
            await model.lane.idle()
            let a1 = SheetSelection.a1(SheetRange(row: 0, col: col, rows: rows, cols: 1))
            let cells = try await texts(model, a1).map { $0[0] }
            XCTAssertEqual(cells.filter { !$0.isEmpty }.count, filled, "\(options.dateUnit): \(cells)")
            XCTAssertEqual(model.selectionRange, SheetRange(row: 0, col: col, rows: filled, cols: 1), "\(options.dateUnit)")
        }
        let filledWeekdays = try await texts(model, "A1:A4").map { $0[0] }
        XCTAssertEqual(filledWeekdays, ["46052", "46055", "46056", "46057"])
        await model.close()
    }

    /// Fix round 1, I2: from one cell the range grows to the stop, as on Android: 1 in A1, a series
    /// to 100 fills A1:A100 and selects it.
    func testOneCellGrowsToTheStopValue() async throws {
        let model = try await blankModel()
        try await set(model, [[1]], at: "A1")
        model.select(SheetCell(row: 0, col: 0))
        XCTAssertTrue(model.canFillSeries)
        model.perform(.fillSeries)
        await model.lane.idle()
        let request = try XCTUnwrap(model.seriesRequest)
        XCTAssertEqual(request.single, SheetCell(row: 0, col: 0))
        XCTAssertEqual(request.start, 1)
        XCTAssertEqual(request.system, .d1900)
        let english = Locale(identifier: "en_US")
        let planned = SheetsSeriesSheet.plan(request, direction: .columns, kind: .linear, unit: .day, step: "1", stop: "100", stopDate: nil,
                                             locale: english)
        guard case .success(let (target, options)) = planned else { return XCTFail("\(planned)") }
        XCTAssertEqual(target.range, "A1:A100")
        model.seriesRequest = nil
        _ = await model.fillSeries(target, options)?.value
        await model.lane.idle()
        let column = try await texts(model, "A99:A101").map { $0[0] }
        XCTAssertEqual(column, ["99", "100", ""])
        XCTAssertEqual(model.selectionRange, SheetRange(row: 0, col: 0, rows: 100, cols: 1), "the grown range is selected")

        // Across a row, a weekday series to a date.
        let across = SheetsSeriesSheet.plan(SheetsSeriesRequest(range: "C5", sheet: 0, direction: .rows, single: SheetCell(row: 4, col: 2),
                                                                start: 46_052), direction: .rows, kind: .date, unit: .weekday,
                                             step: "1", stop: "46057", stopDate: nil, locale: english)
        guard case .success(let (row, _)) = across else { return XCTFail("\(across)") }
        XCTAssertEqual(row.range, "C5:F5", "Fri, Mon, Tue, Wed")

        // What one cell can't do, said in the dialog.
        try requireEnglishStrings()
        func problem(_ request: SheetsSeriesRequest, step: String = "1", stop: String) -> String? {
            if case .failure(let problem) = SheetsSeriesSheet.plan(request, direction: .columns, kind: .linear, unit: .day, step: step,
                                                                    stop: stop, stopDate: nil, locale: english) { return problem.text }
            return nil
        }
        let one = SheetsSeriesRequest(range: "A1", sheet: 0, direction: .columns, single: SheetCell(row: 0, col: 0), start: 1)
        XCTAssertEqual(problem(one, stop: ""), "Enter a stop value: from one cell the series fills up to it.")
        XCTAssertEqual(problem(one, stop: "1000000"), "The series would fill more than 100,000 cells. Use a nearer stop value or a larger step.")
        XCTAssertNil(problem(one, step: "100", stop: "1000000"), "a larger step fits")
        XCTAssertEqual(problem(one, stop: "0.5"), "The stop value comes before the next value, so there is nothing to fill.")
        let empty = SheetsSeriesRequest(range: "A1", sheet: 0, direction: .columns, single: SheetCell(row: 0, col: 0), start: nil)
        XCTAssertEqual(problem(empty, stop: "10"), "Type a number or date in the cell to start the series from.")
        let nearEdge = SheetsSeriesRequest(range: "A1048570", sheet: 0, direction: .columns, single: SheetCell(row: 1_048_569, col: 0), start: 1)
        XCTAssertEqual(problem(nearEdge, stop: "100"), "The series would fill more than 7 cells. Use a nearer stop value or a larger step.",
                       "the sheet's last row bounds it")
        XCTAssertEqual(problem(one, step: "1e20", stop: "100"), "Use a step value between -1E+15 and 1E+15.")
        await model.close()
    }

    /// Fix round 1, M4: the selection after a date series counts in the workbook's own date system.
    func testA1904WorkbookCountsInItsOwnDateSystem() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("R5Fixtures/r5-date1904.xlsx")
        let url = root.appendingPathComponent("Dates1904.xlsx")
        try FileManager.default.copyItem(at: fixture, to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldR5Autosave())
        model.requestChange {}
        model.keepEditing()
        let revision = model.revision
        let system = await model.lane.run { await model.workbookDateSystem() }
        XCTAssertEqual(system, .d1904)
        XCTAssertEqual(model.revision, revision, "reading the date system changes nothing")
        // 44590 in 1904 is Friday 30 January 2026 (1904's 46052 - 1462): Fri, Mon, Tue, Wed until 44595.
        XCTAssertEqual(SheetFillSeries.weekdayOf(44_590, .d1904), 5)
        try await set(model, [[44_590]], at: "H1")
        model.select(range: SheetRange(row: 0, col: 7, rows: 8, cols: 1), active: SheetCell(row: 0, col: 7))
        model.perform(.fillSeries)
        await model.lane.idle()
        let request = try XCTUnwrap(model.seriesRequest)
        XCTAssertEqual(request.system, .d1904)
        _ = await model.fillSeries(request, .init(direction: .columns, kind: .date, step: 1, stop: 44_595, dateUnit: .weekday))?.value
        await model.lane.idle()
        let filled = try await texts(model, "H1:H8").map { $0[0] }.filter { !$0.isEmpty }
        XCTAssertEqual(filled.count, 4, "\(filled)")
        XCTAssertEqual(model.selectionRange, SheetRange(row: 0, col: 7, rows: 4, cols: 1))
        let blank = try await blankModel()
        let blankSystem = await blank.lane.run { await blank.workbookDateSystem() }
        XCTAssertEqual(blankSystem, .d1900)
        await blank.close()
        await model.close()
    }

    func testSeriesAsksU3BeforeTheDialog() async throws {
        let url = root.appendingPathComponent("Charts.xlsx")
        try FileManager.default.copyItem(at: SheetsConformanceTests.root.appendingPathComponent("reader/r01-shared-parts.xlsx"), to: url)
        let model = try await SheetsDocumentModel.open(url, scheduler: HeldR5Autosave())
        XCTAssertFalse(model.droppedList.isEmpty)
        model.select(range: SheetRange(row: 40, col: 0, rows: 3, cols: 1), active: SheetCell(row: 40, col: 0))
        model.perform(.fillSeries)
        XCTAssertNotNil(model.changePrompt, "U-3 asks first")
        XCTAssertNil(model.seriesRequest, "no dialog before the answer")
        model.cancelChange()
        XCTAssertNil(model.seriesRequest, "Cancel: no dialog")
        model.perform(.fillSeries)
        model.keepEditing()
        await model.lane.idle()
        XCTAssertEqual(model.seriesRequest?.range, "A41:A43", "Keep Editing opens the dialog")
        await model.close()
    }

    // MARK: The ribbon's on state

    func testUnderlineStrikethroughAndWrapLightTheirMenus() throws {
        try requireEnglishStrings()
        var format = SheetCellFormat.plain
        XCTAssertFalse(SheetRibbon.isOn(.underline, format))
        XCTAssertFalse(SheetRibbon.isOn(.align, format))
        XCTAssertEqual(SheetRibbon.onWords(.underline, format), "")
        format.strike = true
        XCTAssertTrue(SheetRibbon.isOn(.underline, format), "Strikethrough lights Underline ▾")
        XCTAssertEqual(SheetRibbon.onWords(.underline, format), "Strikethrough")
        format.underline = true
        XCTAssertEqual(SheetRibbon.onWords(.underline, format), "Underline, Strikethrough")
        XCTAssertFalse(SheetRibbon.isOn(.align, format))
        format.wrap = true
        XCTAssertTrue(SheetRibbon.isOn(.align, format), "Wrap Text lights Alignment ▾")
        XCTAssertEqual(SheetRibbon.onWords(.align, format), "Wrap Text")
        format.horizontal = .center
        XCTAssertEqual(SheetRibbon.onWords(.align, format), "Wrap Text", "an alignment is the icon, not an on state")
        for tool in SheetRibbon.Tool.allCases where ![.underline, .align].contains(tool) {
            XCTAssertTrue(SheetRibbon.onToggles(tool).isEmpty, "\(tool)")
        }
    }

    // MARK: PDF export

    func testThePDFIsTheWholeWorkbook() async throws {
        let model = try await blankModel("Budget")
        try await set(model, [["Rent", 1200], ["Food", 450]], at: "A1")
        model.addSheet()
        await model.lane.idle()
        try await set(model, [["Second"]], at: "A1")
        let data = try await XCTUnwrapAsync(await model.makePDF())
        XCTAssertTrue(SheetsPDF.isPDF(data))
        let document = try XCTUnwrap(PDFDocument(data: data), "a PDF PDFKit opens")
        XCTAssertGreaterThanOrEqual(document.pageCount, 2, "every sheet is in the PDF")
        if let text = document.string, !text.isEmpty {
            XCTAssertTrue(text.contains("Rent") && text.contains("Second"), text)
        }
        XCTAssertNil(model.errorMessage)
        let url = try SheetsPDF.write(data, title: "Budget/2026")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(url.lastPathComponent, "Budget-2026.pdf")
        XCTAssertEqual(url.deletingLastPathComponent().deletingLastPathComponent(), SheetsPDF.folder)
        XCTAssertEqual(try Data(contentsOf: url), data)
        XCTAssertFalse(SheetsPDF.isPDF(Data("PK".utf8)))
        // Fix round 1, M2: a share sheet's close removes its own PDF only (another window's stays), and
        // exports a killed app left are swept after a day.
        let other = try SheetsPDF.write(data, title: "Other")
        SheetsPDF.remove(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "another export is left alone")
        SheetsPDF.remove(URL(fileURLWithPath: "/tmp/not-an-export/x.pdf"))
        SheetsPDF.sweepStale(now: Date())
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "a fresh export isn't swept")
        SheetsPDF.sweepStale(now: Date().addingTimeInterval(2 * 86_400))
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path), "a day-old one is")
        await model.close()
    }

    // MARK: CSV and TSV import

    func testImportIntoANewSpreadsheetMakesAnXLSX() async throws {
        let store = DocumentStore(root: root)
        let picked = try OfficeFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: picked) }
        let csv = picked.appendingPathComponent("Expenses.csv")
        try Data("Item,Cost\nRent,1200\nFood,450\n".utf8).write(to: csv)
        let tsv = picked.appendingPathComponent("Plan.tsv")
        try Data("Week\tGoal\n1\tRead\n".utf8).write(to: tsv)
        let text = picked.appendingPathComponent("Notes.txt")
        try Data("a,b".utf8).write(to: text)
        let documents = OfficeDocumentsModel(store: store, defaults: UserDefaults(suiteName: "r5-import-\(UUID())")!)

        let made = try await XCTUnwrapAsync(await documents.importAsSpreadsheet(at: csv))
        XCTAssertEqual(made.lastPathComponent, "Expenses.xlsx")
        XCTAssertEqual(documents.tab, .sheets)
        XCTAssertTrue(FileManager.default.fileExists(atPath: csv.path), "the picked file is left as it was")
        let model = try await SheetsDocumentModel.open(made, scheduler: HeldR5Autosave())
        XCTAssertEqual(model.saveFormat, "xlsx")
        XCTAssertFalse(model.oneSheetOnly)
        XCTAssertTrue(model.canAddSheets, "an .xlsx can take more sheets")
        let cells = try await texts(model, "A1:B3")
        XCTAssertEqual(cells, [["Item", "Cost"], ["Rent", "1200"], ["Food", "450"]])
        await model.close()

        let fromTSV = try await XCTUnwrapAsync(await documents.importAsSpreadsheet(at: tsv))
        XCTAssertEqual(fromTSV.pathExtension, "xlsx")
        let engine = try await SheetsEngine(name: fromTSV.lastPathComponent, file: Data(contentsOf: fromTSV))
        let view = try await engine.viewport(SheetViewport.Request(sheet: 0, row: 0, col: 0, rows: 2, cols: 2))
        XCTAssertEqual(view.cells.sorted { ($0.row, $0.col) < ($1.row, $1.col) }.map(\.text), ["Week", "Goal", "1", "Read"])
        try await engine.close()

        try requireEnglishStrings()
        let refused = await documents.importAsSpreadsheet(at: text)
        XCTAssertNil(refused)
        XCTAssertEqual(documents.errorMessage, "Pick a CSV or TSV file to make a spreadsheet from.")
        XCTAssertEqual(try store.list(.spreadsheets).map(\.url.lastPathComponent).sorted(), ["Expenses.xlsx", "Plan.xlsx"])
    }

    func testImportAndTheListTakeTSV() async throws {
        let store = DocumentStore(root: root)
        XCTAssertEqual(DocumentStore.Kind.spreadsheets.extensions, ["xlsx", "xlsm", "csv", "tsv", "xls", "xlt"])
        XCTAssertEqual(DocumentStore.Kind.of(URL(fileURLWithPath: "/x/Plan.TSV")), .spreadsheets)
        let picked = try OfficeFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: picked) }
        let tsv = picked.appendingPathComponent("Plan.tsv")
        try Data("Week\tGoal\n1\tRead\n".utf8).write(to: tsv)
        let documents = OfficeDocumentsModel(store: store, defaults: UserDefaults(suiteName: "r5-tsv-\(UUID())")!)
        let imported = try await XCTUnwrapAsync(await documents.importFile(at: tsv))
        XCTAssertEqual(imported.lastPathComponent, "Plan.tsv", "Import keeps a TSV as it is")
        XCTAssertEqual(try store.list(.spreadsheets).map(\.url.lastPathComponent), ["Plan.tsv"])
        let model = try await SheetsDocumentModel.open(imported, scheduler: HeldR5Autosave())
        XCTAssertEqual(model.saveFormat, "tsv")
        XCTAssertTrue(model.oneSheetOnly)
        let cells = try await texts(model, "A1:B2")
        XCTAssertEqual(cells, [["Week", "Goal"], ["1", "Read"]])
        await model.close()
    }

    // MARK: Open in Senko

    func testOpenInSenkoRoutesSpreadsheetsToOffice() async throws {
        // A coordinator of its own: the test host's windows watch the shared one.
        let coordinator = DeepLinkCoordinator()
        let picked = try OfficeFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: picked) }
        let csv = picked.appendingPathComponent("Shared.csv")
        try Data("a,b\n1,2\n".utf8).write(to: csv)
        XCTAssertFalse(OfficeOpenWith.handle(picked.appendingPathComponent("Photo.png"), coordinator: coordinator), "other files stay with chat")
        XCTAssertFalse(OfficeOpenWith.handle(URL(string: "senko://open")!, coordinator: coordinator))
        XCTAssertNil(coordinator.pendingOfficeImport)
        XCTAssertTrue(OfficeOpenWith.handle(csv, coordinator: coordinator))
        XCTAssertNil(coordinator.pendingOfficeDocument, "outside Documents: imported first")
        let request = try XCTUnwrap(coordinator.pendingOfficeImport)
        XCTAssertEqual(request.url, csv)
        XCTAssertTrue(OfficeOpenWith.claim(request), "the first window takes it")
        XCTAssertFalse(OfficeOpenWith.claim(request), "a second window doesn't import it again")
        let store = DocumentStore(root: root)
        let result = await OfficeOpenWith.importFile(request, store: store)
        XCTAssertEqual(result.url?.lastPathComponent, "Shared.csv")
        XCTAssertNil(result.problem)
        XCTAssertTrue(FileManager.default.fileExists(atPath: csv.path), "a file outside the Inbox is never removed")

        let broken = picked.appendingPathComponent("Broken.xlsx")
        try Data("not a zip".utf8).write(to: broken)
        let failed = await OfficeOpenWith.importFile(OfficeOpenWith.Request(url: broken), store: store)
        XCTAssertNil(failed.url)
        XCTAssertNotNil(failed.problem)
        XCTAssertEqual(try store.list(.spreadsheets).map(\.url.lastPathComponent), ["Shared.csv"], "a bad file never enters the list")
    }

    /// Fix round 1, I3: an opening while App Lock is on is held (both of iOS's deliveries of it), and
    /// after unlock it is routed, and imported, exactly once; the Inbox copy is there to import. A later
    /// opening of the same file is the user's own, and goes through (M9).
    func testALockedOpenIsHeldAndImportedOnceAfterUnlock() async throws {
        let gate = IncomingURLGate()
        var locked = true
        var clock = Date(timeIntervalSince1970: 1_000_000)
        gate.isLocked = { locked }
        gate.now = { clock }
        let coordinator = DeepLinkCoordinator()
        var routed: [URL] = []
        gate.route = { url in
            routed.append(url)
            OfficeOpenWith.handle(url, coordinator: coordinator)
        }
        let picked = try OfficeFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: picked) }
        let csv = picked.appendingPathComponent("Locked.csv")
        try Data("a,b\n1,2\n".utf8).write(to: csv)

        gate.deliver(csv)
        clock += 0.2
        gate.deliver(csv)
        XCTAssertEqual(gate.held, [csv], "both deliveries of one opening are held as one")
        XCTAssertTrue(routed.isEmpty, "nothing opens while locked")
        XCTAssertNil(coordinator.pendingOfficeImport)
        clock += 120
        gate.unlocked()
        XCTAssertTrue(routed.isEmpty, "still locked: still held")
        locked = false
        gate.unlocked()
        XCTAssertEqual(routed, [csv], "routed once, after unlock")
        XCTAssertTrue(gate.held.isEmpty)
        gate.unlocked()
        XCTAssertEqual(routed.count, 1, "never twice")
        let request = try XCTUnwrap(coordinator.pendingOfficeImport)
        let store = DocumentStore(root: root)
        let result = await OfficeOpenWith.importFile(request, store: store)
        XCTAssertEqual(result.url?.lastPathComponent, "Locked.csv", "the held file is still there to import")
        XCTAssertNil(result.problem)
        XCTAssertEqual(try store.list(.spreadsheets).count, 1, "one import")

        // Unlocked (fix round 2, N3): one opening delivered twice routes once, even seconds apart on a
        // slow cold launch; the user's own reopen (back from Files) goes through, and so does a changed file.
        gate.deliver(csv)
        XCTAssertEqual(routed.count, 1, "the same opening, still in this foreground")
        gate.wentToBackground()
        gate.deliver(csv)
        clock += 30
        gate.deliver(csv)
        XCTAssertEqual(routed.count, 2, "a reopen routes once, however late its second delivery comes")
        gate.wentToBackground()
        gate.deliver(csv)
        XCTAssertEqual(routed.count, 3, "a deliberate reopen isn't dropped")
        try Data("a,b\n3,4\n".utf8).write(to: csv)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: csv.path)
        gate.deliver(csv)
        XCTAssertEqual(routed.count, 4, "the file changed: a new opening")
        // A non-file URL: one delivery within the window.
        let link = URL(string: "senko://share")!
        gate.deliver(link)
        gate.deliver(link)
        XCTAssertEqual(routed.count, 5)
        clock += IncomingURLGate.arrivalWindow + 1
        gate.deliver(link)
        XCTAssertEqual(routed.count, 6)
    }

    /// A test lock store: App Lock on with `idle` (-1 is Lock on exit) and its own clock.
    private func lockStore(idle: Int, clock: @escaping () -> Date) -> SessionLockStore {
        let defaults = UserDefaults(suiteName: "r5b-lock-\(UUID().uuidString)")!
        defaults.set(true, forKey: SessionLockDefaultsKey.appLockEnabled)
        defaults.set(idle, forKey: SessionLockDefaultsKey.appLockIdleSeconds)
        let store = SessionLockStore(defaults: defaults)
        store.now = clock
        store.isForeground = { true }
        return store
    }

    /// Fix round 2, N1: the gate evaluates the lock before reading it, so an opening that arrives as a
    /// warm app returns to the foreground with the lock due (before the app's own foreground evaluation)
    /// is held: Lock on exit, an idle timeout, a cold launch and an already-locked app alike. Mid-use,
    /// reading the lock never locks the app under the user.
    func testTheGateEvaluatesTheLockOnAWarmForeground() throws {
        var clock = Date(timeIntervalSince1970: 2_000_000)
        let url = URL(string: "senko://open?x=1")!
        for (idle, name) in [(-1, "lock on exit"), (30, "idle timeout")] {
            let store = lockStore(idle: idle) { clock }
            store.evaluateAppLock()
            XCTAssertTrue(store.appIsLocked, "\(name): cold launch, never unlocked")
            store.noteAppUnlock()
            XCTAssertFalse(store.appIsLocked)
            // Into the background past the grace or the timeout; back to the foreground with the flag stale.
            if idle < 0 { store.noteAppBackgrounded() }
            store.noteSceneBackgrounded()
            clock += 120
            XCTAssertFalse(store.appIsLocked, "\(name): the stored flag is stale until evaluated")
            let gate = IncomingURLGate()
            var routed: [URL] = []
            gate.isLocked = { store.refreshedAppLock() }
            gate.route = { routed.append($0) }
            gate.now = { clock }
            gate.deliver(url)
            XCTAssertTrue(routed.isEmpty, "\(name): held, not routed")
            XCTAssertTrue(store.appIsLocked, "\(name): the gate's evaluation locked the app")
            XCTAssertEqual(gate.held, [url])
            store.evaluateAppLock()
            XCTAssertTrue(store.appIsLocked, "\(name): the app's own foreground evaluation agrees (safe to run twice)")
            store.noteAppUnlock()
            gate.unlocked()
            XCTAssertEqual(routed, [url], "\(name): routed once after unlock")
            // Mid-use, past the idle time: reading the lock doesn't lock the app under the user.
            clock += 600
            XCTAssertFalse(store.refreshedAppLock(), "\(name): no evaluation mid-use")
        }
        // Already locked: held.
        let locked = lockStore(idle: 30) { clock }
        XCTAssertTrue(locked.refreshedAppLock())
        let gate = IncomingURLGate()
        var routed = 0
        gate.isLocked = { locked.refreshedAppLock() }
        gate.route = { _ in routed += 1 }
        gate.deliver(URL(string: "senko://open?x=2")!)
        XCTAssertEqual(routed, 0)
    }

    /// Fix round 3, B1: a read of the lock while the app is still in the background (an agent's open, a
    /// Shortcut, a share, 5 s after leaving) changes nothing, so the foreground 10 minutes later still
    /// locks: Lock on exit and an idle timeout alike. A background read past the grace already says locked.
    func testABackgroundReadNeverDecidesTheNextForeground() throws {
        for (idle, name) in [(-1, "lock on exit"), (60, "idle timeout")] {
            var clock = Date(timeIntervalSince1970: 7_000_000)
            var foreground = true
            let store = lockStore(idle: idle) { clock }
            store.isForeground = { foreground }
            store.evaluateAppLock()
            store.noteAppUnlock()
            // Leave the app.
            foreground = false
            if idle < 0 { store.noteAppBackgrounded() }
            store.noteSceneBackgrounded()
            clock += 5
            XCTAssertFalse(store.refreshedAppLock(), "\(name): 5 s in, not due yet")
            XCTAssertTrue(store.needsEvaluation, "\(name): a background read doesn't clear the flag")
            let gate = OfficePresentationGate()
            gate.isLocked = { store.refreshedAppLock() }
            var shown = 0
            gate.run("document") { shown += 1 }
            XCTAssertEqual(shown, 1, "\(name): not locked yet, so it may show")
            XCTAssertNoThrow(try IntentLockGate.admit(fileCount: 1, isLocked: { store.refreshedAppLock() }))
            // Ten minutes later, still in the background: a read already says locked, and still changes nothing.
            clock += 600
            XCTAssertTrue(store.refreshedAppLock(), "\(name): due while still away")
            XCTAssertTrue(store.needsEvaluation)
            XCTAssertFalse(store.appIsLocked, "\(name): the stored flag waits for the foreground")
            // Back to the foreground: the URL gate (or the app's own evaluation) locks.
            foreground = true
            let urls = IncomingURLGate()
            var routed = 0
            urls.isLocked = { store.refreshedAppLock() }
            urls.route = { _ in routed += 1 }
            urls.deliver(URL(string: "senko://open?b1=\(idle)")!)
            XCTAssertEqual(routed, 0, "\(name): held")
            XCTAssertTrue(store.appIsLocked, "\(name): locked on the foreground return")
            XCTAssertFalse(store.needsEvaluation)
            store.evaluateAppLock()
            XCTAssertTrue(store.appIsLocked, "\(name): the app's own foreground evaluation agrees")
        }
    }

    /// Fix round 3, B2: `senko-slides open` (and a card's Open) while locked is held by the Slides presenter's
    /// gate and shown once after unlock.
    func testSlidesOpenWaitsForUnlock() throws {
        let clock = Date(timeIntervalSince1970: 8_000_000)
        let store = lockStore(idle: -1) { clock }
        XCTAssertTrue(store.refreshedAppLock())
        let gate = OfficePresentationGate()
        gate.isLocked = { store.refreshedAppLock() }
        var shown: [UUID?] = []
        let first = UUID(), second = UUID()
        DeckPresenter.request(first, gate: gate) { shown.append($0) }
        DeckPresenter.request(second, gate: gate) { shown.append($0) }
        XCTAssertTrue(shown.isEmpty, "nothing over the lock")
        store.noteAppUnlock()
        gate.unlocked()
        XCTAssertEqual(shown, [second], "once, the latest")
        gate.unlocked()
        XCTAssertEqual(shown.count, 1)
        DeckPresenter.request(first, gate: gate) { shown.append($0) }
        XCTAssertEqual(shown, [second, first], "unlocked: at once")
    }

    /// Fix round 2 (ruling): an editor never presents while locked. `senko-docs open` (the agent) while
    /// the app is locked is held by Office's presenter gate and shown once after unlock; a later request
    /// replaces a held one.
    func testAnAgentOpenedDocumentWaitsForUnlock() throws {
        var clock = Date(timeIntervalSince1970: 3_000_000)
        let store = lockStore(idle: -1) { clock }
        XCTAssertTrue(store.refreshedAppLock())
        let coordinator = DeepLinkCoordinator()
        let gate = OfficePresentationGate()
        gate.isLocked = { store.refreshedAppLock() }
        // An earlier test can leave a sheet over the test host's window, which `show` reports as covered.
        for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) {
            window.rootViewController?.dismiss(animated: false)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        var presented: [URL] = []
        let first = root.appendingPathComponent("Letter.docx"), second = root.appendingPathComponent("Plan.docx")
        for url in [first, second] {
            XCTAssertEqual(DocsOffloadBridge.show(url, coordinator: coordinator), .shown,
                           "still open: \(OfficeOpenDocuments.current?.session.url.lastPathComponent ?? "no document"), "
                           + "\(OfficeOpenDocuments.openSheets) sheet(s)")
            let requested = try XCTUnwrap(coordinator.pendingOfficeDocument)
            gate.run("document") { presented.append(requested) }
        }
        XCTAssertTrue(presented.isEmpty, "nothing presents over the lock")
        XCTAssertEqual(gate.held.count, 1, "the later request replaces the earlier")
        var opened = false
        gate.run("documents") { opened = true }
        XCTAssertFalse(opened, "Home › Office waits too")
        gate.unlocked()
        XCTAssertTrue(presented.isEmpty, "still locked")
        store.noteAppUnlock()
        gate.unlocked()
        XCTAssertEqual(presented, [second], "shown once, after unlock")
        XCTAssertTrue(opened)
        gate.unlocked()
        XCTAssertEqual(presented.count, 1, "never twice")
        // Unlocked: at once.
        clock += 1
        gate.run("document") { presented.append(first) }
        XCTAssertEqual(presented, [second, first])
    }

    /// Fix round 2 (ruling): a Shortcuts action that sends files refuses them while App Lock is on (it
    /// runs in the background and can't wait); without files, or unlocked, it goes on.
    func testAShortcutWithFilesIsRefusedWhileLocked() throws {
        let clock = Date(timeIntervalSince1970: 4_000_000)
        let store = lockStore(idle: -1) { clock }
        XCTAssertThrowsError(try IntentLockGate.admit(fileCount: 2, isLocked: { store.refreshedAppLock() })) { error in
            XCTAssertTrue(error is IntentLockGate.Locked)
        }
        XCTAssertNoThrow(try IntentLockGate.admit(fileCount: 0, isLocked: { store.refreshedAppLock() }), "no files: not gated")
        store.noteAppUnlock()
        XCTAssertNoThrow(try IntentLockGate.admit(fileCount: 2, isLocked: { store.refreshedAppLock() }))
        try requireEnglishStrings()
        XCTAssertEqual(IntentLockGate.Locked().errorDescription,
                       "Senko is locked. Open Senko and unlock it, then run the shortcut again to send these files.")
    }

    // MARK: The license screen

    func testTheBundledNoticesParse() async throws {
        let licenses = try await XCTUnwrapAsync(await SenkoCoreLicenses.loadBundled())
        XCTAssertEqual(licenses.sections.map(\.title), ["Crates linked into the apps", "Senko's crates with adapted code",
                                                        "The Rust standard library", "Fonts", "Data", "Build-time crates"])
        for project in ["GridCraft", "WordCraft", "DeckCraft", "FilmCraft", "PhotoCraft"] {
            XCTAssertTrue(licenses.preamble.contains(project), project)
        }
        let all = licenses.sections.flatMap(\.entries)
        XCTAssertGreaterThan(all.count, 400)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "ids are unique")
        let ids = Set(all.flatMap(\.textIDs))
        XCTAssertFalse(ids.isEmpty)
        XCTAssertTrue(ids.isSubset(of: Set(licenses.texts.keys)), "every reference has its text: \(ids.subtracting(licenses.texts.keys))")
        XCTAssertTrue(licenses.texts.values.allSatisfy { !$0.isEmpty })
        let calc = try XCTUnwrap(all.first { $0.name.hasPrefix("gridcraft-calc ") })
        XCTAssertEqual(calc.license, "MIT OR Apache-2.0")
        XCTAssertTrue(calc.details.contains { $0.contains("patches") }, "GridCraft's patches are named: \(calc.details)")
        XCTAssertFalse(calc.details.contains { $0.hasPrefix("License texts:") })
        let build = try XCTUnwrap(licenses.sections.last)
        XCTAssertTrue(build.note.hasPrefix("These "), "Build-time crates keeps its note: \(build.note)")
        XCTAssertFalse(build.entries.contains { $0.title.hasPrefix("These ") })
        // Search: by name, license or author; empty sections go.
        let grid = licenses.filtered("gridcraft")
        XCTAssertFalse(grid.isEmpty)
        XCTAssertTrue(grid.flatMap(\.entries).allSatisfy { $0.matches("gridcraft") })
        XCTAssertTrue(grid.flatMap(\.entries).contains { $0.name.hasPrefix("gridcraft-") })
        let ofl = licenses.filtered("OFL-1.1")
        XCTAssertTrue(ofl.map(\.title).contains("Fonts"))
        XCTAssertTrue(ofl.flatMap(\.entries).allSatisfy { $0.matches("OFL-1.1") })
        XCTAssertTrue(licenses.filtered("zzzz-no-such-crate").isEmpty)
        XCTAssertEqual(licenses.filtered("  ").count, licenses.sections.count)
    }

    func testTheParserReadsTheFileShape() {
        let text = """
        Open-source notices

        Intro line.

        Crates
        ======

        alpha 1.0.0 (MIT)
        Authors: A
        License texts: aaaaaaaaaaaa, bbbbbbbbbbbb

        Build-time crates
        =================

        These crates run only while building.

        beta 2.0.0 (Apache-2.0)
        Source: https://example.com/beta
        License texts: bbbbbbbbbbbb

        License texts
        =============

        ------------------------------------------------------------------------
        License text aaaaaaaaaaaa
        ------------------------------------------------------------------------
        MIT text

        ------------------------------------------------------------------------
        License text bbbbbbbbbbbb
        ------------------------------------------------------------------------
        Apache text
        Its own title
        =============
        More
        """
        let licenses = SenkoCoreLicenses.parse(text)
        XCTAssertEqual(licenses.preamble, "Open-source notices\n\nIntro line.")
        XCTAssertEqual(licenses.sections.map(\.title), ["Crates", "Build-time crates"])
        XCTAssertEqual(licenses.sections[0].entries.map(\.title), ["alpha 1.0.0 (MIT)"])
        XCTAssertEqual(licenses.sections[0].entries[0].details, ["Authors: A"])
        XCTAssertEqual(licenses.sections[0].entries[0].textIDs, ["aaaaaaaaaaaa", "bbbbbbbbbbbb"])
        XCTAssertEqual(licenses.sections[1].note, "These crates run only while building.")
        XCTAssertEqual(licenses.texts, ["aaaaaaaaaaaa": "MIT text", "bbbbbbbbbbbb": "Apache text\nIts own title\n=============\nMore"],
                       "an underlined title inside a text is not a section")
        XCTAssertEqual(licenses.filtered("example.com").flatMap(\.entries).map(\.name), ["beta 2.0.0"])
        XCTAssertEqual(SenkoCoreLicenses.reflow("Senko links one\nlibrary.\n\n- First item\n  goes on\n- Second\n\nEnd."),
                       "Senko links one library.\n\n- First item goes on\n- Second\n\nEnd.")
    }

    // MARK: Large sheets: text shaped once

    /// The ink's bounding box (pixels darker than half) in an image drawn by `draw` at 2x.
    private func inkBox(_ size: CGSize, _ draw: (CGContext) -> Void) throws -> CGRect {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            draw(context.cgContext)
        }
        let cg = try XCTUnwrap(image.cgImage)
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let bitmap = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4] < 128 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// R5: plain one-line text is shaped once into a `CTLine` and drawn with Core Text. It lands where
    /// UIKit's `NSAttributedString.draw(at:)` put it, to a pixel at 2x, in several fonts and sizes.
    func testTheCachedLineDrawsWhereUIKitDrewTheString() throws {
        let fonts: [UIFont] = [.systemFont(ofSize: 11), .boldSystemFont(ofSize: 22), UIFont(name: "Georgia", size: 15) ?? .systemFont(ofSize: 15),
                               UIFont(name: "Courier New", size: 8.25) ?? .systemFont(ofSize: 8.25)]
        for text in ["Rent 1,200.50", "Ağıy ÉÇ gjpq", "-3.33"] {
            for font in fonts {
                let color = UIColor(red: 0.12, green: 0.22, blue: 0.39, alpha: 1)
                let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
                ]))
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                XCTAssertEqual(width, string.size().width, accuracy: 0.01, "\(text) in \(font.fontName)")
                let point = CGPoint(x: 10.5, y: 12.25)
                let canvas = CGSize(width: 260, height: 70)
                let uikit = try inkBox(canvas) { _ in string.draw(at: point) }
                let coreText = try inkBox(canvas) { context in SheetRenderer.draw(line, ascent: ascent, at: point, context: context) }
                XCTAssertEqual(uikit.minX, coreText.minX, accuracy: 1, "\(text) in \(font.fontName)")
                XCTAssertEqual(uikit.maxX, coreText.maxX, accuracy: 1, "\(text) in \(font.fontName)")
                XCTAssertEqual(uikit.minY, coreText.minY, accuracy: 1, "\(text) in \(font.fontName): \(uikit) \(coreText)")
                XCTAssertEqual(uikit.maxY, coreText.maxY, accuracy: 1, "\(text) in \(font.fontName): \(uikit) \(coreText)")
            }
        }
    }

    /// Only plain one-line text takes the cached line; underline, strikethrough, wrap, rotation, shrink,
    /// fill and a number format's repeat keep UIKit's drawing.
    func testOnlyPlainOneLineTextIsShapedOnce() throws {
        func cell(_ style: String, fill: String = "") throws -> SheetDrawCell {
            let json = #"{"sheet":0,"name":"S","cells":[{"r":0,"c":0,"text":"Tea","kind":"text","style":0\#(fill)}],"styles":[\#(style)],"rowHeights":[],"colWidths":[],"merges":[]}"#
            let view = try JSONDecoder().decode(SheetViewport.self, from: Data(json.utf8))
            return SheetDrawCell(try XCTUnwrap(view.cells.first), style: SheetDrawStyle(view.styles.first))
        }
        XCTAssertTrue(SheetRenderer.isPlainLine(try cell(#"{}"#)))
        XCTAssertTrue(SheetRenderer.isPlainLine(try cell(#"{"font":{"bold":true,"italic":true,"size":14}}"#)))
        XCTAssertTrue(SheetRenderer.isPlainLine(try cell(#"{"align":{"h":"right","v":"top"}}"#)))
        XCTAssertFalse(SheetRenderer.isPlainLine(try cell(#"{"font":{"underline":"single"}}"#)))
        XCTAssertFalse(SheetRenderer.isPlainLine(try cell(#"{"font":{"strike":true}}"#)))
        XCTAssertFalse(SheetRenderer.isPlainLine(try cell(#"{"align":{"wrap":true}}"#)))
        XCTAssertFalse(SheetRenderer.isPlainLine(try cell(#"{"align":{"rotation":45}}"#)))
        XCTAssertFalse(SheetRenderer.isPlainLine(try cell(#"{"align":{"shrink":true}}"#)))
        XCTAssertFalse(SheetRenderer.isPlainLine(try cell(#"{"align":{"h":"fill"}}"#)))
        XCTAssertFalse(SheetRenderer.isPlainLine(try cell(#"{}"#, fill: #","fill":{"char":"-","index":0}"#)))
    }

    // MARK: Grid parity checks (Android's wave-1 review)

    /// A merge whose top-left cell lies outside the blocks fetched still draws (its fill) and keeps its
    /// value: the viewport hands the anchor over with the block that meets the merge.
    func testABigMergeDrawsWhenItsTopLeftIsOutsideTheLoadedBlocks() async throws {
        let model = try await blankModel()
        try await set(model, [["Big"]], at: "A1")
        _ = await model.applyForTesting("home.fillColor", ["range": "A1", "color": "#FFFF00", "sheet": 0])
        _ = await model.applyForTesting("home.mergeCells", ["range": "A1:D300", "sheet": 0])
        let engine = model.engine
        let cache = SheetCellCache(sheet: 0) { request in try await engine.viewport(request) }
        // Only the block of rows 192 to 255: never block 0, which holds A1.
        cache.want([(rows: SheetSpan(first: 200, last: 220), cols: SheetSpan(first: 0, last: 5))])
        try await waitUntil { cache.isLoaded(rows: SheetSpan(first: 200, last: 220), cols: SheetSpan(first: 0, last: 5)) }
        XCTAssertFalse(cache.isLoaded(rows: SheetSpan(first: 0, last: 10), cols: SheetSpan(first: 0, last: 5)))
        XCTAssertEqual(cache.merge(at: 210, 2), SheetRange(row: 0, col: 0, rows: 300, cols: 4))
        XCTAssertEqual(cache.cell(0, 0)?.text, "Big", "the anchor came with the block")
        var input = try XCTUnwrap(model.grid.renderInput)
        input.cache = cache
        let y = input.rows.offset(of: 210) * input.zoom
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            context.cgContext.translateBy(x: 0, y: -y)
            SheetRenderer.drawCells(in: CGRect(x: 0, y: y, width: 64, height: 64), input, rowLimit: 0..<1000, colLimit: 0..<30,
                                    context: context.cgContext)
        }
        let cg = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let bitmap = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.draw(cg, in: CGRect(x: -CGFloat(cg.width) / 2, y: -CGFloat(cg.height) / 2, width: CGFloat(cg.width), height: CGFloat(cg.height)))
        XCTAssertGreaterThan(pixel[0], 200, "red of yellow: \(pixel)")
        XCTAssertGreaterThan(pixel[1], 200, "green of yellow: \(pixel)")
        XCTAssertLessThan(pixel[2], 80, "the merge's fill, not blank paper: \(pixel)")
        await model.close()
    }

    /// VoiceOver's frames stay inside their pane: a cell scrolled under the frozen rows or columns (or the
    /// headers) is cut to the part that shows, and frozen cells end at the frozen line.
    func testVoiceOverFramesAreClippedToTheirPane() async throws {
        let model = try await blankModel()
        try await set(model, (0..<40).map { r in (0..<8).map { c in "R\(r)C\(c)" } }, at: "A1")
        _ = await model.applyForTesting("view.freezePanes", ["cell": "C3", "sheet": 0])
        let grid = model.grid
        grid.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        grid.layoutIfNeeded()
        XCTAssertEqual(grid.frozenRows, 2)
        XCTAssertEqual(grid.frozenCols, 2)
        try await waitUntil { model.cache.cell(10, 4) != nil }
        // Half a row and half a column under the frozen panes.
        grid.scrollView.contentOffset = CGPoint(x: grid.cols.offset(of: 3) * model.zoom + 10, y: grid.rows.offset(of: 6) * model.zoom + 5)
        grid.layoutIfNeeded()
        let bodyX = grid.headerSize.width + grid.frozenWidth, bodyY = grid.headerSize.height + grid.frozenHeight
        let elements = (grid.accessibilityElements ?? []).compactMap { $0 as? SheetCellElement }
        XCTAssertFalse(elements.isEmpty)
        for element in elements {
            let frame = element.accessibilityFrameInContainerSpace
            guard let id = element.accessibilityIdentifier, !frame.isNull, !frame.isEmpty else { continue }
            let cell = element.cell
            if cell.row >= 2 { XCTAssertGreaterThanOrEqual(frame.minY, bodyY - 0.01, id) } else { XCTAssertLessThanOrEqual(frame.maxY, bodyY + 0.01, id) }
            if cell.col >= 2 { XCTAssertGreaterThanOrEqual(frame.minX, bodyX - 0.01, id) } else { XCTAssertLessThanOrEqual(frame.maxX, bodyX + 0.01, id) }
            XCTAssertGreaterThanOrEqual(frame.minY, grid.headerSize.height - 0.01, id)
            XCTAssertGreaterThanOrEqual(frame.minX, grid.headerSize.width - 0.01, id)
        }
        // The first body row shows only its lower part: its frame starts at the frozen line, shorter than the row.
        let offset = grid.scrollView.contentOffset
        let topRow = grid.rows.index(at: (offset.y + grid.frozenHeight) / model.zoom)
        let leftCol = grid.cols.index(at: (offset.x + grid.frozenWidth) / model.zoom)
        let partial = try XCTUnwrap(elements.first { $0.cell == SheetCell(row: topRow, col: leftCol + 1) }, "row \(topRow), half under the frozen rows")
        XCTAssertEqual(partial.accessibilityFrameInContainerSpace.minY, bodyY, accuracy: 0.01)
        XCTAssertLessThan(partial.accessibilityFrameInContainerSpace.height, grid.rows.size(of: topRow) * model.zoom - 1)
        let headers = (grid.accessibilityElements ?? []).compactMap { $0 as? SheetHeaderElement }
        for header in headers {
            let frame = header.accessibilityFrameInContainerSpace
            guard !frame.isNull, !frame.isEmpty, header.cols.location != NSNotFound, header.cols.length > 0 else { continue }
            if header.cols.location >= 2 { XCTAssertGreaterThanOrEqual(frame.minX, bodyX - 0.01, header.accessibilityIdentifier ?? "") }
        }
        await model.close()
    }

    // MARK: Held keys

    func testFormatKeysDoNotRepeatWhileMovesAndUndoDo() {
        let commands = SheetGridView.sheetKeyCommands()
        func command(_ input: String, _ flags: UIKeyModifierFlags) -> UIKeyCommand? {
            commands.first { $0.input == input && $0.modifierFlags == flags }
        }
        let oneShot: [(String, UIKeyModifierFlags)] = [("b", .command), ("i", .command), ("u", .command), ("x", .command), ("c", .command),
                                                        ("v", .command), ("v", [.command, .shift]), ("d", .command), ("r", .command),
                                                        ("a", .command), (UIKeyCommand.inputDelete, []), (UIKeyCommand.f2, []),
                                                        (UIKeyCommand.inputEscape, [])]
        for (input, flags) in oneShot {
            XCTAssertEqual(command(input, flags)?.repeatBehavior, .nonRepeatable, "\(input) \(flags.rawValue)")
        }
        let repeating: [(String, UIKeyModifierFlags)] = [("z", .command), ("z", [.command, .shift]), (UIKeyCommand.inputDownArrow, []),
                                                          (UIKeyCommand.inputUpArrow, []), (UIKeyCommand.inputLeftArrow, []),
                                                          (UIKeyCommand.inputRightArrow, []), ("\r", []), ("\t", []),
                                                          (UIKeyCommand.inputDownArrow, .shift), (UIKeyCommand.inputLeftArrow, .shift)]
        for (input, flags) in repeating {
            XCTAssertEqual(command(input, flags)?.repeatBehavior, .repeatable, "\(input) \(flags.rawValue)")
        }
        XCTAssertTrue(commands.allSatisfy { $0.repeatBehavior != .automatic }, "every key says")
        // The main menu's own Bold and clipboard commands, validated by the grid, don't repeat either.
        let grid = SheetGridView()
        let bold = UICommand(title: "Bold", action: #selector(UIResponderStandardEditActions.toggleBoldface(_:)))
        grid.validate(bold)
        XCTAssertEqual(bold.repeatBehavior, .nonRepeatable)
        let other = UICommand(title: "Other", action: #selector(UIResponderStandardEditActions.increaseSize(_:)))
        grid.validate(other)
        XCTAssertEqual(other.repeatBehavior, .automatic)
    }
}

private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
