package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetInfo
import com.usesenko.app.office.sheets.core.SheetLayout
import com.usesenko.app.office.sheets.core.SheetList
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.CompletableDeferred
import org.json.JSONArray
import org.json.JSONObject

/**
 * A workbook for the Sheets model's JVM tests: typed inputs on the first sheet, sheet tabs, undo and redo, a
 * GridCraft-like clipboard, `SS_COMMANDS`, and GridCraft's revision rule (`stale` for any command at an old
 * revision). It can hold a `cell.set` in flight. Sheet names are checked as Senko's engine does for `/` and
 * duplicates (with their `reason`), enough for the model's refusal path.
 */
class FakeSheetsSession : SheetsSession {
    var cells = HashMap<String, String>()
    var revision = 1L
    val undo = ArrayDeque<Pair<HashMap<String, String>, List<SheetInfo>>>()
    val redo = ArrayDeque<Pair<HashMap<String, String>, List<SheetInfo>>>()
    val log = mutableListOf<String>()
    var stale = 0
    var hold: CompletableDeferred<Unit>? = null
    var failSave = false
    var undoError: String? = null
    var closed = false
    override var openWarnings: List<SheetWarning> = emptyList()
    var tabs = listOf(info("Sheet1"))

    /** Sets the tabs by name, all visible. */
    var sheetNames: List<String>
        get() = tabs.map { it.name }
        set(value) { tabs = value.map(::info) }

    /** GridCraft's active sheet. */
    var active = 0

    /** What GridCraft's clipboard holds (after a copy or cut), as text. */
    var clipboard: String? = null

    /** Every `cell.set` applied, as `sheet!cell=input`. */
    val sets = mutableListOf<String>()

    /** The format of every save. */
    val formats = mutableListOf<String>()

    /** Every command's params, by id, in order. */
    val params = mutableListOf<Pair<String, JSONObject>>()

    /** R5 wave 2: what `pivot.list` and `pivot.fields` answer, and commands to refuse once with a `reason`. */
    var pivotList = JSONArray()
    var pivotFieldList = JSONArray()
    val refuseNext = HashMap<String, String>()

    /** What an Analyze tool's command answers, by id (a JSONObject or JSONArray). */
    val toolAnswers = HashMap<String, Any>()
    var chartIds = 0L

    /** Whether showing another sheet counts as a change of the workbook (the revision goes up); the real engine's rule is by content. */
    var activateBumpsRevision = true

    /** `SS_CHART_RENDER` requests, and the display list it answers. */
    val chartRequests = mutableListOf<JSONObject>()

    /** Called as each chart is rendered (a test watches what the screen shows meanwhile). */
    var onChartRender: (() -> Unit)? = null

    override suspend fun chartRender(request: String): String {
        onChartRender?.invoke()
        check()
        val r = JSONObject(request)
        chartRequests += r
        return JSONObject().put("sheet", r.optInt("sheet")).put("chart", r.getLong("chart")).put("kind", "columnClustered")
            .put("width", r.getDouble("width")).put("height", r.getDouble("height")).put("appearance", r.optString("appearance"))
            .put("items", JSONArray().put(JSONObject().put("type", "clip").put("x", 0).put("y", 0).put("w", r.getDouble("width")).put("h", r.getDouble("height"))))
            .put("truncated", false).put("capped", JSONArray()).toString()
    }

    /** The charts `SS_LAYOUT` lists (R5 wave 2). */
    var chartList = JSONArray()

    /** Commands to leave out of `SS_COMMANDS`. */
    var missing = emptySet<String>()

    /** The used range `SS_LAYOUT` reports. */
    var used: SheetRange? = null

    /** Each cell's GridCraft style as `cell.get` answers it (R3 Part 2): bold, and the number format. */
    val bold = HashSet<String>()
    val numberFormats = HashMap<String, String>()

    /** A Custom code GridCraft refuses, and (R5 wave 2) the refusal's `reason`. */
    var refusedCode: String? = null
    var refusedReason: String? = null

    /** Holds every format command in flight until completed (a slow engine). */
    var formatHold: CompletableDeferred<Unit>? = null

    /** Failures to inject: `sheet.activate`, `SS_COMMANDS`, `SS_INSPECT`'s sheet list. */
    var failActivate = false
    var failCommands = false
    var failSheets = false
    var failSelection = false

    private fun check() {
        if (closed) throw SheetsEngine.BridgeException(SheetsEngine.HANDLE, "", "closed")
    }

    private fun snapshot() {
        undo.addLast(HashMap(cells) to tabs)
        redo.clear()
    }

    private fun sheetIndex(p: JSONObject): Int = p.opt("sheet").let { v ->
        when (v) {
            is Int -> v
            is String -> tabs.indexOfFirst { it.name == v }
            else -> active
        }
    }

    override suspend fun run(json: String, revision: Long): SheetsEngine.Output {
        check()
        val o = JSONObject(json)
        val id = o.getString("id")
        val p = o.getJSONObject("params")
        if (revision != this.revision) {
            stale++
            throw SheetsEngine.BridgeException(SheetsEngine.STALE, "stale", "stale revision $revision")
        }
        log += "$id@$revision" + (p.optString("cell").takeIf { it.isNotEmpty() }?.let { " $it" } ?: "")
        params += id to p
        val result: Any = when (id) {
            "cell.set" -> {
                hold?.await()
                sets += "${p.optInt("sheet")}!${p.getString("cell")}=${p.getString("input")}"
                snapshot()
                val input = p.getString("input")
                if (input.isEmpty()) cells.remove(p.getString("cell")) else cells[p.getString("cell")] = input
                this.revision++
                JSONObject.NULL
            }
            // R5 wave 2: PivotTables and charts, enough for the model's flows.
            "pivot.list" -> JSONArray(pivotList.toString())
            "pivot.fields" -> JSONObject().put("fields", JSONArray(pivotFieldList.toString()))
            "insert.chartRecommendations" -> JSONArray().put(JSONObject().put("type", "column").put("subtype", "clustered").put("label", "Clustered Column"))
            "insert.chart", "chart.set", "chart.delete", "chart.move", "insert.pivotTable", "pivot.addField", "pivot.removeField",
            "pivot.moveField", "pivot.valueSettings", "pivot.refresh", "pivot.changeSource", "pivot.delete",
            -> {
                refuseNext[id]?.let { reason ->
                    if (!p.optBoolean("replace", false) || reason != "would_overwrite") {
                        refuseNext.remove(id)
                        throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "refused: $reason", reason)
                    }
                }
                snapshot()
                this.revision++
                when (id) {
                    "insert.chart" -> JSONObject().put("chart", ++chartIds)
                    "insert.pivotTable" -> {
                        tabs = listOf(info("Sheet2")) + tabs
                        active = 0
                        JSONObject().put("name", "PivotTable1").put("sheet", "Sheet2").put("range", "A3:B5")
                    }
                    else -> JSONObject()
                }
            }
            "sheet.read" -> {
                // Raw values, row by row, as GridCraft's sheet.read (numbers as numbers, empty as null).
                val r = SheetRange.fromA1(p.getString("range"))!!
                val rows = JSONArray()
                for (row in r.row until r.row + r.rows) {
                    val line = JSONArray()
                    for (col in r.col until r.col + r.cols) line.put(cells[cellName(row, col)]?.let { it.toDoubleOrNull() ?: it } ?: JSONObject.NULL)
                    rows.put(line)
                }
                JSONObject().put("range", p.getString("range")).put("values", rows)
            }
            "cell.get" -> {
                val cell = p.getString("cell")
                val value: Any = cells[cell]?.let { it.toDoubleOrNull() ?: it } ?: JSONObject.NULL
                val style = JSONObject()
                    .put("font", JSONObject().put("name", "Calibri").put("size", 11.0).put("bold", cell in bold).put("underline", "None"))
                    .put("align", JSONObject().put("h", "General").put("v", "Bottom").put("wrap", false))
                    .put("num_fmt", numberFormats[cell] ?: "General")
                JSONObject().put("input", cells[cell] ?: JSONObject.NULL).put("value", value).put("style", style).put("merge", JSONObject.NULL)
            }
            "selection.set" -> if (failSelection) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "selection check") else JSONObject().put("active", p.optString("active")).put("selection", p.optString("range"))
            "sheet.activate" -> {
                if (failActivate) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "activate check")
                val i = sheetIndex(p)
                // The active sheet is view state, but the workbook object changes, so the revision goes up.
                if (i != active) {
                    active = i
                    if (activateBumpsRevision) this.revision++
                }
                JSONObject().put("sheet", i).put("name", tabs[i].name)
            }
            "edit.copy", "edit.cut" -> {
                val range = SheetRange.fromA1(p.getString("range"))!!
                val text = buildString {
                    for (r in range.row until range.row + range.rows) {
                        append((range.col until range.col + range.cols).joinToString("\t") { c -> cells[cellName(r, c)].orEmpty() })
                        append('\n')
                    }
                }
                clipboard = text
                JSONObject().put("range", p.getString("range")).put("text", text).apply { if (p.optBoolean("html")) put("html", "<table>$text</table>") }
            }
            "edit.clearClipboard" -> { clipboard = null; JSONObject.NULL }
            "edit.paste" -> {
                val at = SheetRange.fromA1(p.getString("at"))!!
                val text = p.optString("text").takeIf { p.has("text") } ?: clipboard
                    ?: throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "Nothing to paste.")
                snapshot()
                val lines = text.trimEnd('\n').split('\n')
                lines.forEachIndexed { dr, line ->
                    line.split('\t').forEachIndexed { dc, value -> if (value.isNotEmpty()) cells[cellName(at.row + dr, at.col + dc)] = value }
                }
                this.revision++
                JSONObject().put("rows", lines.size).put("cols", lines.maxOf { it.split('\t').size })
            }
            "edit.undo" -> {
                if (undo.isEmpty()) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "Nothing to undo")
                undoError?.let { throw SheetsEngine.BridgeException(SheetsEngine.LIMIT, it, "The undo is too large") }
                redo.addLast(cells to tabs)
                val (c, t) = undo.removeLast()
                cells = c
                tabs = t
                this.revision++
                JSONObject().put("undone", "Enter Cell")
            }
            "edit.redo" -> {
                if (redo.isEmpty()) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "Nothing to redo")
                undo.addLast(cells to tabs)
                val (c, t) = redo.removeLast()
                cells = c
                tabs = t
                this.revision++
                JSONObject().put("redone", "Enter Cell")
            }
            "history.list" -> JSONObject().put("undo", JSONArray(List(undo.size) { "Enter Cell" })).put("redo", JSONArray(List(redo.size) { "Enter Cell" }))
            "home.insertSheet" -> {
                snapshot()
                val at = p.optInt("before", active + 1).coerceIn(0, tabs.size)
                val name = (1..99).map { "Sheet$it" }.first { n -> tabs.none { it.name.equals(n, true) } }
                tabs = tabs.toMutableList().apply { add(at, info(name)) }
                active = at
                this.revision++
                JSONObject().put("index", at).put("name", name)
            }
            "sheet.rename" -> {
                val name = p.getString("name")
                val reason = when {
                    name.isEmpty() -> "empty"
                    name.any { it in "[]:*?/\\" } -> "invalid_char"
                    tabs.any { it.name.equals(name, true) } -> "duplicate"
                    else -> null
                }
                if (reason != null) throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "The name breaks the rule $reason.", reason)
                snapshot()
                val i = sheetIndex(p)
                tabs = tabs.toMutableList().apply { set(i, tabs[i].copy(name = name)) }
                this.revision++
                JSONObject.NULL
            }
            "sheet.move" -> {
                snapshot()
                val i = sheetIndex(p)
                val to = p.getInt("to")
                val list = tabs.toMutableList()
                if (p.optBoolean("copy")) {
                    list.add(to.coerceAtMost(list.size), tabs[i].copy(name = "${tabs[i].name} (2)"))
                } else {
                    val moved = list.removeAt(i)
                    list.add(to.coerceAtMost(list.size), moved)
                }
                tabs = list
                active = to.coerceAtMost(list.size - 1)
                this.revision++
                JSONObject.NULL
            }
            "sheet.hide", "sheet.unhide" -> {
                snapshot()
                val i = sheetIndex(p)
                val visibility = if (id == "sheet.hide") SheetInfo.Visibility.HIDDEN else SheetInfo.Visibility.VISIBLE
                tabs = tabs.toMutableList().apply { set(i, tabs[i].copy(visibility = visibility)) }
                this.revision++
                JSONObject.NULL
            }
            "home.deleteSheet" -> {
                if (tabs.count { it.visibility == SheetInfo.Visibility.VISIBLE } <= 1) {
                    throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "A workbook must contain at least one visible worksheet.")
                }
                snapshot()
                tabs = tabs.toMutableList().apply { removeAt(sheetIndex(p)) }
                active = active.coerceAtMost(tabs.size - 1)
                this.revision++
                JSONObject.NULL
            }
            "edit.clearContents", "view.gridlines", "edit.fillDown", "edit.fillRight", "edit.autoFill", "edit.fillSeries", "edit.pasteSpecial",
            "home.insertRows", "home.insertColumns", "home.deleteRows", "home.deleteColumns",
            "data.sortAscending", "data.sortDescending", "data.filter",
            -> {
                if (id == "edit.pasteSpecial" && clipboard == null) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "Nothing to paste.")
                snapshot()
                if (id == "edit.clearContents") {
                    val r = SheetRange.fromA1(p.getString("range"))!!
                    cells.keys.filter { k -> SheetRange.fromA1(k)!!.let { it.row in r.row until r.row + r.rows && it.col in r.col until r.col + r.cols } }.forEach { cells.remove(it) }
                }
                this.revision++
                if (id == "data.filter") JSONObject().put("filter", true) else JSONObject.NULL
            }
            in FORMAT_COMMANDS -> {
                formatHold?.await()
                if (id == "home.numberFormat" && refusedCode != null && p.optString("code") == refusedCode) {
                    throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "Invalid number format.", refusedReason)
                }
                snapshot()
                val range = p.optString("range").takeIf { it.isNotEmpty() }?.let { SheetRange.fromA1(it) }
                fun each(block: (String) -> Unit) {
                    val r = range ?: return
                    // Only the first rows of a whole column: enough for the tests, never a million.
                    for (row in r.row until minOf(r.row + r.rows, 50)) for (col in r.col until minOf(r.col + r.cols, 30)) block(cellName(row, col))
                }
                when (id) {
                    "home.bold" -> each { if (p.getBoolean("on")) bold += it else bold -= it }
                    "home.numberFormat" -> each { numberFormats[it] = p.optString("code").ifEmpty { NAMED_FORMATS.getValue(p.getString("format")) } }
                    "home.mergeCells" -> each { if (it != cellName(range!!.row, range.col)) cells.remove(it) }
                }
                this.revision++
                if (p.has("on")) JSONObject().put("on", p.getBoolean("on")) else JSONObject.NULL
            }
            // The Analyze tools (GridCraft v0.20.0): reads answer [toolAnswers] and leave the revision; the rest change the workbook.
            "formulas.tracePrecedents", "formulas.traceDependents", "formulas.traceError", "formulas.selectPrecedents",
            "formulas.selectDependents", "formulas.removeArrows", "data.validationList",
            -> {
                refuseNext.remove(id)?.let { throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "refused: $it", it) }
                toolAnswers[id]?.let { JSONObject(JSONObject().put("v", it).toString()).get("v") } ?: JSONObject.NULL
            }
            "analysis.addTotal", "formulas.convertToNumber", "range.move", "data.group", "data.ungroup", "data.hideDetail", "data.showDetail",
            "data.showLevels", "data.outlineSettings", "data.solver", "data.solverSaveModel", "data.solverLoadModel", "data.solverReset",
            "data.solverReport", "chart.setValuesRange", "pivot.showDetails", "pivot.options",
            -> {
                refuseNext[id]?.let { reason ->
                    if (!p.optBoolean("overwrite", false) || reason != "would_overwrite") {
                        refuseNext.remove(id)
                        throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "refused: $reason", reason)
                    }
                    refuseNext.remove(id)
                }
                val answer = toolAnswers[id]?.let { JSONObject(JSONObject().put("v", it).toString()).get("v") } ?: JSONObject()
                // `data.solver {}` only reads the sheet's model.
                if (id != "data.solver" || p.length() > 0) {
                    snapshot()
                    (answer as? JSONObject)?.let { a ->
                        val made = a.optJSONArray("sheets")?.optString(0)?.takeIf { it.isNotEmpty() } ?: a.optString("sheet").takeIf { id == "pivot.showDetails" && it.isNotEmpty() }
                        made?.let { name -> tabs = tabs.toMutableList().apply { add(active, info(name)) } }
                    }
                    this.revision++
                }
                answer
            }
            else -> error("unexpected $id")
        }
        val answer = JSONObject().put("result", result).put("revision", this.revision)
        return SheetsEngine.Output(answer.toString().toByteArray(), this.revision)
    }

    override suspend fun viewport(request: SheetViewport.Request): SheetViewport {
        check()
        log += "viewport"
        val shown = cells.mapNotNull { (name, input) ->
            val r = SheetRange.fromA1(name) ?: return@mapNotNull null
            if (r.row !in request.row until request.row + request.rows || r.col !in request.col until request.col + request.cols) return@mapNotNull null
            SheetViewport.Cell(r.row, r.col, input, if (input.toDoubleOrNull() != null) SheetViewport.Kind.NUMBER else SheetViewport.Kind.TEXT, false, null, null, null)
        }
        return SheetViewport(0, "Sheet1", shown, emptyList(), emptyList(), emptyList(), emptyList(), null)
    }

    override suspend fun layout(sheet: Int): SheetLayout {
        check()
        return SheetLayout(sheet, tabs.getOrNull(sheet)?.name ?: "Sheet1", 15.0, 48.0, "Calibri", 11.0, used, null, true, 100, false, emptyList(), emptyList(), false,
            com.usesenko.app.office.sheets.charts.SheetChart.list(chartList))
    }

    override suspend fun sheets(): SheetList {
        if (failSheets) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "inspect check")
        return SheetList(tabs, active)
    }

    override suspend fun commands(): String {
        check()
        if (failCommands) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "commands check")
        val enabled = mapOf(
            "edit.undo" to undo.isNotEmpty(),
            "edit.redo" to redo.isNotEmpty(),
            "edit.pasteSpecial" to (clipboard != null),
        )
        val array = JSONArray()
        for (id in ALL_COMMANDS) if (id !in missing) array.put(JSONObject().put("id", id).put("enabled", enabled[id] ?: true))
        return array.toString()
    }

    override suspend fun revision() = revision
    override suspend fun setLocale(json: String) {
        if (failLocale) throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "bad locale")
    }

    /** The warnings a save reports (the open's and its own); a failing SS_SET_LOCALE. */
    var saveWarnings: List<SheetWarning> = emptyList()
    var failLocale = false

    /** Holds every save until completed (an autosave in flight). */
    var saveHold: CompletableDeferred<Unit>? = null

    /** Holds the next prepared edit until completed (an agent edit in the lane). */
    var prepareHold: CompletableDeferred<Unit>? = null

    override suspend fun save(format: String): SheetsEngine.Saved {
        check()
        saveHold?.await()
        log += "save"
        formats += format
        if (failSave) throw SheetsEngine.BridgeException(SheetsEngine.LIMIT, "limit", "save check")
        // A PDF (R5's Export as PDF and Print) starts as one does.
        val pdf = format == "pdf" || format.startsWith("{") && JSONObject(format).optString("format") == "pdf"
        val bytes = if (pdf) "%PDF-1.7\n% fake ${cells.size} cells\n".toByteArray() else cells.toSortedMap().toString().toByteArray()
        return SheetsEngine.Saved(format, saveWarnings, bytes)
    }

    override fun close() {
        log += "close"
        closed = true
    }

    // R4: SS_AGENT and the prepared edit

    /** Every `SS_AGENT` request, parsed. */
    val agentRequests = mutableListOf<JSONObject>()

    /** The answer to each `SS_AGENT` request (by default: an outline, a Markdown read, an accepted check, a summary). */
    var agentReply: (JSONObject) -> String = { request ->
        when (request.getString("op")) {
            "outline" -> JSONObject().put("name", "book.xlsx").put("open", request.optBoolean("open"))
                .apply { if (request.optBoolean("open")) put("revision", revision) }
                .put("sheets", JSONArray(tabs.map { JSONObject().put("name", it.name) })).toString()
            "read" -> if (request.optString("format") == "grid") {
                JSONObject().put("name", tabs[active].name).put("range", "A1:D5")
                    .put("cells", JSONArray().put(JSONArray().put(cells["A1"] ?: "").put(cells["B1"] ?: ""))).toString()
            } else {
                JSONObject().put("open", request.optBoolean("open")).apply { if (request.optBoolean("open")) put("revision", revision) }.put("markdown", "| | A |\n|---|---|\n| 1 | ${cells["A1"] ?: ""} |").toString()
            }
            "check_edit" -> {
                val blocked = (0 until request.getJSONArray("commands").length())
                    .map { request.getJSONArray("commands").getJSONObject(it).getString("id") }.firstOrNull { it in blockedCommands }
                if (blocked != null) {
                    JSONObject().put("allowed", false).put("code", "blocked").put("message", "Command 1: `$blocked` can't run in Senko.").toString()
                } else {
                    JSONObject().put("allowed", true).put("count", request.getJSONArray("commands").length()).toString()
                }
            }
            "summarize" -> {
                val changed = lastBatchCells.isNotEmpty()
                val reply = JSONObject().put("before", request.getLong("before")).put("revision", revision).put("changed", changed)
                    .put("sheetCount", tabs.size)
                    .put("sheets", JSONArray(if (changed) listOf(JSONObject().put("index", active).put("name", tabs[active].name).put("change", "edited")
                        .put("ranges", JSONArray(lastBatchCells)).put("cells", lastBatchCells.size)) else emptyList()))
                    .put("summary", if (changed) "'${tabs[active].name}': ${lastBatchCells.joinToString(", ")} (${lastBatchCells.size} cells)." else "Nothing changed.")
                if (changed) reply.put("preview", JSONObject().put("sheet", active).put("name", tabs[active].name).put("range", lastBatchCells.first())
                    .put("cells", JSONArray().put(JSONArray().put(cells[lastBatchCells.first()] ?: ""))))
                reply.toString()
            }
            else -> throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "unknown op")
        }
    }

    /** Commands the agent check refuses as `blocked`. */
    var blockedCommands = setOf("file.save", "file.open")

    /** The prepared batch's undo point, while one is pending. */
    private var pending: Pair<HashMap<String, String>, List<SheetInfo>>? = null
    private var lastBatchCells = listOf<String>()
    private var batchSize = 0

    /** What happened to prepared edits: `prepare@rev`, `commit@rev`, `cancel`. */
    val edits = mutableListOf<String>()

    override suspend fun agent(request: String): String {
        check()
        val o = JSONObject(request)
        agentTexts += request
        agentRequests += o
        return agentReply(o)
    }

    /** `SS_EDIT`: the batch as one step, `{"results","revision"}` (headless agent edits). */
    override suspend fun edit(json: String, revision: Long): JSONObject {
        prepareEdit(json, revision)
        edits.removeAt(edits.lastIndex)
        val reply = commitEdit(revision)
        edits.removeAt(edits.lastIndex)
        edits += "edit@$revision"
        return reply
    }

    override suspend fun prepareEdit(json: String, revision: Long): ByteArray {
        check()
        if (pending != null) throw SheetsEngine.BridgeException(SheetsEngine.STALE, "stale", "An edit is waiting to be kept or discarded.")
        if (revision != this.revision) {
            stale++
            throw SheetsEngine.BridgeException(SheetsEngine.STALE, "stale", "The workbook changed (revision $revision is now ${this.revision}). Read it again and retry.")
        }
        prepareHold?.await()
        edits += "prepare@$revision"
        val batch = JSONArray(json)
        pending = HashMap(cells) to tabs
        val touched = mutableListOf<String>()
        for (i in 0 until batch.length()) {
            val c = batch.getJSONObject(i)
            val p = c.getJSONObject("params")
            params += c.getString("id") to p
            when (c.getString("id")) {
                "cell.set" -> {
                    val input = p.getString("input")
                    if (input.isEmpty()) cells.remove(p.getString("cell")) else cells[p.getString("cell")] = input
                    touched += p.getString("cell")
                }
                "sheet.rename" -> tabs = tabs.mapIndexed { i, t -> if (i == p.optInt("sheet")) info(p.getString("name")) else t }
                "engine.fail" -> {
                    val (c0, t0) = pending!!
                    cells = c0
                    tabs = t0
                    pending = null
                    throw SheetsEngine.BridgeException(SheetsEngine.ENGINE, "engine", "`engine.fail` failed, so nothing was changed.")
                }
            }
        }
        lastBatchCells = touched
        batchSize = batch.length()
        return "xlsx:${cells.toSortedMap()}".toByteArray()
    }

    /** The bridge refuses the next commit (no room): the edit stays pending. */
    var refuseCommit = false

    /** Every `SS_AGENT` request's raw text, as sent. */
    val agentTexts = mutableListOf<String>()

    override suspend fun commitEdit(revision: Long): JSONObject {
        check()
        if (refuseCommit) throw SheetsEngine.BridgeException(SheetsEngine.LIMIT, "limit", "The bridge has no room.")
        val before = pending ?: throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "There is no edit to keep.")
        if (revision != this.revision) throw SheetsEngine.BridgeException(SheetsEngine.STALE, "stale", "Keep the edit at the revision it was prepared on.")
        pending = null
        undo.addLast(before)
        redo.clear()
        this.revision++
        edits += "commit@$revision"
        return JSONObject().put("revision", this.revision).put("results", JSONArray(List(batchSize) { JSONObject.NULL }))
    }

    override suspend fun cancelEdit() {
        val before = pending ?: return
        cells = before.first
        tabs = before.second
        pending = null
        edits += "cancel"
    }

    /** Whether an edit is prepared and not yet kept or dropped. */
    val isPending: Boolean get() = pending != null

    /** The ids the commands param checks (editing-commands.md's tables, as `SS_COMMANDS` names them). */
    fun sent(id: String): List<JSONObject> = params.filter { it.first == id }.map { it.second }

    companion object {
        fun info(name: String) = SheetInfo(name, SheetInfo.Visibility.VISIBLE, null, SheetInfo.Kind.WORKSHEET)

        val ALL_COMMANDS = listOf(
            "selection.set", "cell.get", "cell.set", "edit.copy", "edit.cut", "edit.paste", "edit.pasteSpecial",
            "edit.clearClipboard", "edit.fillDown", "edit.fillRight", "edit.autoFill", "edit.fillSeries",
            "home.insertRows", "home.insertColumns", "home.deleteRows", "home.deleteColumns", "edit.clearContents",
            "edit.clearFormats", "edit.clearAll", "home.insertSheet", "sheet.rename", "home.deleteSheet", "sheet.move",
            "sheet.hide", "sheet.unhide", "sheet.activate", "data.sortAscending", "data.sortDescending", "data.sort",
            "data.filter", "data.clearFilter", "edit.undo", "edit.redo", "history.list",
        ) + listOf(
            "home.bold", "home.italic", "home.underline", "home.strikethrough", "home.fontName", "home.fontSize", "home.fontColor",
            "home.fillColor", "home.borders", "home.alignLeft", "home.alignCenter", "home.alignRight", "home.alignTop", "home.alignMiddle",
            "home.alignBottom", "home.wrapText", "home.mergeCells", "home.unmergeCells", "home.numberFormat", "home.rowHeight",
            "home.columnWidth", "home.autofitRowHeight", "home.autofitColumnWidth",
            "insert.chart", "insert.pivotTable", "chart.set", "chart.delete", "chart.move",
        ) + listOf(
            "analysis.addTotal", "formulas.convertToNumber", "formulas.tracePrecedents", "formulas.traceDependents", "formulas.traceError",
            "formulas.selectPrecedents", "formulas.selectDependents", "formulas.removeArrows", "data.validationList", "range.move",
            "data.group", "data.ungroup", "data.hideDetail", "data.showDetail", "data.showLevels", "data.outlineSettings", "data.solver",
            "data.solverSaveModel", "data.solverLoadModel", "data.solverReset", "data.solverReport", "chart.setValuesRange",
            "pivot.showDetails", "pivot.options",
        )

        /** The codes GridCraft's named formats set (editing-commands.md, Number formats). */
        val NAMED_FORMATS = mapOf(
            "General" to "General", "Number" to "0.00", "Percentage" to "0.00%", "Short Date" to "m/d/yyyy",
            "Time" to "[$-F400]h:mm:ss AM/PM", "Text" to "@",
        )

        /** The format commands (R3 Part 2) the fake applies; clearFormats and clearAll too. */
        val FORMAT_COMMANDS = setOf(
            "home.bold", "home.italic", "home.underline", "home.strikethrough", "home.fontName", "home.fontSize", "home.fontColor",
            "home.fillColor", "home.borders", "home.alignLeft", "home.alignCenter", "home.alignRight", "home.alignTop", "home.alignMiddle",
            "home.alignBottom", "home.wrapText", "home.mergeCells", "home.unmergeCells", "home.numberFormat", "home.rowHeight",
            "home.columnWidth", "home.autofitRowHeight", "home.autofitColumnWidth", "edit.clearFormats", "edit.clearAll",
        )
    }
}
