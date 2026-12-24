import Foundation

/// The Analyze tools (GridCraft v0.20.0; editing-commands.md "Analysis, auditing, outlines and Solver"):
/// the commands they send, what their answers hold, and how a refusal's `reason` is shown (never the
/// English message). No UIKit (unit tests). Android: SheetTools.kt.
enum SheetTools {
    // MARK: Refusals

    /// What the editors do about a refusal, by its `reason`.
    enum Refusal: Equatable {
        /// `would_overwrite`: ask "Replace the data?", then send the command again with `overwrite: true`.
        case replace
        case noNumbers, noList, noCells, noValueCell, detailsOff
        /// Any other refusal: the engine's message.
        case other
    }

    static func refusal(_ reason: String?) -> Refusal {
        switch reason {
        case "would_overwrite": .replace
        case "no_numbers": .noNumbers
        case "no_list": .noList
        case "no_cells": .noCells
        case "no_value_cell": .noValueCell
        case "details_off": .detailsOff
        default: .other
        }
    }

    /// The words for a refusal; `engine` is the engine's own message, shown only for `other`.
    static func message(_ refusal: Refusal, engine: String) -> String {
        switch refusal {
        case .replace: AppLocalized("The cells there already hold data.")
        case .noNumbers: AppLocalized("There are no numbers to total in the selection.")
        case .noList: AppLocalized("This cell has no list to pick from.")
        case .noCells: AppLocalized("No cells found.")
        case .noValueCell: AppLocalized("Select a value in the PivotTable first.")
        case .detailsOff: AppLocalized("Show Details is turned off for this PivotTable.")
        case .other: engine.isEmpty ? AppLocalized("Senko couldn't make that change.") : engine
        }
    }

    /// The same command, allowed to write over data.
    static func replacing(_ params: [String: Any]) -> [String: Any] {
        var next = params
        next["overwrite"] = true
        return next
    }

    // MARK: Quick Analysis › Totals

    enum Total: String, CaseIterable, Hashable, Identifiable, Sendable {
        case sum, average, count, min, max, percentTotal, runningTotal

        var id: String { rawValue }

        var title: String {
            switch self {
            case .sum: AppLocalized("Sum")
            case .average: AppLocalized("Average")
            case .count: AppLocalized("Count")
            case .min: AppLocalized("Min")
            case .max: AppLocalized("Max (summary function)")
            case .percentTotal: AppLocalized("% of Total")
            case .runningTotal: AppLocalized("Running Total")
            }
        }

        var symbol: String {
            switch self {
            case .sum: "sum"
            case .average: "divide"
            case .count: "number"
            case .min: "arrow.down.to.line"
            case .max: "arrow.up.to.line"
            case .percentTotal: "percent"
            case .runningTotal: "chart.line.uptrend.xyaxis"
            }
        }
    }

    /// Where the totals go: `columns` totals each column (a row under the data), `rows` each row (a column beside it).
    enum Direction: String, CaseIterable, Hashable, Identifiable, Sendable {
        case columns, rows

        var id: String { rawValue }

        var title: String {
            switch self {
            case .columns: AppLocalized("Each Column")
            case .rows: AppLocalized("Each Row")
            }
        }
    }

    static func total(range: String, _ function: Total, _ direction: Direction) -> [String: Any] {
        ["range": range, "function": function.rawValue, "direction": direction.rawValue]
    }

    // MARK: Auditing

    /// One arrow of a trace on the shown sheet: from the cells a formula reads to the cell that reads them.
    struct Arrow: Hashable, Sendable {
        enum Kind: String, Hashable, Sendable { case precedent, dependent, error }
        var from: SheetRange
        var to: SheetCell
        var kind: Kind
    }

    /// What a trace found: the arrows on the shown sheet, and how many ends are on other sheets.
    struct Trace: Hashable, Sendable {
        var sheet: Int
        var cell: SheetCell
        var arrows: [Arrow]
        var elsewhere = 0
        /// Trace Error: the error's text and the cell it starts in (nil on another sheet, or for no error).
        var error: String?
        var source: SheetCell?

        var isEmpty: Bool { arrows.isEmpty && elsewhere == 0 }
    }

    /// The most arrows a grid draws (a formula over a whole column has few ranges; a hub cell can have thousands of dependents).
    static let maxArrows = 200

    /// `Sheet1!$B$2:$C$3`, `B2`: the range, without its sheet and `$`.
    static func range(_ text: String?) -> SheetRange? {
        guard let text else { return nil }
        let local = text.split(separator: "!").last.map(String.init) ?? text
        return SheetRange(a1: local.replacingOccurrences(of: "$", with: ""))
    }

    static func cell(_ text: String?) -> SheetCell? {
        range(text).map { SheetCell(row: $0.row, col: $0.col) }
    }

    /// `formulas.tracePrecedents`' result (`[{sheet, range}]`) as arrows into `cell`.
    static func precedents(_ result: Any?, of cell: SheetCell, sheet: Int, sheetName: String) -> Trace {
        var trace = Trace(sheet: sheet, cell: cell, arrows: [])
        for entry in (result as? [Any]) ?? [] {
            guard let o = entry as? [String: Any], let from = range(o["range"] as? String) else { continue }
            if (o["sheet"] as? String ?? sheetName) == sheetName {
                if trace.arrows.count < maxArrows { trace.arrows.append(Arrow(from: from, to: cell, kind: .precedent)) }
            } else {
                trace.elsewhere += 1
            }
        }
        return trace
    }

    /// `formulas.traceDependents`' result (`[{sheet, cell}]`) as arrows out of `cell`.
    static func dependents(_ result: Any?, of cell: SheetCell, sheet: Int, sheetName: String) -> Trace {
        var trace = Trace(sheet: sheet, cell: cell, arrows: [])
        let from = SheetRange(row: cell.row, col: cell.col, rows: 1, cols: 1)
        for entry in (result as? [Any]) ?? [] {
            guard let o = entry as? [String: Any], let to = Self.cell(o["cell"] as? String) else { continue }
            if (o["sheet"] as? String ?? sheetName) == sheetName {
                if trace.arrows.count < maxArrows { trace.arrows.append(Arrow(from: from, to: to, kind: .dependent)) }
            } else {
                trace.elsewhere += 1
            }
        }
        return trace
    }

    /// `formulas.traceError`'s result: the arrows back to where the error starts.
    static func errorTrace(_ result: [String: Any]?, of cell: SheetCell, sheet: Int, sheetName: String) -> Trace {
        var trace = Trace(sheet: sheet, cell: cell, arrows: [])
        trace.error = result?["error"] as? String
        if let source = result?["source"] as? [String: Any], (source["sheet"] as? String ?? sheetName) == sheetName {
            trace.source = Self.cell(source["cell"] as? String)
        }
        for entry in (result?["arrows"] as? [Any]) ?? [] {
            guard let o = entry as? [String: Any], let from = o["from"] as? [String: Any], let to = o["to"] as? [String: Any],
                  let range = range(from["range"] as? String), let end = Self.cell(to["cell"] as? String) else { continue }
            if (from["sheet"] as? String ?? sheetName) == sheetName, (to["sheet"] as? String ?? sheetName) == sheetName {
                let kind: Arrow.Kind = o["kind"] as? String == "error" ? .error : .precedent
                if trace.arrows.count < maxArrows { trace.arrows.append(Arrow(from: range, to: end, kind: kind)) }
            } else {
                trace.elsewhere += 1
            }
        }
        return trace
    }

    /// `formulas.selectPrecedents`' and `selectDependents`' `selection` (`"B2,E1:E2"`): its areas, in order.
    static func areas(_ result: [String: Any]?) -> [SheetRange] {
        ((result?["selection"] as? String) ?? "").split(separator: ",").compactMap { range(String($0)) }
    }

    /// The smallest rectangle holding every area (the editors select one rectangle).
    static func bounds(_ areas: [SheetRange]) -> SheetRange? {
        guard var result = areas.first else { return nil }
        for area in areas.dropFirst() {
            let top = min(result.row, area.row), left = min(result.col, area.col)
            let bottom = max(result.row + result.rows, area.row + area.rows), right = max(result.col + result.cols, area.col + area.cols)
            result = SheetRange(row: top, col: left, rows: bottom - top, cols: right - left)
        }
        return result
    }

    // MARK: Pick from List

    /// `data.validationList`'s result.
    static func listItems(_ result: [String: Any]?) -> (items: [String], truncated: Bool) {
        ((result?["items"] as? [Any])?.compactMap { $0 as? String } ?? [], result?["truncated"] as? Bool ?? false)
    }

    // MARK: Outlines

    enum Axis: String, CaseIterable, Hashable, Identifiable, Sendable {
        case rows, cols

        var id: String { rawValue }

        var title: String {
            switch self {
            case .rows: AppLocalized("Rows")
            case .cols: AppLocalized("Columns")
            }
        }
    }

    /// The level buttons of an axis: 1 to the deepest level plus one (which shows everything); none without groups.
    static func levels(_ deepest: Int) -> [Int] {
        deepest > 0 ? Array(1...min(8, deepest + 1)) : []
    }

    /// `{rows: "2:5"}` or `{cols: "B:D"}`: the selection's lines on `axis`.
    static func lines(_ selection: SheetSelection, _ axis: Axis) -> [String: Any] {
        axis == .rows ? ["rows": selection.rowsA1] : ["cols": selection.columnsA1]
    }

    // MARK: Move

    /// Where a dragged block lands: `source` moved by the drag from `grab` to `cell`, kept on the sheet.
    static func moveTarget(source: SheetRange, grab: SheetCell, to cell: SheetCell) -> SheetRange {
        let row = min(max(0, source.row + cell.row - grab.row), SheetLimits.rows - source.rows)
        let col = min(max(0, source.col + cell.col - grab.col), SheetLimits.cols - source.cols)
        return SheetRange(row: row, col: col, rows: source.rows, cols: source.cols)
    }

    static func move(range: SheetRange, to cell: SheetCell) -> [String: Any] {
        ["range": SheetSelection.a1(range), "to": cell.a1]
    }

    /// The destination typed in Move Cells: one cell (`D5`, `$D$5`); the first cell of a range.
    static func destination(_ text: String) -> SheetCell? {
        cell(text.trimmingCharacters(in: .whitespaces).uppercased())
    }

    // MARK: Solver

    struct SolverModel: Equatable, Sendable {
        enum Goal: String, CaseIterable, Hashable, Identifiable, Sendable {
            case max, min, value

            var id: String { rawValue }

            var title: String {
                switch self {
                case .max: AppLocalized("Max (summary function)")
                case .min: AppLocalized("Min")
                case .value: AppLocalized("Value Of")
                }
            }
        }

        enum Method: String, CaseIterable, Hashable, Identifiable, Sendable {
            case grg, simplex, evolutionary

            var id: String { rawValue }

            var title: String {
                switch self {
                case .grg: AppLocalized("GRG Nonlinear")
                case .simplex: AppLocalized("Simplex LP")
                case .evolutionary: AppLocalized("Evolutionary")
                }
            }
        }

        var objective = ""
        var goal = Goal.max
        var value = ""
        var variables = ""
        /// One constraint per entry (`B5 <= 10`, `B2 int`).
        var constraints: [String] = []
        var method = Method.grg

        /// The model GridCraft keeps on the sheet (`data.solver {}`, `data.solverLoadModel`); nil without one.
        init?(json: Any?) {
            guard let o = json as? [String: Any], let objective = o["objective"] as? String else { return nil }
            self.objective = SheetTools.local(objective)
            goal = (o["goal"] as? String).flatMap(Goal.init(rawValue:)) ?? .max
            if let number = o["value"] as? NSNumber, goal == .value { value = number.stringValue }
            variables = (o["variables"] as? String).map(SheetTools.local) ?? ""
            constraints = (o["constraints"] as? [Any])?.compactMap { $0 as? String } ?? []
            method = (o["method"] as? String).flatMap(Method.init(rawValue:)) ?? .grg
        }

        init() {}

        /// Ready to solve: an objective and variable cells (and a number for Value Of).
        var isComplete: Bool {
            !trimmed(objective).isEmpty && !trimmed(variables).isEmpty && (goal != .value || Double(trimmed(value)) != nil)
        }

        var params: [String: Any] {
            var p: [String: Any] = ["objective": trimmed(objective), "goal": goal.rawValue, "variables": trimmed(variables),
                                    "constraints": constraints.map(trimmed).filter { !$0.isEmpty }, "method": method.rawValue]
            if goal == .value, let number = Double(trimmed(value)) { p["value"] = number }
            return p
        }

        private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces) }
    }

    /// `Sheet1!$A$3` as the form shows it: `A3` (the model is the shown sheet's).
    static func local(_ reference: String) -> String {
        (reference.split(separator: "!").last.map(String.init) ?? reference).replacingOccurrences(of: "$", with: "")
    }

    /// How a solve ended.
    struct SolverOutcome: Equatable, Sendable {
        var status: String
        var objective: Double?
        var changed: Bool
        var model: SolverModel?

        init(_ result: [String: Any]?) {
            status = result?["status"] as? String ?? ""
            objective = (result?["objective"] as? NSNumber)?.doubleValue
            changed = result?["changed"] as? Bool ?? false
            model = SolverModel(json: result?["model"])
        }

        /// A solution was found (its values are in the cells).
        var solved: Bool { ["optimal", "converged", "cannotImprove"].contains(status) }

        var message: String {
            switch status {
            case "optimal": AppLocalized("Solver found a solution. All constraints are satisfied.")
            case "converged": AppLocalized("Solver converged on a solution. All constraints are satisfied.")
            case "cannotImprove": AppLocalized("Solver can’t improve the current solution. All constraints are satisfied.")
            case "iterationLimit": AppLocalized("Solver stopped at its limit before it found a solution.")
            case "infeasible": AppLocalized("Solver couldn’t find a solution that satisfies the constraints.")
            case "unbounded": AppLocalized("The objective has no limit with these constraints.")
            case "notLinear": AppLocalized("This model isn’t linear. Try GRG Nonlinear.")
            default: AppLocalized("Solver finished.")
            }
        }
    }
}
