package com.usesenko.app.office.sheets.ask

import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import org.json.JSONArray
import org.json.JSONObject

/**
 * Ask Senko's tool, its argument building and the command list ([SheetsEditorHost] uses them), and the old card's prompt
 * and first-message texts, which src/shared/sheets/agent-prompts.json pins on both platforms (iOS keeps them too). The old
 * card (SheetsAskModel) went when Sheets moved to the chat panel (Task 10).
 */
object SheetsAsk {
    const val TOOL_NAME = "senko_sheets"

    /** "Sheets" set to Not Allowed: Ask never edits (iOS's text, final review C1). */
    const val NOT_ALLOWED = "Sheets is set to Not Allowed in Settings › Permissions, so Senko can't edit it."

    /** The tool call's `senko-sheets` arguments for [file] (iOS `SheetsAsk.arguments`); null for an action it doesn't offer. */
    fun arguments(args: JSONObject, file: String): List<String>? {
        val action = args.opt("action") as? String ?: return null
        if (action !in listOf("outline", "read", "edit")) return null
        val list = mutableListOf(action, file)
        if (action == "read") {
            (args.opt("sheet") as? String)?.takeIf { it.isNotEmpty() }?.let { list += listOf("--sheet", it) }
            (args.opt("range") as? String)?.takeIf { it.isNotEmpty() }?.let { list += listOf("--range", it) }
            if (args.opt("formulas") == true) list += "--formulas"
        }
        if (action == "edit") {
            when (val commands = args.opt("commands")) {
                is String -> list += listOf("--commands", commands)
                is JSONArray -> list += listOf("--commands", commands.toString())
            }
        }
        return list
    }

    fun error(code: String, message: String): String = JSONObject().put("code", code).put("message", message).toString()

    /**
     * The editing commands Ask may send, one or two per line (the same lines `senko-sheets --help` lists), each line
     * ending in a newline. [SYSTEM_PROMPT] and SheetsEditorHost's prompt section both carry them. iOS: `SheetsAsk.commandList`.
     */
    val COMMAND_LIST = """
          cell.set {cell, input, sheet?}        input: "12.5", "=SUM(A1:A9)" or text
          edit.paste {at, text}                 text: rows split by newlines, cells by tabs
          edit.fillDown|fillRight {range}  edit.autoFill {source, target}  edit.fillSeries {range, step?}
          edit.clearContents|clearFormats|clearAll {range}
          home.insertRows|deleteRows {rows: "2:3"}  home.insertColumns|deleteColumns {cols: "B:C"}
          home.hideRows|unhideRows {rows: "2:3"}  home.hideColumns|unhideColumns {cols: "B:C"}
          home.insertSheet {name?}  sheet.rename {sheet, name}  home.deleteSheet {sheet}
          sheet.move {sheet, to, copy?}  sheet.hide|unhide|activate {sheet}  sheet.tabColor {sheet?, color}
          home.numberFormat {range, format: "Number", "Currency", "Percentage", "Short Date" or "Text"}
          home.numberFormat {range, code: "0.00"}  home.percent {range}
          home.bold|italic|underline|strikethrough {range, on?}  home.fontSize {range, size}
          home.fontName {range, name}  home.fontColor|fillColor {range, color: "#RRGGBB"}
          home.borders {range, preset: "all", "outside" or "none", style?}
          home.alignLeft|alignCenter|alignRight|alignTop|alignMiddle|alignBottom {range}
          home.increaseIndent|decreaseIndent {range}
          home.wrapText {range, on?}  home.mergeCenter|mergeCells|mergeAcross|unmergeCells {range}
          home.formatAsTable {range, name?, style?}  table.style {table, style}  table.totalRow {table, on?}
          home.conditionalFormat {range, type, operator?, value?, preset?}  home.clearRules {range?|sheet}
          insert.chart {range, type?, subtype?, title?, at?, width?, height?}
          chart.set {chart, type?, title?, legend?, dataLabels?}  chart.switchRowColumn|delete {chart}
          view.freezeTopRow|freezeFirstColumn|freezePanes|unfreezePanes {}
          data.sortAscending|sortDescending {range, column?}  data.sort {range, header?, keys}
          data.filter {range}  data.clearFilter {}  data.validation {range, type, ...}
          formulas.defineName {name, refersTo, scope?}  formulas.deleteName {name, scope?}
          review.newComment|newNote {cell, text, author?}  (replaces the cell's comment or note)
          insert.link {cell, target: "https://...", "mailto:..." or "Sheet2!A1", text?, remove?}
          home.rowHeight {rows, height}  home.columnWidth {cols, width}  (sizes in points times 4/3)
          home.autofitRowHeight {rows}  home.autofitColumnWidth {cols}
          selection.set {range}  cell.get {cell}  selection.stats {}  history.list {}
          data.validate {cell, input}  review.workbookStatistics {}
    """.trimIndent().prependIndent("  ") + "\n"

    val SYSTEM_PROMPT = """
        You are Senko, helping inside the Sheets editor. The user is looking at a spreadsheet and asks about it or asks for a
        change. Answer briefly in plain text, in the user's language. Use the $TOOL_NAME tool on this spreadsheet only:
        - outline: its sheets, used ranges, tables and names.
        - read: cells as a Markdown table (sheet, range, formulas true to see formulas). Reads are capped; read the next range when told.
        - edit: commands, a JSON array of GridCraft editing commands {"id","params"} with explicit ranges, such as
          [{"id":"cell.set","params":{"cell":"D2","input":"=SUM(B2:C2)"}}] or [{"id":"home.bold","params":{"range":"A1:D1"}}].
          The batch is applied all or nothing as one undo step, and the user sees it at once with Undo.
        Editing commands (1 to 256 in a batch; ranges are A1, "B2" or "A1:C9"; sheet is a name or 0-based index). Only these
        ids are accepted:
    """.trimIndent() + "\n" + COMMAND_LIST + """
        Type numbers and dates in inputs as en-US (1234.5, 3/15/2023), even when a read shows them in another format. For many
        cells use one edit.paste. PivotTables can't be made or changed here, and copy, cut, undo and redo belong to
        the user: say so instead of trying.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Prefer formulas over typed results. When you change the sheet, say in one or two sentences
        what you changed. Don't paste the whole sheet back.
    """.trimIndent()

    val TOOL = AgentToolDefinition(
        name = TOOL_NAME,
        description = "Read or edit the spreadsheet open in this editor. action is outline, read or edit.",
        parameters = linkedMapOf(
            "action" to AgentToolParam("string", "outline, read or edit", listOf("outline", "read", "edit")),
            "sheet" to AgentToolParam("string", "read: the sheet's name (default: the sheet shown)"),
            "range" to AgentToolParam("string", "read: an A1 range such as A1:H50 (default: the used range)"),
            "formulas" to AgentToolParam("boolean", "read: include formulas"),
            "commands" to AgentToolParam("string", "edit: a JSON array of {\"id\",\"params\"} GridCraft commands"),
        ),
        required = listOf("action"),
    )

    /**
     * The first message's parts, filled in this order: [FILE], [SHEET] (when there is a sheet), [SELECTION] or [ACTIVE_CELL],
     * then [SELECTION_READ], [USED_RANGE_READ], [EMPTY] or [READ_FAILED], then [REQUEST]. src/shared/sheets/agent-prompts.json
     * holds the same texts (both platforms test against it).
     */
    const val FILE = "Spreadsheet: {file}\n"
    const val SHEET = "Sheet: {sheet}\n"
    const val SELECTION = "Selection: {selection}\n"
    const val ACTIVE_CELL = "Active cell: {cell} (nothing else selected)\n"
    const val SELECTION_READ = "\nThe selection:\n{read}\n"
    const val USED_RANGE_READ = "\nThe sheet's used range ({used}):\n{read}\n"
    const val EMPTY = "\nThe sheet is empty.\n"
    const val READ_FAILED = "\nSenko couldn't read these cells.\n"
    const val REQUEST = "\nRequest: {request}"
}
