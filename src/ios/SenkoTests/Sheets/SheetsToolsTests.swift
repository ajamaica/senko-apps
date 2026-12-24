import XCTest
@testable import Senko

/// Autosave that never fires (closing still saves).
private struct HeldToolsAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// The Analyze tools on iOS (GridCraft v0.20.0): the command shapes and answers without the engine, then
/// each tool through the model on the real engine (totals, text to numbers, tracing, Pick from List,
/// outlines, moving cells, a chart's data range, Solver and a PivotTable's Show Details).
/// Android mirror: SheetsToolsTest.kt.
@MainActor
final class SheetsToolsTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    // MARK: Helpers

    private func blankModel(_ name: String = "Book") async throws -> SheetsDocumentModel {
        let url = try DocumentStore(root: root).create(title: name, template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        return try await SheetsDocumentModel.open(url, scheduler: HeldToolsAutosave())
    }

    private func run(_ model: SheetsDocumentModel, _ id: String, _ params: [String: Any]) async throws {
        var params = params
        params["sheet"] = model.sheet
        let outcome = await model.applyForTesting(id, params)
        guard case .done = outcome else { return XCTFail("\(id): \(outcome)") }
    }

    private func set(_ model: SheetsDocumentModel, _ values: [[Any]], at a1: String) async throws {
        try await run(model, "range.setValues", ["range": a1, "values": values])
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

    private func select(_ model: SheetsDocumentModel, _ a1: String) throws {
        let range = try XCTUnwrap(SheetRange(a1: a1))
        model.select(range: range, active: SheetCell(row: range.row, col: range.col))
    }

    private func hidden(_ model: SheetsDocumentModel, _ row: Int) -> Bool {
        model.layout?.rowHeights.contains { $0.hidden && $0.start <= row && row < $0.start + $0.count } ?? false
    }

    private func json(_ value: [String: Any]) -> NSDictionary { value as NSDictionary }

    // MARK: The table

    func testRefusalsAreReadByReason() {
        XCTAssertEqual(SheetTools.refusal("would_overwrite"), .replace)
        XCTAssertEqual(SheetTools.refusal("no_numbers"), .noNumbers)
        XCTAssertEqual(SheetTools.refusal("no_list"), .noList)
        XCTAssertEqual(SheetTools.refusal("no_cells"), .noCells)
        XCTAssertEqual(SheetTools.refusal("no_value_cell"), .noValueCell)
        XCTAssertEqual(SheetTools.refusal("details_off"), .detailsOff)
        XCTAssertEqual(SheetTools.refusal("something_new"), .other)
        XCTAssertEqual(SheetTools.refusal(nil), .other)
        XCTAssertEqual(SheetTools.message(.other, engine: "The engine's words"), "The engine's words")
        XCTAssertFalse(SheetTools.message(.other, engine: "").isEmpty)
        XCTAssertEqual(json(SheetTools.replacing(["range": "A1:B2"])), json(["range": "A1:B2", "overwrite": true]))
    }

    func testCommandsHaveTheDocumentedShapes() throws {
        XCTAssertEqual(json(SheetTools.total(range: "B2:C4", .runningTotal, .rows)),
                       json(["range": "B2:C4", "function": "runningTotal", "direction": "rows"]))
        XCTAssertEqual(SheetTools.Total.allCases.map(\.rawValue), ["sum", "average", "count", "min", "max", "percentTotal", "runningTotal"])
        for total in SheetTools.Total.allCases {
            XCTAssertFalse(total.title.isEmpty)
            XCTAssertFalse(total.symbol.isEmpty)
        }
        let selection = SheetSelection(active: SheetCell(row: 1, col: 1), range: try XCTUnwrap(SheetRange(a1: "B2:D5")))
        XCTAssertEqual(json(SheetTools.lines(selection, .rows)), json(["rows": "2:5"]))
        XCTAssertEqual(json(SheetTools.lines(selection, .cols)), json(["cols": "B:D"]))
        XCTAssertEqual(json(SheetTools.move(range: try XCTUnwrap(SheetRange(a1: "B2:C3")), to: SheetCell(row: 5, col: 4))),
                       json(["range": "B2:C3", "to": "E6"]))
        XCTAssertEqual(SheetTools.destination(" d4 "), SheetCell(row: 3, col: 3))
        XCTAssertEqual(SheetTools.destination("$D$5"), SheetCell(row: 4, col: 3))
        XCTAssertEqual(SheetTools.destination("B2:C9"), SheetCell(row: 1, col: 1))
        XCTAssertNil(SheetTools.destination("nowhere at all"))
        XCTAssertNil(SheetTools.destination(""))
    }

    func testADraggedBlockStaysOnTheSheet() {
        let source = SheetRange(row: 2, col: 2, rows: 2, cols: 3)
        XCTAssertEqual(SheetTools.moveTarget(source: source, grab: SheetCell(row: 3, col: 3), to: SheetCell(row: 6, col: 5)),
                       SheetRange(row: 5, col: 4, rows: 2, cols: 3))
        XCTAssertEqual(SheetTools.moveTarget(source: source, grab: SheetCell(row: 3, col: 3), to: SheetCell(row: 0, col: 0)),
                       SheetRange(row: 0, col: 0, rows: 2, cols: 3), "the drag can't push it past the top-left corner")
        let far = SheetTools.moveTarget(source: source, grab: SheetCell(row: 2, col: 2), to: SheetCell(row: SheetLimits.rows - 1, col: SheetLimits.cols - 1))
        XCTAssertEqual(far.row, SheetLimits.rows - 2)
        XCTAssertEqual(far.col, SheetLimits.cols - 3)
    }

    func testTracesBecomeArrowsOnTheShownSheet() throws {
        let cell = SheetCell(row: 4, col: 4)
        let precedents: [[String: Any]] = [["sheet": "Sheet1", "range": "$B$2:$C$3"], ["sheet": "Other", "range": "A1"], ["range": "E1"]]
        let found = SheetTools.precedents(precedents, of: cell, sheet: 0, sheetName: "Sheet1")
        XCTAssertEqual(found.arrows.map(\.from), [SheetRange(a1: "B2:C3")!, SheetRange(a1: "E1")!])
        XCTAssertTrue(found.arrows.allSatisfy { $0.to == cell && $0.kind == .precedent })
        XCTAssertEqual(found.elsewhere, 1)
        XCTAssertFalse(found.isEmpty)

        let from = SheetCell(row: 1, col: 1)
        let dependents = SheetTools.dependents([["sheet": "Sheet1", "cell": "D9"]], of: from, sheet: 0, sheetName: "Sheet1")
        XCTAssertEqual(dependents.arrows, [SheetTools.Arrow(from: SheetRange(a1: "B2")!, to: SheetCell(row: 8, col: 3), kind: .dependent)])
        XCTAssertTrue(SheetTools.dependents([[String: Any]](), of: from, sheet: 0, sheetName: "Sheet1").isEmpty)
        XCTAssertTrue(SheetTools.precedents(nil, of: from, sheet: 0, sheetName: "Sheet1").isEmpty)

        let error: [String: Any] = [
            "error": "#DIV/0!", "source": ["sheet": "Sheet1", "cell": "A1"],
            "arrows": [
                ["from": ["sheet": "Sheet1", "range": "A1"], "to": ["sheet": "Sheet1", "cell": "B1"], "kind": "error"],
                ["from": ["sheet": "Sheet1", "range": "B1"], "to": ["sheet": "Sheet1", "cell": "C1"], "kind": "precedent"],
                ["from": ["sheet": "Far", "range": "B1"], "to": ["sheet": "Sheet1", "cell": "C1"], "kind": "error"],
            ],
        ]
        let traced = SheetTools.errorTrace(error, of: SheetCell(row: 0, col: 2), sheet: 0, sheetName: "Sheet1")
        XCTAssertEqual(traced.error, "#DIV/0!")
        XCTAssertEqual(traced.source, SheetCell(row: 0, col: 0))
        XCTAssertEqual(traced.arrows.map(\.kind), [.error, .precedent])
        XCTAssertEqual(traced.elsewhere, 1)
        XCTAssertNil(SheetTools.errorTrace([:], of: from, sheet: 0, sheetName: "Sheet1").error)

        let many: [[String: Any]] = (0..<(SheetTools.maxArrows + 50)).map { ["cell": SheetCell(row: $0, col: 0).a1] }
        XCTAssertEqual(SheetTools.dependents(many, of: from, sheet: 0, sheetName: "Sheet1").arrows.count, SheetTools.maxArrows,
                       "a hub cell draws at most maxArrows")
    }

    func testSelectionsListsAndLevelsParse() {
        XCTAssertEqual(SheetTools.areas(["active": "B2", "selection": "B2,E1:E2"]), [SheetRange(a1: "B2")!, SheetRange(a1: "E1:E2")!])
        XCTAssertTrue(SheetTools.areas([:]).isEmpty)
        XCTAssertTrue(SheetTools.areas(nil).isEmpty)
        XCTAssertEqual(SheetTools.bounds([SheetRange(a1: "B2")!, SheetRange(a1: "E1:E2")!]), SheetRange(a1: "B1:E2"))
        XCTAssertNil(SheetTools.bounds([]))
        let list = SheetTools.listItems(["items": ["North", "South"], "truncated": true])
        XCTAssertEqual(list.items, ["North", "South"])
        XCTAssertTrue(list.truncated)
        XCTAssertTrue(SheetTools.listItems(nil).items.isEmpty)
        XCTAssertFalse(SheetTools.listItems(nil).truncated)
        XCTAssertEqual(SheetTools.levels(0), [])
        XCTAssertEqual(SheetTools.levels(1), [1, 2])
        XCTAssertEqual(SheetTools.levels(3), [1, 2, 3, 4])
        XCTAssertEqual(SheetTools.levels(12).count, 8, "never more than Excel's eight")
        XCTAssertEqual(SheetTools.local("Sheet1!$A$3"), "A3")
        XCTAssertEqual(SheetTools.range("'My Sheet'!$B$2:$C$3"), SheetRange(a1: "B2:C3"))
        XCTAssertNil(SheetTools.range(nil))
    }

    func testTheSolverFormReadsAndWritesTheModel() throws {
        let stored: [String: Any] = ["objective": "Sheet1!$B$10", "goal": "value", "value": 12.5, "variables": "Sheet1!$B$2:$B$4",
                                     "constraints": ["B5 <= 10", "B2 int"], "method": "simplex"]
        let model = try XCTUnwrap(SheetTools.SolverModel(json: stored))
        XCTAssertEqual(model.objective, "B10")
        XCTAssertEqual(model.goal, .value)
        XCTAssertEqual(model.value, "12.5")
        XCTAssertEqual(model.variables, "B2:B4")
        XCTAssertEqual(model.constraints, ["B5 <= 10", "B2 int"])
        XCTAssertEqual(model.method, .simplex)
        XCTAssertEqual(json(model.params), json(["objective": "B10", "goal": "value", "value": 12.5, "variables": "B2:B4",
                                                 "constraints": ["B5 <= 10", "B2 int"], "method": "simplex"]))
        XCTAssertNil(SheetTools.SolverModel(json: NSNull()), "no model on the sheet")
        XCTAssertNil(SheetTools.SolverModel(json: [String: Any]()))

        var form = SheetTools.SolverModel()
        XCTAssertFalse(form.isComplete)
        form.objective = " B10 "
        form.variables = "B2:B4"
        form.constraints = [" B5 <= 10 ", "", "  "]
        XCTAssertTrue(form.isComplete)
        XCTAssertEqual(json(form.params), json(["objective": "B10", "goal": "max", "variables": "B2:B4", "constraints": ["B5 <= 10"], "method": "grg"]))
        form.goal = .value
        form.value = "soon"
        XCTAssertFalse(form.isComplete, "Value Of needs a number")
        form.value = "3"
        XCTAssertTrue(form.isComplete)
        for goal in SheetTools.SolverModel.Goal.allCases { XCTAssertFalse(goal.title.isEmpty) }
        for method in SheetTools.SolverModel.Method.allCases { XCTAssertFalse(method.title.isEmpty) }

        let solved = SheetTools.SolverOutcome(["status": "optimal", "objective": 42.0, "changed": true])
        XCTAssertTrue(solved.solved)
        XCTAssertEqual(solved.objective, 42)
        XCTAssertTrue(solved.changed)
        var messages = Set<String>()
        for status in ["optimal", "converged", "cannotImprove", "iterationLimit", "infeasible", "unbounded", "notLinear", "anything else"] {
            let outcome = SheetTools.SolverOutcome(["status": status])
            XCTAssertEqual(outcome.solved, ["optimal", "converged", "cannotImprove"].contains(status), status)
            messages.insert(outcome.message)
        }
        XCTAssertEqual(messages.count, 8, "each way a solve ends has its own words")
    }

    // MARK: The ribbon

    func testTheAnalyzeTabIsBoundToItsCommands() throws {
        let analyze = try XCTUnwrap(SheetRibbon.tabs.first { $0.tab == .analyze })
        XCTAssertEqual(analyze.groups.map(\.group), [.analysis, .audit, .structure, .solve])
        XCTAssertEqual(Set(SheetRibbon.groups(.analyze).joined().flatMap(\.commands)), [
            "analysis.addTotal", "formulas.convertToNumber", "formulas.tracePrecedents", "formulas.selectPrecedents", "formulas.traceDependents",
            "formulas.selectDependents", "formulas.traceError", "formulas.removeArrows", "data.group", "data.ungroup", "data.hideDetail",
            "data.showDetail", "data.showLevels", "data.outlineSettings", "data.validationList", "range.move", "data.solver",
            "data.solverSaveModel", "data.solverLoadModel", "data.solverReset", "data.solverReport",
        ])
        XCTAssertFalse(SheetRibbon.Tab.analyze.title.isEmpty)
    }

    // MARK: Engine-backed

    /// Totals are formulas beside the block, selected afterwards and one undo step; a second total over
    /// them asks "Replace the data?" by reason and then sends the same command with overwrite.
    func testTotalsAskBeforeTheyReplaceData() async throws {
        let model = try await blankModel("Totals")
        try await set(model, [["Item", "Q1", "Q2"], ["Tea", 10, 20], ["Milk", 30, 40]], at: "A1")
        try select(model, "A1:C3")
        model.requestTotals()
        try await waitUntil("the Totals sheet") { model.tools.totals != nil }
        let request = try XCTUnwrap(model.tools.totals)
        XCTAssertEqual(request.range, "A1:C3")
        model.addTotal(request, .sum, .columns)
        await model.lane.idle()
        XCTAssertNil(model.tools.totals)
        let totals = try await texts(model, "B4:C4")
        XCTAssertEqual(totals, [["40", "60"]])
        XCTAssertEqual(SheetSelection.a1(model.selectionRange), "B4:C4", "the totals are selected")

        model.addTotal(SheetsTotalsRequest(range: "A1:C3"), .average, .columns)
        await model.lane.idle()
        let replace = try XCTUnwrap(model.tools.replace, "would_overwrite asks")
        XCTAssertNil(model.errorMessage)
        model.confirmToolReplace(replace)
        await model.lane.idle()
        XCTAssertNil(model.tools.replace)
        let averages = try await texts(model, "B4:C4")
        XCTAssertEqual(averages, [["20", "30"]])
        model.undo()
        await model.lane.idle()
        let undone = try await texts(model, "B4:C4")
        XCTAssertEqual(undone, [["40", "60"]], "one undo step")

        // No numbers: a refusal in words, by reason.
        model.addTotal(SheetsTotalsRequest(range: "A1:A3"), .sum, .columns)
        await model.lane.idle()
        XCTAssertEqual(model.errorMessage, SheetTools.message(.noNumbers, engine: ""))
        XCTAssertNil(model.tools.replace)
        await model.close()
    }

    func testTextToNumbersSaysHowManyCellsChanged() async throws {
        let model = try await blankModel("Numbers")
        try await set(model, [["'12"], ["'3.5"], ["'tea"]], at: "A1")
        try select(model, "A1:A3")
        model.convertToNumbers()
        await model.lane.idle()
        XCTAssertEqual(model.toast, String(format: AppLocalized("Cells changed to numbers: %lld"), 2))
        model.convertToNumbers()
        await model.lane.idle()
        XCTAssertEqual(model.toast, AppLocalized("No numbers stored as text here."))
        await model.close()
    }

    /// A trace is a read: arrows on the grid, the revision left alone; the next edit takes them away.
    func testATraceDrawsArrowsUntilTheNextEdit() async throws {
        let model = try await blankModel("Trace")
        for (cell, input) in [("B2", "0"), ("E1", "=1/B2"), ("E2", "=E1+1"), ("E3", "=E2*2")] {
            try await run(model, "cell.set", ["cell": cell, "input": input])
        }
        try select(model, "E3")
        let revision = model.revision
        model.trace(.precedent)
        await model.lane.idle()
        XCTAssertEqual(model.tools.trace?.arrows, [SheetTools.Arrow(from: SheetRange(a1: "E2")!, to: SheetCell(row: 2, col: 4), kind: .precedent)])
        XCTAssertEqual(model.grid.trace.count, 1, "the grid draws it")
        XCTAssertEqual(model.revision, revision, "a trace changes nothing")

        model.trace(.error)
        await model.lane.idle()
        let traced = try XCTUnwrap(model.tools.trace)
        XCTAssertEqual(traced.error, "#DIV/0!")
        XCTAssertEqual(traced.source, SheetCell(row: 0, col: 4))
        XCTAssertTrue(traced.arrows.contains { $0.kind == .error })
        XCTAssertEqual(model.toast, String(format: AppLocalized("The error starts in %@."), "E1"))

        try select(model, "E1")
        model.trace(.dependent)
        await model.lane.idle()
        XCTAssertEqual(model.tools.trace?.arrows, [SheetTools.Arrow(from: SheetRange(a1: "E1")!, to: SheetCell(row: 1, col: 4), kind: .dependent)])
        model.goTo(.dependent)
        await model.lane.idle()
        XCTAssertEqual(model.selection, SheetCell(row: 1, col: 4), "Go to Dependents selects E2")

        // Nothing to find: a note, or the refusal's words.
        try select(model, "A1")
        model.toast = nil
        model.trace(.dependent)
        await model.lane.idle()
        XCTAssertEqual(model.toast, AppLocalized("No formula reads this cell."))
        model.goTo(.precedent)
        await model.lane.idle()
        XCTAssertEqual(model.errorMessage, SheetTools.message(.noCells, engine: ""))

        // An edit: the arrows were read for the old cells, so they go.
        try select(model, "E3")
        model.trace(.precedent)
        await model.lane.idle()
        XCTAssertNotNil(model.tools.trace)
        try await run(model, "cell.set", ["cell": "B2", "input": "4"])
        await model.lane.idle()
        try await waitUntil("the arrows go after an edit") { model.tools.trace == nil && model.grid.trace.isEmpty }

        model.trace(.precedent)
        await model.lane.idle()
        XCTAssertNotNil(model.tools.trace)
        model.removeArrows()
        await model.lane.idle()
        XCTAssertNil(model.tools.trace)
        XCTAssertTrue(model.grid.trace.isEmpty)
        await model.close()
    }

    func testPickFromListSearchesAndSetsTheCell() async throws {
        let model = try await blankModel("List")
        try await run(model, "data.validation", ["range": "E1", "type": "list", "formula1": "Red,Green,Dark Red"])
        try select(model, "E1")
        model.requestPickList()
        await model.lane.idle()
        let request = try XCTUnwrap(model.tools.pickList)
        XCTAssertEqual(request.items, ["Red", "Green", "Dark Red"])
        XCTAssertFalse(request.truncated)
        model.searchPickList("re")
        await model.lane.idle()
        XCTAssertEqual(model.tools.pickList?.items, ["Red", "Dark Red"])
        model.pick("Dark Red", for: request)
        await model.lane.idle()
        XCTAssertNil(model.tools.pickList)
        let cell = try await texts(model, "E1")
        XCTAssertEqual(cell, [["Dark Red"]])

        try select(model, "A1")
        model.requestPickList()
        await model.lane.idle()
        XCTAssertNil(model.tools.pickList)
        XCTAssertEqual(model.errorMessage, SheetTools.message(.noList, engine: ""))
        await model.close()
    }

    /// Groups show in the layout's outline; the level buttons hide and show them; the summary side is a setting.
    func testOutlinesGroupAndShowLevels() async throws {
        let model = try await blankModel("Outline")
        try await set(model, [["Item", "Q1"], ["Tea", 10], ["Milk", 30], ["All", 40]], at: "A1")
        XCTAssertNil(model.outline, "nothing grouped")
        try select(model, "A2:B3")
        model.group(.rows)
        await model.lane.idle()
        try await waitUntil("the outline") { model.outline?.rows == 1 }
        XCTAssertEqual(model.outline?.cols, 0)
        XCTAssertEqual(model.outline?.summaryBelow, true)
        XCTAssertEqual(SheetTools.levels(model.outline?.rows ?? 0), [1, 2])
        model.showLevel(.rows, 1)
        await model.lane.idle()
        try await waitUntil("rows 2 and 3 are hidden") { hidden(model, 1) && hidden(model, 2) }
        model.setDetail(.rows, shown: true)
        await model.lane.idle()
        try await waitUntil("and shown again") { !hidden(model, 1) }
        model.setSummary(below: false)
        await model.lane.idle()
        try await waitUntil("summary rows above") { model.outline?.summaryBelow == false }
        model.ungroup(.rows)
        await model.lane.idle()
        try await waitUntil("no outline") { model.outline == nil }
        await model.close()
    }

    /// Move Cells: a typed destination or a drag both send `range.move`; data in the way asks first.
    func testMovedCellsAskBeforeReplacingData() async throws {
        let model = try await blankModel("Move")
        try await set(model, [[1, 2], [3, 4]], at: "B2")
        try await run(model, "cell.set", ["cell": "A6", "input": "=B2+C3"])
        try select(model, "B2:C3")
        model.requestMove()
        try await waitUntil("the Move sheet") { model.tools.move != nil }
        let request = try XCTUnwrap(model.tools.move)
        XCTAssertEqual(request.source, SheetRange(a1: "B2:C3"))
        model.startMoving()
        XCTAssertTrue(model.tools.moving)
        XCTAssertTrue(model.grid.moving)
        XCTAssertNil(model.tools.move)
        model.move(request.source, to: SheetCell(row: 1, col: 4))
        await model.lane.idle()
        XCTAssertFalse(model.tools.moving, "one move ends move mode")
        XCTAssertFalse(model.grid.moving)
        let moved = try await texts(model, "E2:F3")
        XCTAssertEqual(moved, [["1", "2"], ["3", "4"]])
        XCTAssertEqual(SheetSelection.a1(model.selectionRange), "E2:F3", "the moved cells are selected")
        let follows = try await texts(model, "A6")
        XCTAssertEqual(follows, [["5"]], "the formula follows the cells")

        try await set(model, [["in the way"]], at: "A1")
        model.move(SheetRange(a1: "E2:F3")!, to: SheetCell(row: 0, col: 0))
        await model.lane.idle()
        let replace = try XCTUnwrap(model.tools.replace, "would_overwrite asks")
        model.cancelToolReplace()
        XCTAssertNil(model.tools.replace)
        let kept = try await texts(model, "A1")
        XCTAssertEqual(kept, [["in the way"]])
        model.confirmToolReplace(replace)
        await model.lane.idle()
        let replaced = try await texts(model, "A1:B2")
        XCTAssertEqual(replaced, [["1", "2"], ["3", "4"]])

        // Let go where it was: nothing is sent.
        let revision = model.revision
        model.startMoving()
        model.move(SheetRange(a1: "A1:B2")!, to: SheetCell(row: 0, col: 0))
        await model.lane.idle()
        XCTAssertEqual(model.revision, revision)
        XCTAssertFalse(model.tools.moving)
        await model.close()
    }

    func testAChartTakesANewDataRange() async throws {
        let model = try await blankModel("Chart")
        try await set(model, [["Item", "Q1", "Q2"], ["Tea", 10, 20], ["Milk", 30, 40]], at: "A1")
        try await run(model, "insert.chart", ["range": "A1:C3", "type": "column"])
        await model.lane.idle()
        try await waitUntil("the chart") { model.layout?.charts.count == 1 }
        let chart = try XCTUnwrap(model.layout?.charts.first)
        let id = try XCTUnwrap(chart.id)
        XCTAssertEqual(chart.series, 2)
        model.requestChartRange(id)
        try await waitUntil("the Data Range sheet") { model.tools.chartRange != nil }
        let request = try XCTUnwrap(model.tools.chartRange)
        model.setChartRange(request, " B2:B3 ")
        await model.lane.idle()
        XCTAssertNil(model.tools.chartRange)
        try await waitUntil("one series") { model.layout?.charts.first?.series == 1 }
        model.setChartRange(SheetsChartRangeRequest(chart: id), "nowhere")
        await model.lane.idle()
        XCTAssertNotNil(model.errorMessage, "a range the engine can't read is refused in words")
        await model.close()
    }

    /// Solver: the form opens with the active cell as the objective; Solve writes the solution (one undo
    /// step); the model is saved to cells (asking before it replaces data), reset and loaded back; the
    /// Answer Report is a new sheet, which shows.
    func testSolverSolvesSavesLoadsAndReports() async throws {
        let model = try await blankModel("Solver")
        try await set(model, [[1], [1]], at: "A1")
        try await run(model, "cell.set", ["cell": "A3", "input": "=3*A1+2*A2"])
        try await run(model, "cell.set", ["cell": "A4", "input": "=A1+A2"])
        try select(model, "A3")
        model.requestSolver()
        try await waitUntil("the Solver form") { model.tools.solver != nil }
        XCTAssertEqual(model.tools.solver?.model.objective, "A3", "no model on the sheet: the active cell")

        var form = try XCTUnwrap(model.tools.solver?.model)
        form.variables = "A1:A2"
        form.constraints = ["A4 <= 10", "A1 <= 6"]
        form.method = .simplex
        model.solve(form)
        await model.lane.idle()
        try await waitUntil("the solve") { model.tools.solver?.outcome != nil }
        let outcome = try XCTUnwrap(model.tools.solver?.outcome)
        XCTAssertTrue(outcome.solved, outcome.status)
        XCTAssertEqual(outcome.objective, 26)
        XCTAssertEqual(model.tools.solver?.busy, false)
        let values = try await texts(model, "A1:A3")
        XCTAssertEqual(values, [["6"], ["4"], ["26"]])

        // A model the engine can't read: its words in the form.
        var bad = form
        bad.variables = "not cells"
        model.solve(bad)
        await model.lane.idle()
        try await waitUntil("the refusal") { model.tools.solver?.problem != nil }
        XCTAssertNil(model.tools.solver?.outcome)
        model.solve(form)
        await model.lane.idle()
        try await waitUntil("solved again") { model.tools.solver?.outcome?.solved == true }

        model.saveSolverModel(to: " C1 ")
        await model.lane.idle()
        try await waitUntil("saved") { model.tools.solver?.note != nil }
        XCTAssertEqual(model.tools.solver?.note, String(format: AppLocalized("Model saved to %@."), "C1:C5"))
        model.saveSolverModel(to: "C1")
        await model.lane.idle()
        let replace = try XCTUnwrap(model.tools.replace, "saving over the saved model asks")
        model.confirmToolReplace(replace)
        await model.lane.idle()
        XCTAssertNil(model.tools.replace)

        model.resetSolver()
        await model.lane.idle()
        try await waitUntil("reset") { model.tools.solver?.model == SheetTools.SolverModel() }
        model.loadSolverModel(from: "C1")
        await model.lane.idle()
        try await waitUntil("loaded") { model.tools.solver?.model.objective == "A3" }
        XCTAssertEqual(model.tools.solver?.model.variables, "A1:A2")
        XCTAssertEqual(model.tools.solver?.model.constraints, ["A4 <= 10", "A1 <= 6"])
        XCTAssertEqual(model.tools.solver?.model.method, .simplex)
        XCTAssertEqual(model.tools.solver?.note, AppLocalized("Model loaded."))

        model.solve(try XCTUnwrap(model.tools.solver?.model))
        await model.lane.idle()
        try await waitUntil("solved from the loaded model") { model.tools.solver?.outcome?.solved == true }
        model.solverReport()
        await model.lane.idle()
        try await waitUntil("the report's sheet shows") { model.sheets.count == 2 && model.sheets[model.sheet].name == "Answer Report 1" }
        XCTAssertNil(model.tools.solver, "the form goes when the report shows")
        await model.close()
    }

    /// Show Details lists the records behind a value on a new sheet, which shows; turned off on the
    /// PivotTable, it is refused in words.
    func testShowDetailsOpensTheRecordsOnANewSheet() async throws {
        let model = try await blankModel("Details")
        try await set(model, [["Region", "Sales"], ["North", 10], ["South", 20], ["North", 5]], at: "A1")
        model.runPivot("insert.pivotTable", ["source": "A1:B4", "destination": "Sheet1!D1", "name": "Sales", "rows": ["Region"], "values": ["Sales"]])
        await model.lane.idle()
        try await waitUntil("the PivotTable") { model.pivots.count == 1 }
        XCTAssertEqual(model.pivots.first?.enableShowDetails, true)
        try select(model, "E2")
        try await waitUntil("the active cell is in the report") { model.pivotAtSelection != nil }
        XCTAssertTrue(model.canShowPivotDetails)

        model.runPivot("pivot.options", SheetPivots.options("Sales", enableShowDetails: false))
        await model.lane.idle()
        try await waitUntil("Show Details off") { model.pivots.first?.enableShowDetails == false }
        model.showPivotDetails()
        await model.lane.idle()
        XCTAssertEqual(model.errorMessage, SheetTools.message(.detailsOff, engine: ""))
        model.errorMessage = nil
        model.runPivot("pivot.options", SheetPivots.options("Sales", enableShowDetails: true))
        await model.lane.idle()
        try await waitUntil("Show Details on") { model.pivots.first?.enableShowDetails == true }

        try select(model, "A1")
        XCTAssertFalse(model.canShowPivotDetails, "outside the report")
        try select(model, "E2")
        model.showPivotDetails()
        await model.lane.idle()
        try await waitUntil("the records' sheet shows") { model.sheets.count == 2 && model.sheet == 0 }
        XCTAssertNil(model.errorMessage)
        let records = try await texts(model, "A1:B3")
        XCTAssertEqual(records.first, ["Region", "Sales"])
        XCTAssertEqual(Set(records.dropFirst().map { $0[1] }), ["10", "5"], "North's two records")
        await model.close()
    }
}
