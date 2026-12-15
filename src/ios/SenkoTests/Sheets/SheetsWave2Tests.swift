import CoreText
import PDFKit
import XCTest
@testable import Senko

/// Autosave that never fires (closing still saves).
private struct HeldWave2Autosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// R5 wave 2 on iOS (R5d): charts (the list, the cache, the display list's drawing for every family,
/// the text rule), PivotTables (the panel model, the commands, would_overwrite), `.xls` (the note, the
/// save as `.xlsx`, the agent's refusal), the PDF options and the format-code reasons. The rules run
/// without the engine; inserting and rendering a chart, building a PivotTable, editing an `.xls` and
/// the PDF options run on the real engine.
@MainActor
final class SheetsWave2Tests: XCTestCase {
    private var root: URL!
    private var window: UIWindow?

    static let shared = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/sheets")

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    // MARK: Helpers

    private func blankModel(_ name: String = "Book") async throws -> SheetsDocumentModel {
        let url = try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        return try await SheetsDocumentModel.open(url, scheduler: HeldWave2Autosave())
    }

    private func fixtureModel(_ path: String, as name: String? = nil) async throws -> SheetsDocumentModel {
        let source = Self.shared.appendingPathComponent(path)
        let url = root.appendingPathComponent(name ?? source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: url)
        return try await SheetsDocumentModel.open(url, scheduler: HeldWave2Autosave())
    }

    private func set(_ model: SheetsDocumentModel, _ values: [[Any]], at a1: String) async throws {
        let outcome = await model.applyForTesting("range.setValues", ["range": a1, "values": values, "sheet": model.sheet])
        guard case .done = outcome else { return XCTFail("range.setValues: \(outcome)") }
    }

    private func texts(_ model: SheetsDocumentModel, _ a1: String) async throws -> [[String]] {
        let range = try XCTUnwrap(SheetRange(a1: a1))
        let view = try await model.engine.viewport(SheetViewport.Request(sheet: model.sheet, row: range.row, col: range.col,
                                                                         rows: range.rows, cols: range.cols))
        var grid = Array(repeating: Array(repeating: "", count: range.cols), count: range.rows)
        for cell in view.cells where cell.row >= range.row && cell.col >= range.col { grid[cell.row - range.row][cell.col - range.col] = cell.text }
        return grid
    }

    private func waitUntil(timeout: TimeInterval = 15, _ what: String = "", _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("timed out waiting: \(what)")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The model's grid in a window of the test host, `size` points, light or dark.
    private func host(_ model: SheetsDocumentModel, size: CGSize = CGSize(width: 402, height: 700), dark: Bool = false) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host's scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.addSubview(model.grid)
        model.grid.frame = CGRect(origin: .zero, size: size)
        window.isHidden = false
        model.grid.layoutIfNeeded()
        self.window = window
    }

    /// The golden display lists of `reader/r06-charts.xlsx` (chart/every kind), by kind.
    private func goldenDisplays() throws -> [String: SheetChartDisplay] {
        let data = try Data(contentsOf: Self.shared.appendingPathComponent("senko-core-abi-cases.json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        let every = try XCTUnwrap(cases.first { $0["name"] as? String == "chart/every kind" })
        let steps = try XCTUnwrap((every["expect"] as? [String: Any])?["steps"] as? [[String: Any]])
        var out: [String: SheetChartDisplay] = [:]
        for step in steps.dropFirst() {
            guard let body = step["body"] as? [String: Any] else { continue }
            let display = try SheetChartDisplay.parse(body)
            out[display.kind] = display
        }
        return out
    }

    /// RGBA bytes of an image.
    private func pixels(_ image: CGImage) throws -> (data: [UInt8], width: Int, height: Int) {
        let width = image.width, height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (data, width, height)
    }

    /// How many pixels are within `tolerance` of `color` (0…255 per channel).
    private func count(_ px: (data: [UInt8], width: Int, height: Int), near color: SheetChartDisplay.Color, tolerance: Int = 12) -> Int {
        let target = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        var n = 0
        for i in stride(from: 0, to: px.data.count, by: 4) where px.data[i + 3] > 200 {
            if abs(Int(px.data[i]) - target[0]) <= tolerance && abs(Int(px.data[i + 1]) - target[1]) <= tolerance
                && abs(Int(px.data[i + 2]) - target[2]) <= tolerance { n += 1 }
        }
        return n
    }

    // MARK: Charts: the list and the cache

    func testTheLayoutReadsItsChartsAndSkipsABadEntry() throws {
        let json = """
        {"sheet":0,"name":"Sheet1","defaultRowHeight":15,"defaultColWidth":48,"font":{"family":"Calibri","size":11},"used":null,
         "frozen":null,"showGridlines":true,"zoom":100,"rightToLeft":false,"rowHeights":[],"colWidths":[],"truncated":false,
         "charts":[{"id":3,"kind":"columnClustered","title":"Sales","series":2,"anchor":{"row":2,"col":1,"dx":4,"dy":2,"width":240,"height":150,"mode":"moveAndSize","range":"B3:F12"}},
                   {"kind":"pie"},
                   {"kind":"unsupported","type":"surface3D","reason":"GridCraft doesn't model surface charts.","part":"xl/charts/chart9.xml","anchor":{"row":40,"col":0,"dx":0,"dy":0,"width":240,"height":150,"range":"A41:E50"}}]}
        """
        let layout = try JSONDecoder().decode(SheetLayout.self, from: Data(json.utf8))
        XCTAssertEqual(layout.charts.count, 2, "the malformed entry is skipped, never the layout")
        let chart = layout.charts[0]
        XCTAssertEqual(chart.id, 3)
        XCTAssertEqual(chart.title, "Sales")
        XCTAssertEqual(chart.anchor.dx, 4)
        XCTAssertEqual(chart.anchor.range, SheetRange(a1: "B3:F12"))
        XCTAssertEqual(SheetChart.family(chart.kind), "column")
        let skipped = layout.charts[1]
        XCTAssertTrue(skipped.isUnsupported)
        XCTAssertNil(skipped.id)
        XCTAssertEqual(skipped.unsupportedType, "surface3D")
        XCTAssertEqual(SheetsDocumentModel.unsupportedTitle(skipped), "Surface chart", "localized from type, never the engine's English")
        XCTAssertNotEqual(chart.key, skipped.key)
        // A layout without charts (an older engine) still reads.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        object["charts"] = nil
        let none = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(SheetLayout.self, from: none).charts, [])
        // The grid reaches past the farthest chart: rows to 51 and columns past F.
        let end = SheetGridView.chartsEnd(layout)
        XCTAssertGreaterThanOrEqual(end.row, 50)
        XCTAssertGreaterThanOrEqual(end.col, 5)
    }

    func testTheChartCacheRendersAgainOnlyWhenSomethingItDependsOnChanged() throws {
        var cache = SheetChartCache()
        let key = SheetChartCache.Key(sheet: 0, chart: 7, revision: 4, width: 240, height: 150, scale: 3, dark: false)
        XCTAssertTrue(cache.needs(key))
        let display = SheetChartDisplay(chart: 7, kind: "pie", width: 240, height: 150, items: [], truncated: false, capped: [])
        cache.put(key, display)
        XCTAssertFalse(cache.needs(key), "the same state draws from the cache")
        var edited = key
        edited.revision = 5
        XCTAssertTrue(cache.needs(edited), "any edit (a data-only one too) renders again (review R5e, I1)")
        var resized = key
        resized.width = 300
        XCTAssertTrue(cache.needs(resized))
        var zoomed = key
        zoomed.scale = SheetChartCache.scaleStep(3.5)
        XCTAssertTrue(cache.needs(zoomed), "a zoom step renders again")
        XCTAssertEqual(SheetChartCache.scaleStep(3.05), 3, "within a step it doesn't")
        XCTAssertEqual(SheetChartCache.scaleStep(40), 16)
        XCTAssertEqual(SheetChartCache.scaleStep(0.4), 1)
        var dark = key
        dark.dark = true
        XCTAssertTrue(cache.needs(dark), "a theme change renders again")
        XCTAssertEqual(cache.display(sheet: 0, chart: 7), display, "the old list draws until the new one comes")
        cache.keep(sheet: 0, ids: [8])
        XCTAssertNil(cache.display(sheet: 0, chart: 7), "a deleted chart leaves the cache")
        XCTAssertEqual(cache.count, 0)
        // The request: the anchor's unzoomed size, the scale and the appearance.
        let chart = try XCTUnwrap(SheetChart(json: ["id": 7, "kind": "pie", "series": 1,
                                                    "anchor": ["row": 0, "col": 0, "width": 9000, "height": 150]]))
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: SheetChartCache.request(sheet: 1, chart: chart, scale: 30, dark: true)) as? [String: Any])
        XCTAssertEqual(request["width"] as? Double, 4096)
        XCTAssertEqual(request["scale"] as? Double, 16)
        XCTAssertEqual(request["appearance"] as? String, "dark")
        XCTAssertEqual(request["sheet"] as? Int, 1)
        // A big chart zoomed in is drawn within the pixel budget.
        XCTAssertLessThanOrEqual(SheetChartRenderer.pixelScale(chart, deviceScale: 3, zoom: 4) * SheetChartRenderer.pixelScale(chart, deviceScale: 3, zoom: 4)
                                 * 9000 * 150, SheetChartRenderer.maxPixels + 1)
    }

    func testTheChartTypesPutTheRecommendationsFirst() {
        let recommended = SheetChartTypes.recommendations([["type": "line", "subtype": "markers", "label": "Line with markers"],
                                                           ["type": "column", "subtype": "clustered", "label": "Clustered column"], ["nope": 1]])
        XCTAssertEqual(recommended.map(\.id), ["line/markers", "column/clustered"])
        let merged = SheetChartTypes.merge(recommended)
        XCTAssertEqual(merged.prefix(2).map(\.id), ["line/markers", "column/clustered"])
        XCTAssertEqual(merged.filter { $0.id == "column/clustered" }.count, 1, "no main type twice")
        XCTAssertEqual(merged.count, SheetChartTypes.main.count)
        XCTAssertEqual(SheetChartTypes.merge([]), SheetChartTypes.main)
        XCTAssertEqual(SheetChartTypes.choice(forKind: "columnStacked100").id, "column/stacked100")
        XCTAssertEqual(SheetChartTypes.choice(forKind: "lineMarkers").id, "line/markers")
        XCTAssertEqual(SheetChartTypes.choice(forKind: "pie").id, "pie/")
    }

    // MARK: Charts: drawing (one fixed list per family)

    /// Every family of `reader/r06-charts.xlsx` drawn from its golden display list: the series colours
    /// the list fills appear, the title and every label fit by the contract's rule (scaled down at most
    /// to 80%; an ellipsis only where the real run can't fit at 80%: review R5e, I3), nothing is drawn
    /// outside the chart, and the text runs keep their boxes.
    func testEveryChartFamilyDrawsItsFixedList() throws {
        let displays = try goldenDisplays()
        let families = Set(displays.keys.map(SheetChart.family))
        XCTAssertEqual(families.count, 17, "\(families.sorted())")
        for (kind, display) in displays.sorted(by: { $0.key < $1.key }) {
            let image = try XCTUnwrap(SheetChartPainter.image(display, scale: 2, shortened: nil), kind)
            XCTAssertEqual(image.width, 480, kind)
            XCTAssertEqual(image.height, 300, kind)
            let px = try pixels(image)
            // The fills of the series (every colour the list fills shapes with, but the background).
            var fills: [SheetChartDisplay.Color] = []
            for item in display.items {
                switch item {
                // Opaque fills (a translucent one blends with what is under it).
                case let .rect(_, _, w, h, fill?, _, _) where w * h > 20 && w < display.width - 1 && fill.alpha == 1: fills.append(fill)
                case let .path(_, fill?, _) where fill.alpha == 1: fills.append(fill)
                default: break
                }
            }
            for fill in Set(fills.map { "\($0)" }).compactMap({ key in fills.first { "\($0)" == key } }) {
                XCTAssertGreaterThan(count(px, near: fill), 4, "\(kind): a series filled \(fill) shows")
            }
            // The contract's text rule: no run that fits at 80% is cut.
            for case let .text(run) in display.items {
                let fit = SheetChartPainter.fit(run)
                // The narrowest system sans the rule may use: SF's condensed width.
                let real = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(
                    string: run.text, attributes: [.font: UIFont.systemFont(ofSize: run.size, weight: run.bold ? .bold : .regular, width: .condensed)])),
                                                             nil, nil, nil))
                if real * SheetChartPainter.minimumTextScale <= CGFloat(run.width) + 0.01 {
                    XCTAssertFalse(fit.truncated, "\(kind): \"\(run.text)\" fits at 80% (real \(real), box \(run.width))")
                }
                // Short axis labels are never cut to an ellipsis alone (review R5e, I3: "0%", "40%", "100%").
                if run.role == "axis", run.text.count <= 4 { XCTAssertFalse(fit.truncated, "\(kind): \"\(run.text)\" is drawn whole") }
                XCTAssertGreaterThanOrEqual(fit.scale, SheetChartPainter.minimumTextScale)
                XCTAssertLessThanOrEqual(fit.drawnWidth, CGFloat(run.width) + 0.5, "\(kind): \"\(run.text)\" stays in its box")
            }
            // Something is drawn, and only inside the chart (its first clip).
            XCTAssertGreaterThan(px.data.enumerated().filter { $0.offset % 4 == 3 && $0.element > 0 }.count, 480 * 300 / 2, kind)
        }
    }

    /// The text rule on fixed runs: a run that fits is drawn as it is; a little wider is squeezed (no
    /// ellipsis); much wider keeps 80% and is cut with an ellipsis; the anchor places it in its box.
    func testTheTextRuleScalesThenCuts() {
        func run(_ text: String, width: Double, anchor: SheetChartDisplay.TextAnchor = .start) -> SheetChartDisplay.Text {
            .init(role: "title", x: 0, y: 0, text: text, size: 14, bold: false, color: .init(red: 0, green: 0, blue: 0), rotation: 0,
                  left: 10, width: width, baseline: 14, anchor: anchor)
        }
        let real = Double(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(
            string: "Column clustered", attributes: [.font: UIFont.systemFont(ofSize: 14)])), nil, nil, nil))
        let fits = SheetChartPainter.fit(run("Column clustered", width: real + 2, anchor: .middle))
        XCTAssertEqual(fits.scale, 1)
        XCTAssertFalse(fits.truncated)
        XCTAssertEqual(fits.x, 10 + (real + 2) / 2 - real / 2, accuracy: 0.01, "middle: centred in the box")
        let squeezed = SheetChartPainter.fit(run("Column clustered", width: real * 0.9))
        XCTAssertEqual(squeezed.scale, 0.9, accuracy: 0.001)
        XCTAssertFalse(squeezed.truncated, "scaled down, never cut, when 80% fits")
        let cut = SheetChartPainter.fit(run("Column clustered", width: real * 0.4, anchor: .end))
        XCTAssertTrue(cut.condensed, "SF condensed before cutting")
        XCTAssertEqual(cut.scale, 0.8)
        XCTAssertTrue(cut.truncated)
        XCTAssertLessThanOrEqual(cut.drawnWidth, real * 0.4 + 0.5)
        XCTAssertEqual(cut.x + cut.drawnWidth, 10 + real * 0.4, accuracy: 0.01, "end: ends at the box's end")
        // "0%" in the engine's 10.19 pt box at 9 pt: condensed and scaled, never "…".
        let percent = SheetChartPainter.fit(.init(role: "axis", x: 0, y: 0, text: "0%", size: 9, bold: false, color: .init(red: 0, green: 0, blue: 0),
                                                  rotation: 0, left: 0, width: 10.19, baseline: 9, anchor: .end))
        XCTAssertFalse(percent.truncated)
        XCTAssertGreaterThanOrEqual(percent.scale, 0.8)
    }

    /// The path rules: an arc from a0 to a1 (0 at 12 o'clock, clockwise) starts and ends where the
    /// contract puts them, and a whole circle is one closed ring.
    func testArcsFollowTheContractsAngles() {
        let quarter = SheetChartPainter.path([.move(50, 50), .arc(cx: 50, cy: 50, r: 10, a0: 0, a1: .pi / 2), .close])
        XCTAssertEqual(quarter.boundingBoxOfPath.minX, 50, accuracy: 0.01)
        XCTAssertEqual(quarter.boundingBoxOfPath.maxX, 60, accuracy: 0.01, "clockwise from 12 o'clock to 3 o'clock")
        XCTAssertEqual(quarter.boundingBoxOfPath.minY, 40, accuracy: 0.01)
        XCTAssertEqual(quarter.boundingBoxOfPath.maxY, 50, accuracy: 0.01)
        let circle = SheetChartPainter.path([.move(79.11, 134.28), .arc(cx: 79.11, cy: 136.8, r: 2.52, a0: 0, a1: 6.2832), .close])
        XCTAssertEqual(circle.boundingBoxOfPath.width, 5.04, accuracy: 0.02)
        XCTAssertTrue(circle.contains(CGPoint(x: 79.11, y: 136.8), using: .winding))
        // Fill, then stroke; dashes; an 8-digit colour keeps its alpha.
        XCTAssertEqual(SheetChartDisplay.Color(hex: "#FF000080")?.alpha ?? 0, 128 / 255, accuracy: 0.001)
        XCTAssertNil(SheetChartDisplay.Color(hex: "red"))
        let dashed = SheetChartDisplay(chart: 1, kind: "line", width: 40, height: 10,
                                       items: [.line(points: [(0, 5), (40, 5)], color: .init(red: 0, green: 0, blue: 0), width: 2, dash: true)],
                                       truncated: true, capped: ["points"])
        let image = SheetChartPainter.image(dashed, scale: 1, shortened: nil)!
        let px = try! pixels(image)
        let row = 5
        let inked = (0..<40).map { x in px.data[(row * 40 + x) * 4 + 3] > 128 }
        XCTAssertTrue(inked[1] && inked[2], "the dash starts at the first point")
        XCTAssertFalse(inked[5], "4 on, 3 off")
        XCTAssertTrue(inked[8])
    }

    // MARK: PivotTables: the panel model

    func testThePivotPanelModel() throws {
        let list = SheetPivots.list([["id": 1, "name": "Sales", "sheet": "Sheet1", "range": "F2:G6", "source": "Sheet1!$A$1:$D$7",
                                      "rows": [["field": "Region", "sort": "asc"]], "columns": [],
                                      "values": [["field": "Sales", "func": "sum", "name": "Sum of Sales"],
                                                 ["field": "Sales", "func": "stdDev", "name": "StdDev of Sales"]],
                                      "filters": [["field": "Product", "report": true]]], ["bad": true]])
        XCTAssertEqual(list.count, 1)
        let pivot = list[0]
        XCTAssertEqual(pivot.range, SheetRange(a1: "F2:G6"))
        XCTAssertTrue(pivot.holds(sheet: "Sheet1", row: 1, col: 5))
        XCTAssertFalse(pivot.holds(sheet: "Sheet2", row: 1, col: 5))
        XCTAssertFalse(pivot.holds(sheet: "Sheet1", row: 6, col: 5))
        let fields = SheetPivots.fields(["fields": [["name": "Region", "numeric": false, "areas": ["rows"]],
                                                    ["name": "Product", "areas": ["filter"]],
                                                    ["name": "Sales", "numeric": true, "areas": ["values"]],
                                                    ["name": "Date", "numeric": true, "date": true, "areas": []]]])
        let panel = SheetPivotPanel(pivot: pivot, fields: fields)
        XCTAssertEqual(panel.entries(.rows).map(\.name), ["Region"])
        XCTAssertEqual(panel.entries(.filters).map(\.name), ["Product"])
        let values = panel.entries(.values)
        XCTAssertEqual(values.map(\.name), ["Sum of Sales", "StdDev of Sales"])
        XCTAssertEqual(SheetPivots.Function.title(of: values[1].function ?? ""), "StdDev", "another function shows its own name (M5)")
        XCTAssertEqual(values.map(\.canMoveUp), [false, true])
        XCTAssertEqual(values.map(\.canMoveDown), [true, false])
        XCTAssertTrue(panel.isUsed(fields[0]))
        XCTAssertFalse(panel.isUsed(fields[3]))
        // Untick: out of every area in one command (M3). Tick: numbers to Values, the rest (dates too) to Rows.
        let untick = panel.toggle(fields[2])
        XCTAssertEqual(untick.id, "pivot.removeField")
        XCTAssertNil(untick.params["area"])
        let tick = panel.toggle(fields[3])
        XCTAssertEqual(tick.id, "pivot.addField")
        XCTAssertEqual(tick.params["area"] as? String, "rows")
        XCTAssertEqual(SheetPivots.defaultArea(for: SheetPivots.Field(name: "N", numeric: true, date: false, areas: [])), .values)
        // A value moves by its caption, never its source field (two values share it; M6).
        let move = try XCTUnwrap(panel.move(values[1], by: -1))
        XCTAssertEqual(move.params["field"] as? String, "StdDev of Sales")
        XCTAssertEqual(move.params["position"] as? Int, 0)
        XCTAssertNil(panel.move(values[0], by: -1))
        XCTAssertEqual(panel.destinations(for: panel.entries(.rows)[0]), [.columns, .filters])
        XCTAssertEqual(SheetPivots.aggregate("Sales", caption: "Sum of Sales", function: .average)["func"] as? String, "average")
        XCTAssertEqual(SheetPivots.replacing(SheetPivots.create(source: "A1:D7"))["replace"] as? Bool, true)
        // Refusals by reason only, never by message.
        XCTAssertEqual(SheetPivots.refusal("would_overwrite"), .replace)
        for reason in ["overlaps_pivot", "overlaps_table", "overlaps_source", "no_room"] { XCTAssertEqual(SheetPivots.refusal(reason), .noRoom) }
        XCTAssertEqual(SheetPivots.refusal("no_pivot"), .gone)
        XCTAssertEqual(SheetPivots.refusal("bad_field"), .badField)
        XCTAssertEqual(SheetPivots.refusal(nil), .other)
        XCTAssertEqual(SheetPivots.message(.other, engine: "GridCraft says no"), "GridCraft says no")
        XCTAssertNotEqual(SheetPivots.message(.noRoom, engine: "There's already data"), "There's already data")
        XCTAssertEqual(SheetPivots.Area(engine: "cols"), .columns)
        XCTAssertEqual(SheetPivots.Area(engine: "data"), .values)
    }

    // MARK: PDF options, .xls naming, format reasons

    func testThePDFOptionsJSON() throws {
        func object(_ text: String) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) }
        var options = SheetPdfOptions()
        var json = try object(options.json(sheet: 2, selection: SheetRange(a1: "B2:D9")))
        XCTAssertEqual(json["format"] as? String, "pdf")
        XCTAssertEqual(json["sheets"] as? String, "all")
        XCTAssertNil(json["sheet"])
        XCTAssertEqual(json["fit"] as? String, "page")
        XCTAssertEqual(json["paper"] as? String, "Letter")
        options.scope = .sheet
        options.orientation = .landscape
        options.fit = .width
        options.paper = .a4
        json = try object(options.json(sheet: 2, selection: nil))
        XCTAssertEqual(json["sheet"] as? Int, 2)
        XCTAssertNil(json["range"])
        XCTAssertEqual(json["orientation"] as? String, "landscape")
        XCTAssertEqual(json["fit"] as? String, "width")
        XCTAssertEqual(json["paper"] as? String, "A4")
        options.scope = .selection
        json = try object(options.json(sheet: 0, selection: SheetRange(a1: "B2:D9")))
        XCTAssertEqual(json["range"] as? String, "B2:D9")
        XCTAssertEqual(json["sheet"] as? Int, 0)
        XCTAssertLessThan(options.json(sheet: 0, selection: SheetRange(a1: "B2:D9")).utf8.count, 4096)
        XCTAssertEqual(SheetPdfOptions.defaultPaper(Locale(identifier: "en_US")), .letter)
        XCTAssertEqual(SheetPdfOptions.defaultPaper(Locale(identifier: "es_MX")), .letter)
        XCTAssertEqual(SheetPdfOptions.defaultPaper(Locale(identifier: "de_DE")), .a4)
        XCTAssertEqual(SheetPdfOptions.defaultPaper(Locale(identifier: "en_GB")), .a4)
        XCTAssertFalse(SheetPdfOptions.offersSelection(SheetSelection(cell: SheetCell(row: 0, col: 0))))
        XCTAssertTrue(SheetPdfOptions.offersSelection(SheetSelection(active: SheetCell(row: 0, col: 0), range: SheetRange(a1: "A1:B2")!)))
    }

    func testAnXlsSavesAsAnXlsxBesideItWithTheRightName() throws {
        let xls = root.appendingPathComponent("Budget.xls")
        try Data("x".utf8).write(to: xls)
        XCTAssertTrue(SheetsXls.isXls(xls))
        XCTAssertTrue(SheetsXls.isXls(root.appendingPathComponent("Plan.XLT")))
        XCTAssertFalse(SheetsXls.isXls(root.appendingPathComponent("Plan.xlsx")))
        XCTAssertEqual(SheetsXls.target(for: xls).lastPathComponent, "Budget.xlsx")
        XCTAssertEqual(SheetsXls.note(for: xls), "Saving creates Budget.xlsx. The original .xls stays as it is.")
        // A taken name: the note names the file the save will really make (review R5e, M7).
        try Data("y".utf8).write(to: root.appendingPathComponent("Budget.xlsx"))
        XCTAssertEqual(SheetsXls.target(for: xls).lastPathComponent, "Budget 2.xlsx")
        XCTAssertEqual(SheetsXls.note(for: xls), "Saving creates Budget 2.xlsx. The original .xls stays as it is.")
        XCTAssertEqual(SheetsDocumentModel.saveFormat(ofExtension: "xls"), "xlsx")
        XCTAssertEqual(SheetsDroppedList.copyFormat(fileExtension: "xls", warnings: []), "xlsx")
        XCTAssertEqual(DocumentStore.Kind.of(xls), .spreadsheets)
    }

    func testCustomFormatRefusalsShowTheirReason() {
        for reason in ["empty", "unclosed_quote", "unclosed_bracket", "bad_escape", "sections", "unknown_token"] {
            let message = SheetNumberFormats.refusal(reason)
            XCTAssertNotNil(message, reason)
            XCTAssertFalse(message?.isEmpty ?? true)
        }
        XCTAssertNil(SheetNumberFormats.refusal("something_new"), "an unknown reason shows the engine's words")
        XCTAssertNil(SheetNumberFormats.refusal(nil))
    }

    func testTheMenuOffersInsertChartAndPivotTable() {
        let all = SheetsCommandState(enabled: Dictionary(uniqueKeysWithValues: SheetsAction.allCases.map { ($0.commandID, true) }))
        let selection = SheetSelection(active: SheetCell(row: 0, col: 0), range: SheetRange(a1: "A1:C5")!)
        let leaves = SheetsMenu.entries(selection: selection, commands: all, canPaste: true).flatMap(\.leaves)
        XCTAssertTrue(leaves.contains { $0.action == .insertChart && $0.enabled })
        XCTAssertTrue(leaves.contains { $0.action == .insertPivot && $0.enabled })
        XCTAssertFalse(leaves.contains { $0.action == .pivotFields }, "PivotTable Fields only on a report")
        let onPivot = SheetsMenu.entries(selection: selection, commands: all, canPaste: true, pivot: true).flatMap(\.leaves)
        XCTAssertTrue(onPivot.contains { $0.action == .pivotFields })
        XCTAssertFalse(SheetsAction.pivotFields.changesContent)
        XCTAssertEqual(SheetRibbon.groups(.data).last, [.insert])
        XCTAssertEqual(SheetRibbon.Tool.insert.commands, ["insert.chart", "insert.pivotTable"])
    }

    // MARK: Engine-backed: charts

    /// Insert a chart from a selection, then render it: the picker offers the engine's recommendations,
    /// the new chart is selected and drawn above the cells; then a data-only edit, with no call of
    /// ours, renders it again (review R5e, I1), and Change Type, Legend, Move and Delete each take one
    /// undo step.
    func testInsertAChartThenRenderItAndEditItsData() async throws {
        let model = try await blankModel("Charts")
        try await set(model, [["Month", "Sales", "Costs"], ["Jan", 4, 2], ["Feb", 6, 3], ["Mar", 5, 2.5]], at: "A1")
        try host(model)
        model.select(range: SheetRange(a1: "A1:C4")!, active: SheetCell(row: 0, col: 0))
        model.perform(.insertChart)
        try await waitUntil("the type picker") { model.chartTypeRequest != nil }
        let request = try XCTUnwrap(model.chartTypeRequest)
        XCTAssertEqual(request.target, .insert(range: "A1:C4", sheet: 0))
        XCTAssertFalse(request.choices.isEmpty)
        let column = try XCTUnwrap(request.choices.first { $0.type == "column" })
        model.chooseChartType(request, column)
        await model.lane.idle()
        XCTAssertEqual(model.charts.count, 1)
        let chart = try XCTUnwrap(model.charts.first)
        XCTAssertEqual(SheetChart.family(chart.kind), "column")
        XCTAssertEqual(model.selectedChart, chart.key, "the new chart is selected")
        XCTAssertNotNil(model.chartSource(chart), "Show Data knows a chart inserted in this session")
        model.revealChart(chart.key)
        model.grid.layoutIfNeeded()
        try await waitUntil("the chart's picture") { model.chartRenderer.picture(chart) != nil }
        let renders = model.chartRenderer.renders
        XCTAssertGreaterThanOrEqual(renders, 1)
        // A data-only edit (the layout is the same) draws the chart again.
        await model.setCell(SheetCell(row: 1, col: 1), sheet: 0, input: "40")
        try await waitUntil("a render after the edit") { model.chartRenderer.renders > renders && model.chartRenderer.isDrawn(model.grid.shownCharts) }
        // Nothing changed: no render.
        let settled = model.chartRenderer.renders
        model.drawCharts()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.chartRenderer.renders, settled, "the same state draws from the cache")
        // Change Type, Legend, Move and Delete: one undo step each.
        let id = try XCTUnwrap(chart.id)
        model.chooseChartType(SheetsChartTypeRequest(target: .change(chart: id), choices: SheetChartTypes.main), SheetChartTypes.Choice(type: "pie"))
        await model.lane.idle()
        XCTAssertEqual(model.charts.first?.kind, "pie")
        model.setChartTitle(id, "Quarter")
        await model.lane.idle()
        XCTAssertEqual(model.charts.first?.title, "Quarter")
        model.setChartLegend(id, on: false)
        await model.lane.idle()
        model.moveChart(try XCTUnwrap(model.charts.first), to: SheetCell(row: 10, col: 4))
        await model.lane.idle()
        XCTAssertEqual(model.charts.first?.anchor.row, 10)
        XCTAssertEqual(model.charts.first?.anchor.col, 4)
        model.undo()
        await model.lane.idle()
        XCTAssertEqual(model.charts.first?.anchor.row, chart.anchor.row, "one undo takes the move back")
        model.deleteChart(id)
        await model.lane.idle()
        XCTAssertTrue(model.charts.isEmpty)
        XCTAssertNil(model.selectedChart)
        await model.close()
    }

    /// `reader/r06-charts.xlsx`: every chart is listed, the grid reaches past the last one (charts below
    /// the last used cell can be scrolled to), scrolling there shows it, and its picture is drawn; the
    /// skipped surface chart draws a placeholder. VoiceOver reads each shown chart's title and type.
    func testEveryChartOfR06DrawsAndTheLastCanBeScrolledTo() async throws {
        let model = try await fixtureModel("reader/r06-charts.xlsx")
        try host(model)
        XCTAssertGreaterThanOrEqual(model.charts.count, 26)
        let last = try XCTUnwrap(model.charts.max { ($0.anchor.row, $0.anchor.col) < ($1.anchor.row, $1.anchor.col) })
        let grid = model.grid
        let bottom = grid.rows.offset(of: last.anchor.row) + last.anchor.dy + last.anchor.height
        XCTAssertGreaterThanOrEqual(grid.rows.length, bottom, "the grid reaches the last chart")
        let scroll = grid.scrollView
        let maxY = scroll.contentSize.height - scroll.bounds.height
        XCTAssertGreaterThanOrEqual(maxY + scroll.bounds.height, (bottom * model.zoom) + grid.headerSize.height - 1)
        grid.scroll(to: SheetCell(row: last.anchor.row + 9, col: last.anchor.col))
        grid.layoutIfNeeded()
        try await waitUntil("the last chart shows") { grid.shownCharts.contains { $0.key == last.key } }
        try await waitUntil("its picture") { model.chartRenderer.picture(last) != nil }
        let elements = grid.chartElements()
        XCTAssertTrue(elements.contains { $0.accessibilityIdentifier == "sheets.chart.\(last.key)" })
        XCTAssertTrue(elements.allSatisfy { ($0.accessibilityLabel ?? "").contains(",") }, "title and type")
        // The skipped surface chart: a placeholder.
        let skipped = try XCTUnwrap(model.charts.first { $0.isUnsupported })
        grid.scroll(to: SheetCell(row: skipped.anchor.row + 5, col: skipped.anchor.col))
        grid.layoutIfNeeded()
        try await waitUntil("the placeholder") { model.chartRenderer.picture(skipped) != nil }
        await model.close()
    }

    /// Ruling I4: with 20 charts, scrolling only moves layers (each chart's picture is made once, off the
    /// main thread, and charts are culled per pane). A generous ceiling; the numbers are logged.
    func testScrollingPastTwentyChartsStaysFast() async throws {
        let model = try await blankModel("Twenty")
        let rows = (0..<12).map { r in [r == 0 ? "Month" : "M\(r)", r == 0 ? "A" : "\(r)", r == 0 ? "B" : "\(r * 2)"] as [Any] }
        try await set(model, rows, at: "A1")
        var commands: [[String: Any]] = []
        for i in 0..<20 {
            commands.append(["id": "insert.chart", "params": ["range": "A1:C12", "type": i % 2 == 0 ? "column" : "line",
                                                              "at": "E\(1 + i * 16)", "title": "Chart \(i + 1)"]])
        }
        let output = try await model.engine.edit(JSONSerialization.data(withJSONObject: commands), revision: model.revision)
        model.revision = output.revision
        await model.refreshAfterEdit(sheetOps: false)
        XCTAssertEqual(model.charts.count, 20)
        try host(model, size: CGSize(width: 402, height: 874))
        try await waitUntil("the first pictures") { model.chartRenderer.isDrawn(model.grid.shownCharts) }
        var frames: [Double] = []
        let scroll = model.grid.scrollView
        let reach = scroll.contentSize.height - scroll.bounds.height
        for step in 1...240 {
            let start = CACurrentMediaTime()
            scroll.contentOffset = CGPoint(x: 0, y: min(reach, Double(step) * 25))
            model.grid.layoutIfNeeded()
            model.grid.layer.displayIfNeeded()
            frames.append((CACurrentMediaTime() - start) * 1000)
            try await Task.sleep(for: .milliseconds(16))
        }
        try await waitUntil("every picture") { model.chartRenderer.isDrawn(model.grid.shownCharts) }
        let sorted = frames.sorted()
        let median = sorted[sorted.count / 2], p95 = sorted[sorted.count * 95 / 100], worst = sorted.last ?? 0
        print(String(format: "SENKO-TIMING ios grid scroll 20 charts: frames %d, main-thread ms median %.2f p95 %.2f max %.2f, renders %d, pictures %d",
                     frames.count, median, p95, worst, model.chartRenderer.renders, model.chartRenderer.picturesMade))
        XCTAssertLessThan(p95, 32, "p95 main-thread work per frame")
        XCTAssertEqual(model.chartRenderer.renders, 20, "each chart rendered once")
        await model.close()
    }

    // MARK: Engine-backed: PivotTables

    /// Insert › PivotTable from a selection lands on a new sheet with the field panel open; fields are
    /// added (Region to Rows, Sales to Values), the report's cells hold the sums, the aggregation
    /// changes, and each change is one undo step.
    func testBuildAPivotTable() async throws {
        let model = try await blankModel("Pivots")
        try await set(model, [["Region", "Product", "Sales"], ["North", "Tea", 10], ["South", "Tea", 20], ["North", "Rice", 5],
                              ["South", "Rice", 15], ["North", "Tea", 7]], at: "A1")
        model.select(range: SheetRange(a1: "A1:C6")!, active: SheetCell(row: 0, col: 0))
        model.perform(.insertPivot)
        await model.lane.idle()
        try await waitUntil("the report's sheet") { model.sheets.count == 2 && model.pivots.count == 1 }
        await model.lane.idle()
        let pivot = try XCTUnwrap(model.pivots.first)
        XCTAssertEqual(model.sheets[model.sheet].name, pivot.sheet, "the new sheet shows")
        try await waitUntil("the field panel") { model.pivotPanelOpen && model.pivotPanel != nil }
        let panel = try XCTUnwrap(model.pivotPanel)
        XCTAssertEqual(panel.fields.map(\.name), ["Region", "Product", "Sales"])
        model.togglePivotField(try XCTUnwrap(panel.fields.first { $0.name == "Region" }))
        await model.lane.idle()
        model.togglePivotField(try XCTUnwrap(model.pivotPanel?.fields.first { $0.name == "Sales" }))
        await model.lane.idle()
        try await waitUntil("both fields in the panel") { model.pivotPanel?.entries(.values).count == 1 && model.pivotPanel?.entries(.rows).count == 1 }
        let range = try XCTUnwrap(model.pivots.first?.range)
        let cells = try await texts(model, SheetSelection.a1(range)).flatMap { $0 }
        XCTAssertTrue(cells.contains("North") && cells.contains("22") && cells.contains("35"), "\(cells)")
        let value = try XCTUnwrap(model.pivotPanel?.entries(.values).first)
        model.setPivotFunction(value, .count)
        await model.lane.idle()
        try await waitUntil("Count") { model.pivotPanel?.entries(.values).first?.function == "count" }
        model.undo()
        await model.lane.idle()
        try await waitUntil("Sum again after one undo") { model.pivotPanel?.entries(.values).first?.function == "sum" }
        await model.close()
    }

    /// A report that would cover data asks "Replace the data?" (by reason, not message), and Replace sends
    /// the same command with replace: true; a bad field reads the fields again and says so.
    func testAPivotTableOverDataAsksBeforeReplacing() async throws {
        let model = try await blankModel("Replace")
        try await set(model, [["Region", "Sales"], ["North", 10], ["South", 20]], at: "A1")
        try await set(model, [["in the way"]], at: "E2")
        model.runPivot("insert.pivotTable", ["source": "A1:B3", "destination": "Sheet1!E2", "rows": ["Region"], "values": ["Sales"]])
        await model.lane.idle()
        let replace = try XCTUnwrap(model.pivotReplace, "would_overwrite asks")
        XCTAssertNil(model.errorMessage)
        model.confirmPivotReplace(replace)
        await model.lane.idle()
        XCTAssertNil(model.pivotReplace)
        XCTAssertEqual(model.pivots.count, 1)
        model.runPivot("pivot.addField", ["pivot": model.pivots[0].name, "field": "Nope", "area": "rows"])
        await model.lane.idle()
        XCTAssertEqual(model.errorMessage, SheetPivots.message(.badField, engine: ""))
        await model.close()
    }

    // MARK: Engine-backed: .xls, PDF options, the agent

    /// An `.xls` opens through the engine with its note; the first save after an edit creates the `.xlsx`
    /// the note named beside it, the `.xls` is never written, and the screen then edits the `.xlsx`.
    func testEditingAnXlsMakesAnXlsx() async throws {
        let model = try await fixtureModel("structure/s05-legacy.xls", as: "Legacy.xls")
        let xls = root.appendingPathComponent("Legacy.xls")
        let original = try Data(contentsOf: xls)
        XCTAssertEqual(model.xlsNote, "Saving creates Legacy.xlsx. The original .xls stays as it is.")
        // U-3 (the .xls import drops formatting): Keep Editing, then the edit.
        if !model.changesAllowed {
            model.requestChange {}
            model.keepEditing()
        }
        await model.setCell(SheetCell(row: 0, col: 0), sheet: 0, input: "edited")
        let flushed = await model.flush()
        XCTAssertTrue(flushed)
        let xlsx = root.appendingPathComponent("Legacy.xlsx")
        XCTAssertTrue(FileManager.default.fileExists(atPath: xlsx.path), "the .xlsx is made")
        XCTAssertEqual(try Data(contentsOf: xls), original, "the .xls is never written")
        XCTAssertEqual(model.url.lastPathComponent, "Legacy.xlsx", "the screen edits the .xlsx now")
        XCTAssertNil(model.xlsNote)
        XCTAssertNil(model.saveNote, "xls_saved_as_xlsx isn't repeated after the note")
        let reopened = try await SheetsEngine(name: "Legacy.xlsx", file: Data(contentsOf: xlsx))
        let cell = try await reopened.viewport(SheetViewport.Request(row: 0, col: 0, rows: 1, cols: 1))
        XCTAssertEqual(cell.cells.first?.text, "edited")
        try await reopened.close()
        // A second save goes to the same .xlsx.
        await model.setCell(SheetCell(row: 1, col: 0), sheet: 0, input: "again")
        let again = await model.flush()
        XCTAssertTrue(again)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".xlsx") }, ["Legacy.xlsx"])
        await model.close()
    }

    /// agent.md "Excel 97-2003 files": `edit` of an `.xls` without --copy is refused with `permission` and
    /// the exact text, open in Sheets or not; with --copy the copy is an `.xlsx`.
    func testTheAgentEditsAnXlsOnlyAsACopy() async throws {
        let source = Self.shared.appendingPathComponent("structure/s05-legacy.xls")
        try FileManager.default.copyItem(at: source, to: root.appendingPathComponent("Old.xls"))
        let env = SheetsCommandEnvironment(documentsDir: root)
        let batch = #"[{"id":"cell.set","params":{"cell":"A1","input":"x"}}]"#
        let refused = await SheetsCommand.run(["edit", "Old.xls", "--commands", batch], env: env)
        XCTAssertEqual(refused.code, "permission")
        let agent = try String(contentsOf: Self.shared.appendingPathComponent("agent.md"), encoding: .utf8)
        XCTAssertTrue(agent.contains("| `permission` | `edit` of an `.xls` without `--copy` | `\(refused.message ?? "")` |"), "agent.md's exact text")
        XCTAssertEqual(refused.message, SheetsCommand.xlsMessage)
        let copied = await SheetsCommand.run(["edit", "Old.xls", "--commands", batch, "--copy"], env: env)
        XCTAssertNil(copied.code, copied.message ?? "")
        XCTAssertEqual((copied.data?["path"] as? String).map { ($0 as NSString).pathExtension }, "xlsx")
        XCTAssertEqual(copied.data?["copy"] as? Bool, true)
        // outline and read take an .xls.
        let outline = await SheetsCommand.run(["outline", "Old.xls"], env: env)
        XCTAssertNil(outline.code, outline.message ?? "")
    }

    /// The PDF options reach `SS_SAVE_AS`: this sheet only is fewer pages than the whole workbook.
    func testThePDFOptionsReachTheEngine() async throws {
        let model = try await blankModel("Pages")
        try await set(model, [["One"]], at: "A1")
        model.addSheet()
        await model.lane.idle()
        try await set(model, [["Two"]], at: "A1")
        var options = SheetPdfOptions()
        let wholeData = await model.makePDF(format: model.pdfOptionsJSON(options))
        let whole = try XCTUnwrap(wholeData)
        options.scope = .sheet
        options.orientation = .landscape
        options.paper = .a4
        let oneData = await model.makePDF(format: model.pdfOptionsJSON(options))
        let one = try XCTUnwrap(oneData)
        let wholeDocument = try XCTUnwrap(PDFDocument(data: whole)), oneDocument = try XCTUnwrap(PDFDocument(data: one))
        XCTAssertLessThan(oneDocument.pageCount, wholeDocument.pageCount)
        let page = try XCTUnwrap(oneDocument.page(at: 0)?.bounds(for: .mediaBox))
        XCTAssertGreaterThan(page.width, page.height, "landscape")
        XCTAssertEqual(page.width, 842, accuracy: 2, "A4")
        model.requestPDF(.export)
        XCTAssertEqual(model.pdfRequest?.options.paper, SheetPdfOptions.defaultPaper(Locale.current))
        await model.close()
    }

    /// The Custom field's refusal is the reason's short message.
    func testACustomCodeRefusalShowsItsReason() async throws {
        let model = try await blankModel("Codes")
        model.customField(shown: true)
        model.setNumberFormat(.custom, custom: "0.00\"kg")
        await model.lane.idle()
        XCTAssertEqual(model.customReason, "unclosed_quote")
        XCTAssertEqual(model.customError, SheetNumberFormats.refusal("unclosed_quote"))
        model.customField(shown: false)
        await model.close()
    }
}
