import Foundation
import UIKit

// The Analyze tools on the Sheets model (GridCraft v0.20.0): Quick Analysis totals, text to numbers,
// tracing precedents, dependents and errors, Pick from List, outlines, a chart's data range, moving
// cells, Solver and a PivotTable's Show Details. A change goes through U-3 (`requestChange`) and the
// edit lane as one undo step; a read runs in the lane and asks nothing. Android: SheetsModel.kt.

/// Quick Analysis › Totals: the sheet is up for this range.
struct SheetsTotalsRequest: Identifiable, Equatable {
    let id = UUID()
    var range: String
}

/// A tool's command that would write over cells holding data: "Replace the data?" waits for the answer.
struct SheetsToolReplace: Identifiable {
    let id = UUID()
    var command: String
    var params: [String: Any]
    var sheetOps: Bool
    var then: (@MainActor ([String: Any]?) -> Void)?
}

/// Pick from List: a cell's list validation entries.
struct SheetsPickListRequest: Identifiable, Equatable {
    let id = UUID()
    var cell: SheetCell
    var sheet: Int
    var items: [String]
    var truncated: Bool
}

/// A chart's Data Range field.
struct SheetsChartRangeRequest: Identifiable, Equatable {
    let id = UUID()
    var chart: Int
}

/// Move Cells: the block to move.
struct SheetsMoveRequest: Identifiable, Equatable {
    let id = UUID()
    var source: SheetRange
}

/// Solver: the sheet's model in the form, and how the last solve ended.
struct SheetsSolverRequest: Identifiable, Equatable {
    let id = UUID()
    var model: SheetTools.SolverModel
    var outcome: SheetTools.SolverOutcome?
    /// A refusal, shown in the form.
    var problem: String?
    var busy = false
    /// The note under Save and Load ("Saved to H1:H5").
    var note: String?
}

/// The Analyze tools' sheets, prompts and modes.
struct SheetsToolsState {
    var totals: SheetsTotalsRequest?
    var replace: SheetsToolReplace?
    var pickList: SheetsPickListRequest?
    var chartRange: SheetsChartRangeRequest?
    var move: SheetsMoveRequest?
    var solver: SheetsSolverRequest?
    var outlineOpen = false
    /// Move mode: a drag on the selection moves its cells.
    var moving = false
    /// The arrows on the grid, and the revision they were read at (an edit clears them).
    var trace: SheetTools.Trace?
    var traceRevision: UInt64 = 0

    /// A sheet or a prompt of the tools is asked for.
    var requestsPresentation: Bool {
        totals != nil || replace != nil || pickList != nil || chartRange != nil || move != nil || solver != nil || outlineOpen
    }
}

extension SheetsDocumentModel {
    /// GridCraft's range commands act on its active sheet: the shown sheet is made active first, in the same lane step.
    private func toolsPrelude() -> [Step] {
        [Self.step("selection.set", ["range": selection.a1, "active": selection.a1, "sheet": sheet])]
    }

    private var shownSheetName: String { sheets.indices.contains(sheet) ? sheets[sheet].name : "" }

    // MARK: Running a tool

    /// One tool command: U-3, the lane, one undo step. A refusal is shown by its `reason`:
    /// `would_overwrite` asks "Replace the data?" and sends the same command with `overwrite: true`.
    func runTool(_ id: String, _ params: [String: Any], sheetOps: Bool = false, then: (@MainActor ([String: Any]?) -> Void)? = nil) {
        requestChange { [weak self] in
            guard let self else { return }
            self.enqueueEdit([Self.step(id, params)], prelude: self.toolsPrelude(), sheetOps: sheetOps, alert: false) { [weak self] outcome in
                guard let self else { return }
                switch outcome {
                case .done(let result): then?(result)
                case .failed(let error): self.toolRefused(error, id: id, params: params, sheetOps: sheetOps, then: then)
                case .skipped: break
                }
            }
        }
    }

    private func toolRefused(_ error: SheetsEngine.BridgeError, id: String, params: [String: Any], sheetOps: Bool,
                             then: (@MainActor ([String: Any]?) -> Void)?) {
        guard error.code == "engine" else {
            errorMessage = Self.message(for: error)
            return
        }
        let refusal = SheetTools.refusal(error.reason)
        if refusal == .replace {
            tools.replace = SheetsToolReplace(command: id, params: params, sheetOps: sheetOps, then: then)
            return
        }
        errorMessage = SheetTools.message(refusal, engine: error.message)
    }

    /// "Replace the data?": Replace sends the same command again with `overwrite: true`.
    func confirmToolReplace(_ replace: SheetsToolReplace) {
        tools.replace = nil
        runTool(replace.command, SheetTools.replacing(replace.params), sheetOps: replace.sheetOps, then: replace.then)
    }

    func cancelToolReplace() { tools.replace = nil }

    // MARK: Quick Analysis › Totals, text to numbers

    /// Totals…: U-3 first, then the sheet (the selection, or the sheet's data around one cell).
    func requestTotals() {
        guard acceptsInput, commands.isEnabled("analysis.addTotal") else { return }
        let range = chartSourceRange(currentSelection)
        requestChange { [weak self] in self?.tools.totals = SheetsTotalsRequest(range: range) }
    }

    /// The totals are written beside the block and then selected.
    func addTotal(_ request: SheetsTotalsRequest, _ function: SheetTools.Total, _ direction: SheetTools.Direction) {
        tools.totals = nil
        runTool("analysis.addTotal", SheetTools.total(range: request.range, function, direction)) { [weak self] result in
            guard let self, let output = SheetTools.range(result?["output"] as? String) else { return }
            self.select(range: output, active: SheetCell(row: output.row, col: output.col))
            self.grid.scroll(to: SheetCell(row: output.row, col: output.col))
        }
    }

    /// Text to Numbers: the selection's cells whose text is a number become numbers.
    func convertToNumbers() {
        guard acceptsInput else { return }
        runTool("formulas.convertToNumber", ["range": commandRange(currentSelection)]) { [weak self] result in
            let converted = SheetChart.int(result?["converted"]) ?? 0
            self?.toast = converted == 0 ? AppLocalized("No numbers stored as text here.")
                : String(format: AppLocalized("Cells changed to numbers: %lld"), converted)
        }
    }

    // MARK: Auditing

    /// Trace Precedents, Trace Dependents or Trace Error on the active cell: arrows on the grid. A read
    /// (allowed while Ask Senko holds the sheet).
    func trace(_ kind: SheetTools.Arrow.Kind) {
        guard isOpen else { return }
        if editing { commitEditing(move: nil) }
        let cell = selection, sheet = self.sheet, name = shownSheetName
        let id = switch kind {
        case .precedent: "formulas.tracePrecedents"
        case .dependent: "formulas.traceDependents"
        case .error: "formulas.traceError"
        }
        lane.submit { [weak self] in
            guard let self, !self.closed, self.sheet == sheet else { return }
            let read = await self.readOnShownSheet(id, ["cell": cell.a1])
            if let error = read.error {
                self.errorMessage = Self.message(for: error)
                return
            }
            let trace = switch kind {
            case .precedent: SheetTools.precedents(read.result, of: cell, sheet: sheet, sheetName: name)
            case .dependent: SheetTools.dependents(read.result, of: cell, sheet: sheet, sheetName: name)
            case .error: SheetTools.errorTrace(read.result as? [String: Any], of: cell, sheet: sheet, sheetName: name)
            }
            self.show(trace, kind)
        }
    }

    private func show(_ trace: SheetTools.Trace, _ kind: SheetTools.Arrow.Kind) {
        if trace.isEmpty {
            toast = switch kind {
            case .precedent: AppLocalized("This cell’s formula reads no other cells.")
            case .dependent: AppLocalized("No formula reads this cell.")
            case .error: trace.error == nil ? AppLocalized("This cell has no error.") : AppLocalized("The error starts in this cell.")
            }
            return
        }
        tools.trace = trace
        tools.traceRevision = revision
        grid.setTrace(trace.arrows)
        if trace.elsewhere > 0 {
            toast = String(format: AppLocalized("Cells on other sheets: %lld"), trace.elsewhere)
        } else if kind == .error, let source = trace.source {
            toast = String(format: AppLocalized("The error starts in %@."), source.a1)
        }
    }

    /// Remove Arrows.
    func removeArrows() {
        tools.trace = nil
        grid.setTrace([])
        lane.submit { [weak self] in _ = await self?.readOnShownSheet("formulas.removeArrows", [:]) }
    }

    /// The layout was read again: arrows read at an earlier revision or on another sheet go.
    func toolsLayoutRead() {
        guard let trace = tools.trace, trace.sheet != sheet || tools.traceRevision != revision else { return }
        tools.trace = nil
        grid.setTrace([])
    }

    /// Go to Precedents or Go to Dependents: the cells on this sheet are selected (the first block of them).
    func goTo(_ kind: SheetTools.Arrow.Kind) {
        guard isOpen else { return }
        if editing { commitEditing(move: nil) }
        let cell = selection, sheet = self.sheet
        let id = kind == .dependent ? "formulas.selectDependents" : "formulas.selectPrecedents"
        lane.submit { [weak self] in
            guard let self, !self.closed, self.sheet == sheet else { return }
            let read = await self.readOnShownSheet(id, ["cell": cell.a1])
            if let error = read.error {
                self.errorMessage = error.code == "engine" ? SheetTools.message(SheetTools.refusal(error.reason), engine: error.message)
                    : Self.message(for: error)
                return
            }
            let areas = SheetTools.areas(read.result as? [String: Any])
            guard let first = areas.first else { return }
            let active = SheetCell(row: first.row, col: first.col)
            self.select(range: first, active: active)
            self.grid.scroll(to: active)
            if areas.count > 1 { self.toast = String(format: AppLocalized("Selected the first of %lld ranges."), areas.count) }
        }
    }

    // MARK: Pick from List

    /// Pick from List: the active cell's list validation entries. The read asks nothing; the pick is the edit.
    func requestPickList() {
        guard acceptsInput else { return }
        if editing { commitEditing(move: nil) }
        let cell = selection, sheet = self.sheet
        lane.submit { [weak self] in
            guard let self, !self.closed, self.sheet == sheet else { return }
            let read = await self.readOnShownSheet("data.validationList", ["cell": cell.a1])
            if let error = read.error {
                self.errorMessage = error.code == "engine" ? SheetTools.message(SheetTools.refusal(error.reason), engine: error.message)
                    : Self.message(for: error)
                return
            }
            let list = SheetTools.listItems(read.result as? [String: Any])
            self.tools.pickList = SheetsPickListRequest(cell: cell, sheet: sheet, items: list.items, truncated: list.truncated)
        }
    }

    /// The search field changed: the engine's search (a word that starts with the text; case and accents ignored).
    func searchPickList(_ text: String) {
        guard let request = tools.pickList else { return }
        let search = text.trimmingCharacters(in: .whitespaces)
        lane.submit { [weak self] in
            guard let self, self.tools.pickList?.id == request.id, self.sheet == request.sheet else { return }
            var params: [String: Any] = ["cell": request.cell.a1]
            if !search.isEmpty { params["search"] = search }
            let read = await self.readOnShownSheet("data.validationList", params)
            guard read.error == nil, self.tools.pickList?.id == request.id else { return }
            let list = SheetTools.listItems(read.result as? [String: Any])
            self.tools.pickList?.items = list.items
            self.tools.pickList?.truncated = list.truncated
        }
    }

    /// The picked entry goes into the cell (`cell.set`).
    func pick(_ item: String, for request: SheetsPickListRequest) {
        tools.pickList = nil
        requestChange { [weak self] in
            self?.enqueueEdit([Self.step("cell.set", ["sheet": request.sheet, "cell": request.cell.a1, "input": item])])
        }
    }

    // MARK: Outlines

    /// The shown sheet's outline; nil when nothing is grouped.
    var outline: SheetLayout.Outline? { layout?.outline }

    func group(_ axis: SheetTools.Axis) { runTool("data.group", SheetTools.lines(currentSelection, axis)) }

    func ungroup(_ axis: SheetTools.Axis) { runTool("data.ungroup", SheetTools.lines(currentSelection, axis)) }

    /// Collapses or expands the selection's groups.
    func setDetail(_ axis: SheetTools.Axis, shown: Bool) {
        runTool(shown ? "data.showDetail" : "data.hideDetail", SheetTools.lines(currentSelection, axis))
    }

    /// A level button: 1 shows only the top summaries; the deepest level plus one shows everything.
    func showLevel(_ axis: SheetTools.Axis, _ level: Int) { runTool("data.showLevels", [axis.rawValue: level]) }

    func setSummary(below: Bool? = nil, right: Bool? = nil) {
        var params: [String: Any] = [:]
        if let below { params["summaryBelow"] = below }
        if let right { params["summaryRight"] = right }
        guard !params.isEmpty else { return }
        runTool("data.outlineSettings", params)
    }

    // MARK: A chart's data range

    func requestChartRange(_ chart: Int) {
        requestChange { [weak self] in self?.tools.chartRange = SheetsChartRangeRequest(chart: chart) }
    }

    /// The block every series' values come from (`chart.setValuesRange`).
    func setChartRange(_ request: SheetsChartRangeRequest, _ range: String) {
        tools.chartRange = nil
        runTool("chart.setValuesRange", ["chart": request.chart, "range": range.trimmingCharacters(in: .whitespaces)])
    }

    // MARK: Moving cells

    /// The selection as the block Move Cells moves (whole rows and columns cut to the data).
    var moveSource: SheetRange { SheetRange(a1: commandRange(currentSelection)) ?? selectionRange }

    /// Move Cells…: U-3 first, then the sheet (a destination, or Drag on the Sheet).
    func requestMove() {
        guard acceptsInput, commands.isEnabled("range.move") else { return }
        let source = moveSource
        requestChange { [weak self] in self?.tools.move = SheetsMoveRequest(source: source) }
    }

    /// Move mode: a drag on the selection moves its cells, until one move or a tap elsewhere.
    func startMoving() {
        guard acceptsInput else { return }
        tools.move = nil
        endFill()
        tools.moving = true
        grid.setMoving(true)
        toast = AppLocalized("Drag the selection to its new place.")
    }

    func endMoving() {
        guard tools.moving else { return }
        tools.moving = false
        grid.setMoving(false)
    }

    /// The block let go at `cell` (its new top-left), or Move with a typed destination: `range.move`,
    /// one undo step; the moved cells are then selected.
    func move(_ source: SheetRange, to cell: SheetCell) {
        tools.move = nil
        endMoving()
        guard cell.row != source.row || cell.col != source.col else { return }
        runTool("range.move", SheetTools.move(range: source, to: cell)) { [weak self] result in
            guard let self, let pasted = SheetTools.range(result?["pasted"] as? String) else { return }
            self.select(range: pasted, active: SheetCell(row: pasted.row, col: pasted.col))
            self.grid.scroll(to: SheetCell(row: pasted.row, col: pasted.col))
        }
    }

    // MARK: Solver

    /// Solver…: U-3 first, then the form with the sheet's model (or the active cell as the objective).
    func requestSolver() {
        guard acceptsInput, commands.isEnabled("data.solver") else { return }
        let active = selection.a1, sheet = self.sheet
        requestChange { [weak self] in
            guard let self else { return }
            self.lane.submit { [weak self] in
                guard let self, self.acceptsInput, self.sheet == sheet else { return }
                let read = await self.readOnShownSheet("data.solver", [:])
                var model = SheetTools.SolverModel(json: (read.result as? [String: Any])?["model"]) ?? SheetTools.SolverModel()
                if model.objective.isEmpty { model.objective = active }
                self.tools.solver = SheetsSolverRequest(model: model)
            }
        }
    }

    func closeSolver() { tools.solver = nil }

    /// A Solver command from the form: its refusals show in the form.
    private func runSolver(_ id: String, _ params: [String: Any], sheetOps: Bool = false, then: @escaping @MainActor ([String: Any]?) -> Void) {
        guard tools.solver != nil, acceptsInput else { return }
        tools.solver?.busy = true
        tools.solver?.problem = nil
        tools.solver?.note = nil
        let task = enqueueEdit([Self.step(id, params)], prelude: toolsPrelude(), sheetOps: sheetOps, alert: false) { [weak self] outcome in
            guard let self else { return }
            self.tools.solver?.busy = false
            switch outcome {
            case .done(let result): then(result)
            case .failed(let error):
                if error.code == "engine", SheetTools.refusal(error.reason) == .replace {
                    self.tools.replace = SheetsToolReplace(command: id, params: params, sheetOps: sheetOps, then: then)
                } else {
                    self.tools.solver?.problem = error.code == "engine" ? SheetTools.message(.other, engine: error.message) : Self.message(for: error)
                }
            case .skipped: break
            }
        }
        if task == nil { tools.solver?.busy = false }
    }

    /// Solve: the solution's values go into the variable cells (one undo step) and the model is kept on the sheet.
    func solve(_ model: SheetTools.SolverModel) {
        tools.solver?.model = model
        tools.solver?.outcome = nil
        runSolver("data.solver", model.params) { [weak self] result in
            self?.tools.solver?.outcome = SheetTools.SolverOutcome(result)
        }
    }

    /// Save Model: the sheet's model down a column from `cell`.
    func saveSolverModel(to cell: String) {
        runSolver("data.solverSaveModel", ["to": cell.trimmingCharacters(in: .whitespaces)]) { [weak self] result in
            guard let self, let range = result?["range"] as? String else { return }
            // "Replace the data?" answered after the form closed: nothing to note.
            self.tools.solver?.note = String(format: AppLocalized("Model saved to %@."), SheetTools.local(range))
        }
    }

    /// Load Model: the model saved at `cell` becomes the sheet's and fills the form.
    func loadSolverModel(from cell: String) {
        runSolver("data.solverLoadModel", ["from": cell.trimmingCharacters(in: .whitespaces)]) { [weak self] result in
            guard let self, let model = SheetTools.SolverModel(json: result?["model"]) else { return }
            self.tools.solver?.model = model
            self.tools.solver?.outcome = nil
            self.tools.solver?.note = AppLocalized("Model loaded.")
        }
    }

    /// Reset: the sheet's model goes; the form empties.
    func resetSolver() {
        runSolver("data.solverReset", [:]) { [weak self] _ in
            self?.tools.solver?.model = SheetTools.SolverModel()
            self?.tools.solver?.outcome = nil
        }
    }

    /// Answer Report: a new sheet with the last solve's report, shown once the form has gone.
    func solverReport() {
        runSolver("data.solverReport", ["reports": ["answer"]], sheetOps: true) { [weak self] result in
            guard let self, let name = (result?["sheets"] as? [Any])?.first as? String else { return }
            self.tools.solver = nil
            self.show(sheetNamed: name)
        }
    }

    // MARK: PivotTables: Show Details

    /// Whether the active cell is in a PivotTable's report (Show Details needs a value cell of one).
    var canShowPivotDetails: Bool { pivotAtSelection != nil && commands.isEnabled("pivot.showDetails") && acceptsInput }

    /// Show Details: the source records behind the active value cell, on a new sheet, which then shows.
    func showPivotDetails() {
        guard pivotAtSelection != nil else { return }
        runTool("pivot.showDetails", SheetPivots.showDetails(cell: selection), sheetOps: true) { [weak self] result in
            guard let self, let name = result?["sheet"] as? String else { return }
            self.show(sheetNamed: name)
        }
    }

    /// The panel's Allow Show Details.
    func setPivotShowDetails(_ on: Bool) {
        guard let name = pivotPanel?.pivot.name else { return }
        runPivot("pivot.options", SheetPivots.options(name, enableShowDetails: on))
    }
}
