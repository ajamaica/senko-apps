import XCTest
import SenkoSheets
@testable import Senko

/// The Swift wrapper over `ss_call` (Android: SheetsEngineTest.kt).
final class SheetsEngineTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: SheetsConformanceTests.root.appendingPathComponent("files/\(name)"))
    }

    private func code(_ work: () async throws -> Void) async -> String? {
        do {
            try await work()
            return nil
        } catch {
            return (error as? SheetsEngine.BridgeError)?.code ?? "\(error)"
        }
    }

    func testVersionNamesThePinnedGridCraft() async throws {
        let output = try await SheetsEngine.version().json()
        let version = try XCTUnwrap(output as? [String: Any])
        XCTAssertEqual(version["gridcraft"] as? String, "fb3737aa0308114dc14afd1dc4960a939bc34eed")
    }

    /// Work submitted from the main actor, or from a high-priority task, runs on the Sheets queue
    /// (the predicate `perform` traps on) at default QoS, the core worker's own.
    @MainActor
    func testWorkRunsOnTheSheetsQueueAtDefaultQoS() async throws {
        XCTAssertFalse(SheetsEngine.isOnQueue)
        let fromMain = try await SheetsEngine.onQueue { (SheetsEngine.isOnQueue, qos_class_self().rawValue) }
        XCTAssertEqual(fromMain.0, true)
        XCTAssertEqual(fromMain.1, QOS_CLASS_DEFAULT.rawValue)
        let fromHigh = try await Task.detached(priority: .high) {
            try await SheetsEngine.onQueue { (SheetsEngine.isOnQueue, qos_class_self().rawValue) }
        }.value
        XCTAssertEqual(fromHigh.0, true)
        XCTAssertEqual(fromHigh.1, QOS_CLASS_DEFAULT.rawValue)
    }

    #if DEBUG
    /// An engine dropped without `close()` is closed by `deinit`, on the queue at default QoS even
    /// when the last reference goes away in a high-priority task. The core holds at most 4
    /// workbooks, so 4 more open only if all 4 dropped ones were closed.
    func testDroppingAnUnclosedEngineClosesItAtDefaultQoS() async throws {
        let before = try await SheetsEngine.onQueue { SheetsEngine.closedOnDrop }
        try await Task.detached(priority: .high) {
            var dropped: [SheetsEngine] = []
            for _ in 0..<4 { dropped.append(try await SheetsEngine()) }
            dropped.removeAll()
        }.value
        var kept: [SheetsEngine] = []
        for _ in 0..<4 { kept.append(try await SheetsEngine()) }
        for engine in kept { try await engine.close() }
        let after = try await SheetsEngine.onQueue { SheetsEngine.closedOnDrop }
        XCTAssertEqual(after.count - before.count, 4)
        XCTAssertEqual(after.qos, QOS_CLASS_DEFAULT.rawValue)
    }
    #endif

    func testErrorsCarryTheEngineCode() async throws {
        let engine = try await SheetsEngine()
        let stale = await code { _ = try await engine.run(Data(#"{"id":"cell.set","params":{"cell":"A1","input":"1"}}"#.utf8), revision: 9) }
        XCTAssertEqual(stale, "stale")
        let blocked = await code { _ = try await engine.run(Data(#"{"id":"insert.picture","params":{"path":"/etc/hosts"}}"#.utf8), revision: 1) }
        XCTAssertEqual(blocked, "blocked")
        let invalid = await code { _ = try await SheetsEngine(name: "a/b.xlsx", file: Data([1])) }
        XCTAssertEqual(invalid, "invalid")
        try await engine.close()
        do {
            _ = try await engine.inspect()
            XCTFail("a closed workbook answered")
        } catch let error as SheetsEngine.BridgeError {
            XCTAssertEqual(error.status, UInt32(SS_HANDLE))
        }
    }

    func testSavingAnXlsmAsXlsxWarnsThatMacrosWereLeftOut() async throws {
        let engine = try await SheetsEngine(name: "f05-macro.xlsm", file: fixture("f05-macro.xlsm"))
        let opened = engine.openWarnings
        XCTAssertEqual(opened, ["macros (VBA project) were kept but not executed"])
        let xlsx = try await engine.save(as: "xlsx")
        XCTAssertEqual(xlsx.warnings, opened + ["This workbook's macros were left out. Save as .xlsm to keep them."])
        XCTAssertTrue(xlsx.bytes.starts(with: [0x50, 0x4B]))
        let xlsm = try await engine.save(as: "xlsm")
        XCTAssertEqual(xlsm.warnings, opened)
        let pdf = try await engine.save(as: "pdf")
        XCTAssertTrue(pdf.bytes.starts(with: Array("%PDF".utf8)))
        // The typed form (src/shared/sheets/warnings.md): kept on open, dropped by an .xlsx save.
        XCTAssertEqual(engine.openSheetWarnings.map(\.code), ["macros_kept"])
        XCTAssertEqual(engine.openSheetWarnings.first?.effect, .kept)
        XCTAssertEqual(xlsx.sheetWarnings.map(\.code), ["macros_kept", "macros_left_out"])
        XCTAssertEqual(xlsx.sheetWarnings.dropped.map(\.summary), ["Macros"])
        XCTAssertEqual(xlsm.sheetWarnings.dropped, [])
        try await engine.close()
    }

    /// A CSV save of a sheet with a formula says its formulas became values (`changed`). The R2
    /// strings leave that note out: the R2 editors explain it themselves.
    func testACsvSaveSaysFormulasBecameValues() async throws {
        let engine = try await SheetsEngine(name: "f02-formulas.xlsx", file: fixture("f02-formulas.xlsx"))
        let csv = try await engine.save(as: "csv")
        let note = try XCTUnwrap(csv.sheetWarnings.first)
        XCTAssertEqual(csv.sheetWarnings.count, 1)
        XCTAssertEqual(note, SheetWarning(code: "csv_formulas_as_values", message: "Formulas on the sheet 'Formulas' were saved as their values.",
                                          effect: .changed, part: "Formulas", summary: "Formulas (saved as their values)"))
        XCTAssertEqual(csv.warnings, [])
        let xlsx = try await engine.save(as: "xlsx")
        XCTAssertEqual(xlsx.sheetWarnings, [])
        try await engine.close()
    }

    /// Review M5: an open answer whose warnings can't be read fails as `engine`, never as a file
    /// without warnings (which would open it editable). Other errors carry no `reason`.
    func testUnreadableOpenWarningsThrow() throws {
        for bad in [#"{"warnings":["a string"]}"#, #"{"warnings":[{"code":"x"}]}"#, #"{}"#, "not json"] {
            XCTAssertThrowsError(try SheetsEngine.decodeOpenWarnings(from: Data(bad.utf8)), bad) { error in
                XCTAssertEqual(error as? SheetsEngine.BridgeError,
                               SheetsEngine.BridgeError(status: UInt32(SS_ENGINE), code: "engine", message: "Invalid open metadata."))
            }
        }
        let fine = try SheetsEngine.decodeOpenWarnings(from: Data(#"{"warnings":[{"code":"charts","message":"m","effect":"dropped","summary":"Chart formatting"}]}"#.utf8))
        XCTAssertEqual(fine.map(\.code), ["charts"])
    }

    /// A rename to a name Excel refuses is `invalid`, and nothing changes (spec ruling 23).
    func testASheetNameExcelRefusesIsInvalid() async throws {
        let engine = try await SheetsEngine()
        do {
            _ = try await engine.run(Data(#"{"id":"sheet.rename","params":{"sheet":0,"name":"History"}}"#.utf8), revision: 1)
            XCTFail("History was accepted")
        } catch let error as SheetsEngine.BridgeError {
            XCTAssertEqual(error.status, UInt32(SS_INVALID))
            XCTAssertEqual(error.code, "invalid")
            XCTAssertEqual(error.reason, "reserved")
            XCTAssertTrue(error.message.contains("History"), error.message)
        }
        let tabs = try await engine.sheets()
        XCTAssertEqual(tabs.sheets.map(\.name), ["Sheet1"])
        try await engine.close()
    }

    func testEveryAppLanguageFormatsWithTheDevicesConventions() async throws {
        XCTAssertEqual(SheetsLocale.appLanguages.count, 23)
        for language in SheetsLocale.appLanguages {
            let locale = try XCTUnwrap(JSONSerialization.jsonObject(with: SheetsLocale.json(for: Locale(identifier: language))) as? [String: Any])
            let d = try XCTUnwrap(locale["decimalSeparator"] as? String)
            let g = try XCTUnwrap(locale["groupingSeparator"] as? String)
            let months = try XCTUnwrap(locale["monthNames"] as? [String])
            func shown(_ value: Double, _ code: String) async throws -> String? {
                let request = try JSONSerialization.data(withJSONObject: ["value": value, "code": code, "locale": locale])
                let output = try await SheetsEngine.format(request).json()
                return (output as? [String: Any])?["text"] as? String
            }
            let number = try await shown(1_234_567.891, "#,##0.00")
            XCTAssertEqual(number, "1\(g)234\(g)567\(d)89", language)
            let month = try await shown(45_000, "mmmm")
            XCTAssertEqual(month, months[2], language)
        }
    }

    func testViewportsDecodeIntoTypedCellsStylesAndSizes() async throws {
        let engine = try await SheetsEngine(name: "f09-styles.xlsx", file: fixture("f09-styles.xlsx"))
        let view = try await engine.viewport(SheetViewport.Request(sheet: 0, row: 0, col: 0, rows: 6, cols: 10))
        try await engine.close()
        func cell(_ a1: String) throws -> SheetViewport.Cell {
            let at = try XCTUnwrap(SheetRange(a1: a1))
            return try XCTUnwrap(view.cells.first { $0.row == at.row && $0.col == at.col }, a1)
        }
        let arial = try XCTUnwrap(view.style(of: cell("A1"))?.font)
        XCTAssertEqual(arial.family, "Arial")
        XCTAssertEqual(arial.size, 14)
        XCTAssertTrue(arial.bold && arial.italic && !arial.strike)
        XCTAssertEqual(arial.color, SheetColor(rgb: 0x1F4E79))
        XCTAssertEqual(view.style(of: try cell("C1"))?.font?.underline, .double)
        XCTAssertNil(view.style(of: try cell("E1")), "automatic colour: the default style")
        let filled = try cell("A2")
        XCTAssertEqual(filled.kind, .empty)
        XCTAssertEqual(view.style(of: filled)?.fill, SheetColor(rgb: 0xFFFF00))
        let borders = try XCTUnwrap(view.style(of: try cell("B3"))?.borders)
        XCTAssertEqual(borders.left?.style, .medium)
        XCTAssertEqual(borders.left?.color, SheetColor(rgb: 0xFF0000))
        XCTAssertEqual(borders.bottom?.style, .dotted)
        XCTAssertNil(borders.bottom?.color)
        XCTAssertEqual(view.style(of: try cell("J3"))?.borders?.bottom?.style, .slantDashDot)
        XCTAssertEqual(view.style(of: try cell("B4"))?.align?.horizontal, .right)
        XCTAssertEqual(view.style(of: try cell("B4"))?.align?.vertical, .top)
        XCTAssertEqual(view.style(of: try cell("B4"))?.align?.wrap, true)
        XCTAssertEqual(view.style(of: try cell("E4"))?.align?.rotation, -30)
        XCTAssertEqual(view.style(of: try cell("F4"))?.align?.stacked, true)
        XCTAssertEqual(view.style(of: try cell("C5"))?.align?.horizontal, .center)
        XCTAssertEqual(try cell("H4").color, "Red")
        XCTAssertEqual(try cell("A5").kind, .number)
        // No row is sized in the file: rows 1 and 4 are as tall as their content (Arial 14 bold, and
        // the stacked "Stacked").
        XCTAssertEqual(view.rowHeights, [SheetSizeRun(start: 0, count: 1, size: 17.25, hidden: false),
                                         SheetSizeRun(start: 3, count: 1, size: 105, hidden: false)])
        XCTAssertNil(view.frozen)
    }

    func testLayoutsAndSheetListsDecode() async throws {
        let engine = try await SheetsEngine(name: "f10-sizes.xlsx", file: fixture("f10-sizes.xlsx"))
        let layout = try await engine.layout()
        XCTAssertEqual(layout.name, "Sizes")
        XCTAssertEqual(layout.rowHeights, [SheetSizeRun(start: 0, count: 2, size: 30), SheetSizeRun(start: 2, count: 1, size: 15, hidden: true),
                                           SheetSizeRun(start: 4, count: 1, size: 7.5), SheetSizeRun(start: 5, count: 3, size: 15, hidden: true),
                                           SheetSizeRun(start: 9, count: 1, size: 409.5)])
        XCTAssertEqual(layout.colWidths.first, SheetSizeRun(start: 0, count: 1, size: 108.75))
        XCTAssertEqual(layout.colWidths.count, 5)
        XCTAssertEqual(layout.used, SheetRange(row: 0, col: 0, rows: 4, cols: 6))
        XCTAssertEqual(layout.frozen, SheetFrozen(rows: 3, cols: 2))
        XCTAssertEqual([layout.defaultRowHeight, layout.defaultColWidth], [15, 48])
        XCTAssertEqual(layout.font.family, "Calibri")
        XCTAssertTrue(layout.rightToLeft && !layout.showGridlines && !layout.truncated)
        XCTAssertEqual(layout.zoom, 125)
        let view = try await engine.viewport(SheetViewport.Request(row: 1, col: 2, rows: 5, cols: 4))
        XCTAssertEqual(view.colWidths.first, SheetSizeRun(start: 2, count: 1, size: 30))
        let list = try await engine.sheets()
        XCTAssertEqual(list.sheets.map(\.name), ["Sizes", "Archive", "Vault"])
        XCTAssertEqual(list.sheets.map(\.visibility), [.visible, .hidden, .veryHidden])
        XCTAssertEqual(list.sheets.map(\.tabColor), [SheetColor(rgb: 0x2F5597), SheetColor(rgb: 0x00B050), SheetColor(rgb: 0xFF0000)])
        XCTAssertEqual(list.active, 0)
        let missing = await code { _ = try await engine.layout(sheet: 9) }
        XCTAssertEqual(missing, "invalid")
        try await engine.close()
        let rows = try await SheetsEngine(name: "f11-row-heights.xlsx", file: fixture("f11-row-heights.xlsx"))
        let truncated = try await rows.layout(sheet: 0)
        XCTAssertEqual(truncated.rowHeights.count, 65_536)
        XCTAssertTrue(truncated.truncated)
        try await rows.close()
        let merged = try await SheetsEngine(name: "f04-layout.xlsx", file: fixture("f04-layout.xlsx"))
        let layoutView = try await merged.viewport(SheetViewport.Request(row: 0, col: 0, rows: 3, cols: 3))
        XCTAssertEqual(layoutView.merges, [SheetRange(row: 0, col: 0, rows: 1, cols: 3)])
        try await merged.close()
        XCTAssertEqual(SheetRange(a1: "AA10"), SheetRange(row: 9, col: 26, rows: 1, cols: 1))
        XCTAssertNil(SheetRange(a1: "B2:A1"))
    }

    /// The worst case for one viewport: 10,000 cells, every one with a value and a style. Prints
    /// the time of the call and of the decode (both on the Sheets queue).
    func testATenThousandCellStyledViewportTiming() async throws {
        let engine = try await SheetsEngine()
        var values: [[Any]] = []
        for r in 0..<100 {
            var row: [Any] = []
            for c in 0..<100 {
                if (r + c) % 2 == 0 { row.append(r * 100 + c) } else { row.append("R\(r)C\(c)") }
            }
            values.append(row)
        }
        let commands: [[String: Any]] = [
            ["id": "range.setValues", "params": ["range": "A1", "values": values]],
            ["id": "home.borders", "params": ["range": "A1:CV100", "preset": "all", "style": "thin", "color": "#808080"]],
            ["id": "home.fillColor", "params": ["range": "A1:CV50", "color": ["theme": 4, "tint": 0.6]]],
            ["id": "home.bold", "params": ["range": "A1:CV1", "on": true]],
            ["id": "home.fontColor", "params": ["range": "A51:CV100", "color": "#C00000"]],
            ["id": "home.wrapText", "params": ["range": "A1:A100", "on": true]],
            ["id": "home.numberFormat", "params": ["range": "A1:CV100", "code": "#,##0.00;[Red]-#,##0.00"]],
        ]
        _ = try await engine.edit(JSONSerialization.data(withJSONObject: commands), revision: 1)
        let request = SheetViewport.Request(row: 0, col: 0, rows: 100, cols: 100)
        let raw = try JSONEncoder().encode(request)
        var calls: [Double] = []
        var decoded: [Double] = []
        for _ in 0..<5 {
            let start = Date()
            _ = try await engine.viewport(raw)
            calls.append(Date().timeIntervalSince(start) * 1000)
            let again = Date()
            let view = try await engine.viewport(request)
            decoded.append(Date().timeIntervalSince(again) * 1000)
            XCTAssertEqual(view.cells.count, 10_000)
            XCTAssertTrue(view.cells.allSatisfy { $0.style != nil })
        }
        print("SENKO-TIMING ios viewport 10000 styled cells: call ms \(calls.map { Int($0.rounded()) }), call+decode ms \(decoded.map { Int($0.rounded()) })")
        try await engine.close()
    }

    /// `agent` (SS_AGENT, src/shared/sheets/agent.md): reads in the session locale with no
    /// revision check, the allowlist, a prepared edit's results and the summary of it.
    func testAgentQueriesReadCheckAndSummarize() async throws {
        let engine = try await SheetsEngine()
        _ = try await engine.edit(Data(##"[{"id":"cell.set","params":{"cell":"A1","input":"1234.5"}}]"##.utf8), revision: 1)
        try await engine.setLocale(Data(#"{"decimalSeparator":",","groupingSeparator":"."}"#.utf8))
        let read = try await engine.agent(Data(#"{"op":"read"}"#.utf8))
        XCTAssertEqual(read.revision, 2)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: read.data) as? [String: Any])
        XCTAssertEqual(reply["markdown"] as? String, "| | A |\n|---|---|\n| 1 | 1234,5 |\n")
        let check = try await engine.agent(Data(#"{"op":"check_edit","commands":[{"id":"file.open"}]}"#.utf8))
        let checked = try XCTUnwrap(try check.json() as? [String: Any])
        XCTAssertEqual(checked["allowed"] as? Bool, false)
        XCTAssertEqual(checked["code"] as? String, "blocked")
        _ = try await engine.prepareEdit(Data(##"[{"id":"cell.set","params":{"cell":"B2","input":"x"}}]"##.utf8), revision: 2)
        let commit = try await engine.commitEdit(revision: 2)
        let committed = try XCTUnwrap(try commit.json() as? [String: Any])
        XCTAssertEqual(committed["revision"] as? Int, 3)
        XCTAssertEqual((committed["results"] as? [[String: Any]])?.first?["cell"] as? String, "B2")
        let summarized = try await engine.agent(Data(#"{"op":"summarize","before":2}"#.utf8))
        let summary = try XCTUnwrap(try summarized.json() as? [String: Any])
        XCTAssertEqual(summary["summary"] as? String, "'Sheet1': B2 (1 cell).")
        let stale = await code { _ = try await engine.agent(Data(#"{"op":"summarize","before":9}"#.utf8)) }
        XCTAssertEqual(stale, "stale")
        let invalid = await code { _ = try await engine.agent(Data(#"{"op":"draw"}"#.utf8)) }
        XCTAssertEqual(invalid, "invalid")
        try await engine.close()
    }

    func testAChartIsListedAndRendersAsADisplayList() async throws {
        let engine = try await SheetsEngine()
        _ = try await engine.edit(Data(##"[{"id":"range.setValues","params":{"range":"A1","values":[["Item","Qty"],["Tea",3],["Rice",5]]}},{"id":"insert.chart","params":{"range":"A1:B3","type":"pie","at":"D2"}}]"##.utf8), revision: 1)
        let listed = try await engine.layoutJSON()
        let layout = try XCTUnwrap(try listed.json() as? [String: Any])
        let charts = try XCTUnwrap(layout["charts"] as? [[String: Any]])
        XCTAssertEqual(charts.map { $0["kind"] as? String }, ["pie"])
        let id = try XCTUnwrap(charts.first?["id"] as? Int)
        let drawn = try await engine.chartRender(Data(#"{"chart":\#(id),"width":300,"height":200,"appearance":"dark"}"#.utf8))
        XCTAssertEqual(drawn.revision, 2, "rendering reads only")
        let list = try XCTUnwrap(try drawn.json() as? [String: Any])
        let items = try XCTUnwrap(list["items"] as? [[String: Any]])
        XCTAssertEqual(items.first?["type"] as? String, "clip")
        XCTAssertEqual(items.filter { $0["type"] as? String == "path" }.count, 2, "one wedge per item")
        let missing = await code { _ = try await engine.chartRender(Data(#"{"chart":99,"width":300,"height":200}"#.utf8)) }
        XCTAssertEqual(missing, "invalid")
        try await engine.close()
    }

    func testTheSessionLocaleChangesTheViewport() async throws {
        let engine = try await SheetsEngine()
        _ = try await engine.edit(Data(##"[{"id":"cell.set","params":{"cell":"A1","input":"1234.5"}},{"id":"home.numberFormat","params":{"range":"A1","code":"#,##0.00"}}]"##.utf8), revision: 1)
        try await engine.setLocale(Data(#"{"decimalSeparator":",","groupingSeparator":"."}"#.utf8))
        let output = try await engine.viewport(Data(#"{"row":0,"col":0,"rows":1,"cols":1}"#.utf8)).json()
        let view = try XCTUnwrap(output as? [String: Any])
        XCTAssertEqual((view["cells"] as? [[String: Any]])?.first?["text"] as? String, "1.234,50")
        try await engine.close()
    }
}
