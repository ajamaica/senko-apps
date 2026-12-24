package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import org.json.JSONArray
import org.json.JSONObject

/**
 * The Analyze tools (GridCraft v0.20.0; editing-commands.md "Analysis, auditing, outlines and Solver"): the commands
 * they send, what their answers hold, and what a refusal's `reason` means to the screen (never the English message).
 * No Android types (JVM tests). iOS mirror: SheetsTools.swift.
 */
object SheetTools {
    // Refusals

    /** What the editors do about a refusal, by its `reason`. */
    enum class Refusal {
        /** `would_overwrite`: ask "Replace the data?", then send the command again with `overwrite: true`. */
        REPLACE,
        NO_NUMBERS, NO_LIST, NO_CELLS, NO_VALUE_CELL, DETAILS_OFF,

        /** Any other refusal: the engine's message. */
        OTHER,
    }

    fun refusal(reason: String?): Refusal = when (reason) {
        "would_overwrite" -> Refusal.REPLACE
        "no_numbers" -> Refusal.NO_NUMBERS
        "no_list" -> Refusal.NO_LIST
        "no_cells" -> Refusal.NO_CELLS
        "no_value_cell" -> Refusal.NO_VALUE_CELL
        "details_off" -> Refusal.DETAILS_OFF
        else -> Refusal.OTHER
    }

    /** The same command, allowed to write over data. */
    fun replacing(params: JSONObject): JSONObject = JSONObject(params.toString()).put("overwrite", true)

    // Quick Analysis › Totals

    enum class Total(val id: String) {
        SUM("sum"), AVERAGE("average"), COUNT("count"), MIN("min"), MAX("max"), PERCENT_TOTAL("percentTotal"), RUNNING_TOTAL("runningTotal"),
    }

    /** Where the totals go: COLUMNS totals each column (a row under the data), ROWS each row (a column beside it). */
    enum class Direction(val id: String) { COLUMNS("columns"), ROWS("rows") }

    fun total(range: String, function: Total, direction: Direction): JSONObject =
        JSONObject().put("range", range).put("function", function.id).put("direction", direction.id)

    // Auditing

    /** One arrow of a trace on the shown sheet: from the cells a formula reads to the cell that reads them. */
    data class Arrow(val from: SheetRange, val toRow: Int, val toCol: Int, val kind: Kind) {
        enum class Kind { PRECEDENT, DEPENDENT, ERROR }
    }

    /**
     * What a trace found: the [arrows] on the shown sheet and how many ends are on other sheets ([elsewhere]). Trace
     * Error: the error's text and the cell it starts in ([source], null on another sheet or for no error).
     */
    data class Trace(
        val sheet: Int,
        val row: Int,
        val col: Int,
        val arrows: List<Arrow>,
        val elsewhere: Int = 0,
        val error: String? = null,
        val source: Pair<Int, Int>? = null,
    ) {
        val isEmpty: Boolean get() = arrows.isEmpty() && elsewhere == 0
    }

    /** The most arrows a grid draws (a hub cell can have thousands of dependents). */
    const val MAX_ARROWS = 200

    /** `Sheet1!$B$2:$C$3`, `B2`: the range, without its sheet and `$`. */
    fun range(text: String?): SheetRange? =
        text?.takeIf { it.isNotEmpty() }?.substringAfterLast('!')?.replace("$", "")?.let(SheetRange::fromA1)

    private fun JSONObject.text(key: String): String? = if (has(key) && !isNull(key)) optString(key) else null

    /** `formulas.tracePrecedents`' result (`[{sheet, range}]`) as arrows into the cell. */
    fun precedents(result: Any?, row: Int, col: Int, sheet: Int, sheetName: String): Trace {
        val arrows = ArrayList<Arrow>()
        var elsewhere = 0
        val list = result as? JSONArray
        for (i in 0 until (list?.length() ?: 0)) {
            val o = list?.optJSONObject(i) ?: continue
            val from = range(o.text("range")) ?: continue
            if ((o.text("sheet") ?: sheetName) == sheetName) {
                if (arrows.size < MAX_ARROWS) arrows += Arrow(from, row, col, Arrow.Kind.PRECEDENT)
            } else {
                elsewhere++
            }
        }
        return Trace(sheet, row, col, arrows, elsewhere)
    }

    /** `formulas.traceDependents`' result (`[{sheet, cell}]`) as arrows out of the cell. */
    fun dependents(result: Any?, row: Int, col: Int, sheet: Int, sheetName: String): Trace {
        val arrows = ArrayList<Arrow>()
        var elsewhere = 0
        val from = SheetRange(row, col, 1, 1)
        val list = result as? JSONArray
        for (i in 0 until (list?.length() ?: 0)) {
            val o = list?.optJSONObject(i) ?: continue
            val to = range(o.text("cell")) ?: continue
            if ((o.text("sheet") ?: sheetName) == sheetName) {
                if (arrows.size < MAX_ARROWS) arrows += Arrow(from, to.row, to.col, Arrow.Kind.DEPENDENT)
            } else {
                elsewhere++
            }
        }
        return Trace(sheet, row, col, arrows, elsewhere)
    }

    /** `formulas.traceError`'s result: the arrows back to where the error starts. */
    fun errorTrace(result: JSONObject?, row: Int, col: Int, sheet: Int, sheetName: String): Trace {
        val arrows = ArrayList<Arrow>()
        var elsewhere = 0
        val source = result?.optJSONObject("source")?.takeIf { (it.text("sheet") ?: sheetName) == sheetName }
            ?.let { range(it.text("cell")) }?.let { it.row to it.col }
        val list = result?.optJSONArray("arrows")
        for (i in 0 until (list?.length() ?: 0)) {
            val o = list?.optJSONObject(i) ?: continue
            val from = o.optJSONObject("from") ?: continue
            val to = o.optJSONObject("to") ?: continue
            val block = range(from.text("range")) ?: continue
            val end = range(to.text("cell")) ?: continue
            if ((from.text("sheet") ?: sheetName) == sheetName && (to.text("sheet") ?: sheetName) == sheetName) {
                val kind = if (o.optString("kind") == "error") Arrow.Kind.ERROR else Arrow.Kind.PRECEDENT
                if (arrows.size < MAX_ARROWS) arrows += Arrow(block, end.row, end.col, kind)
            } else {
                elsewhere++
            }
        }
        return Trace(sheet, row, col, arrows, elsewhere, result?.text("error"), source)
    }

    /** `formulas.selectPrecedents`' and `selectDependents`' `selection` (`"B2,E1:E2"`): its areas, in order. */
    fun areas(result: JSONObject?): List<SheetRange> =
        result?.text("selection").orEmpty().split(',').mapNotNull { range(it.trim()) }

    // Pick from List

    /** `data.validationList`'s result: the entries, and whether the list was cut short. */
    fun listItems(result: JSONObject?): Pair<List<String>, Boolean> {
        val items = result?.optJSONArray("items")
        return List(items?.length() ?: 0) { items?.optString(it).orEmpty() } to (result?.optBoolean("truncated") ?: false)
    }

    // Outlines

    enum class Axis(val id: String) { ROWS("rows"), COLS("cols") }

    /** The level buttons of an axis: 1 to the deepest level plus one (which shows everything); none without groups. */
    fun levels(deepest: Int): List<Int> = if (deepest > 0) (1..minOf(8, deepest + 1)).toList() else emptyList()

    /** `{rows: "2:5"}` or `{cols: "B:D"}`: the selection's lines on [axis]. */
    fun lines(selection: SheetSelection, axis: Axis): JSONObject =
        if (axis == Axis.ROWS) JSONObject().put("rows", selection.rowsSpec) else JSONObject().put("cols", selection.colsSpec)

    // Move

    /** Where a dragged block lands: [source] moved by the drag from the grabbed cell to the cell under the finger, kept on the sheet. */
    fun moveTarget(source: SheetRange, grabRow: Int, grabCol: Int, row: Int, col: Int): SheetRange {
        val r = (source.row + row - grabRow).coerceIn(0, SheetAxis.MAX_ROWS - source.rows)
        val c = (source.col + col - grabCol).coerceIn(0, SheetAxis.MAX_COLS - source.cols)
        return SheetRange(r, c, source.rows, source.cols)
    }

    /** Whether ([row], [col]) is one of [range]'s cells (a move drag starts on the block). */
    fun holds(range: SheetRange, row: Int, col: Int): Boolean =
        row >= range.row && row < range.row + range.rows && col >= range.col && col < range.col + range.cols

    fun move(range: SheetRange, row: Int, col: Int): JSONObject =
        JSONObject().put("range", SheetSelection.a1(range)).put("to", cellName(row, col))

    /** The destination typed in Move Cells: one cell (`D5`, `$D$5`); the first cell of a range. */
    fun destination(text: String): Pair<Int, Int>? = range(text.trim().uppercase())?.let { it.row to it.col }

    // Solver

    enum class Goal(val id: String) { MAX("max"), MIN("min"), VALUE("value") }

    enum class Method(val id: String) { GRG("grg"), SIMPLEX("simplex"), EVOLUTIONARY("evolutionary") }

    /** `Sheet1!$A$3` as the form shows it: `A3` (the model is the shown sheet's). */
    fun local(reference: String): String = reference.substringAfterLast('!').replace("$", "")

    /** The Solver form: one constraint per entry (`B5 <= 10`, `B2 int`). */
    data class SolverModel(
        val objective: String = "",
        val goal: Goal = Goal.MAX,
        val value: String = "",
        val variables: String = "",
        val constraints: List<String> = emptyList(),
        val method: Method = Method.GRG,
    ) {
        /** Ready to solve: an objective and variable cells (and a number for Value Of). */
        val isComplete: Boolean
            get() = objective.isNotBlank() && variables.isNotBlank() && (goal != Goal.VALUE || value.trim().toDoubleOrNull() != null)

        val params: JSONObject
            get() = JSONObject().put("objective", objective.trim()).put("goal", goal.id).put("variables", variables.trim())
                .put("constraints", JSONArray(constraints.map { it.trim() }.filter { it.isNotEmpty() })).put("method", method.id)
                .apply { if (goal == Goal.VALUE) value.trim().toDoubleOrNull()?.let { put("value", it) } }

        companion object {
            /** The model GridCraft keeps on the sheet (`data.solver {}`, `data.solverLoadModel`); null without one. */
            fun parse(json: Any?): SolverModel? {
                val o = json as? JSONObject ?: return null
                val objective = o.optString("objective").takeIf { it.isNotEmpty() } ?: return null
                val goal = Goal.entries.firstOrNull { it.id == o.optString("goal") } ?: Goal.MAX
                val list = o.optJSONArray("constraints")
                return SolverModel(
                    objective = local(objective),
                    goal = goal,
                    value = if (goal == Goal.VALUE) number(o.optDouble("value", 0.0)) else "",
                    variables = local(o.optString("variables")),
                    constraints = List(list?.length() ?: 0) { list?.optString(it).orEmpty() },
                    method = Method.entries.firstOrNull { it.id == o.optString("method") } ?: Method.GRG,
                )
            }

            private fun number(value: Double): String = if (value == Math.rint(value) && Math.abs(value) < 1e15) value.toLong().toString() else value.toString()
        }
    }

    /** How a solve ended. */
    data class SolverOutcome(val status: String, val objective: Double?, val changed: Boolean) {
        /** A solution was found (its values are in the cells). */
        val solved: Boolean get() = status in setOf("optimal", "converged", "cannotImprove")

        companion object {
            fun parse(result: JSONObject?): SolverOutcome = SolverOutcome(
                status = result?.optString("status").orEmpty(),
                objective = result?.takeIf { it.has("objective") && !it.isNull("objective") }?.optDouble("objective"),
                changed = result?.optBoolean("changed") ?: false,
            )
        }
    }
}
