package com.usesenko.app.office.sheets

import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.office.sheets.core.SheetInfo
import com.usesenko.app.office.sheets.core.SheetRange
import org.json.JSONArray
import org.json.JSONObject

/**
 * `SS_COMMANDS`: which GridCraft commands the workbook offers now, by id. A command missing from the answer
 * is disabled, as is everything before the first answer. Read after every action (editing-commands.md).
 */
class SheetCommands(private val enabled: Map<String, Boolean>) {
    fun enabled(id: String): Boolean = enabled[id] == true

    companion object {
        val NONE = SheetCommands(emptyMap())

        /** `SS_COMMANDS`' array of `{"id", "enabled", …}`. A malformed entry is skipped. */
        fun parse(json: String): SheetCommands {
            val array = JSONArray(json)
            val out = HashMap<String, Boolean>(array.length())
            for (i in 0 until array.length()) {
                val o = array.optJSONObject(i) ?: continue
                val id = o.optString("id").takeIf { it.isNotEmpty() } ?: continue
                out[id] = o.optBoolean("enabled", false)
            }
            return SheetCommands(out)
        }
    }
}

/** The actions of the grid's context menu (and of a cell's TalkBack actions), each bound to a command id. */
enum class SheetAction(val command: String?, @StringRes val label: Int, val tag: String, val changes: Boolean = true) {
    CUT("edit.cut", R.string.sheets_menu_cut, "cut"),
    COPY("edit.copy", R.string.sheets_menu_copy, "copy", changes = false),
    PASTE("edit.paste", R.string.sheets_menu_paste, "paste"),
    PASTE_VALUES("edit.pasteSpecial", R.string.sheets_menu_paste_values, "pastevalues"),
    FILL("edit.autoFill", R.string.sheets_menu_fill, "fill"),
    FILL_DOWN("edit.fillDown", R.string.sheets_menu_fill_down, "filldown"),
    FILL_RIGHT("edit.fillRight", R.string.sheets_menu_fill_right, "fillright"),

    /** R5: Fill › Series… opens the Series dialog (`edit.fillSeries`). */
    FILL_SERIES("edit.fillSeries", R.string.sheets_menu_fill_series, "fillseries"),
    CLEAR("edit.clearContents", R.string.sheets_menu_clear, "clear"),

    /** A cell range: a small choice of entire rows or entire columns (GridCraft has no shift-cells command). */
    INSERT_CHOICE(null, R.string.sheets_menu_insert, "insert"),
    DELETE_CHOICE(null, R.string.sheets_menu_delete, "delete"),
    INSERT_ROWS("home.insertRows", R.string.sheets_menu_insert_rows, "insertrows"),
    INSERT_COLUMNS("home.insertColumns", R.string.sheets_menu_insert_columns, "insertcolumns"),
    DELETE_ROWS("home.deleteRows", R.string.sheets_menu_delete_rows, "deleterows"),
    DELETE_COLUMNS("home.deleteColumns", R.string.sheets_menu_delete_columns, "deletecolumns"),
    SORT_ASCENDING("data.sortAscending", R.string.sheets_menu_sort_ascending, "sortascending"),
    SORT_DESCENDING("data.sortDescending", R.string.sheets_menu_sort_descending, "sortdescending"),
    FILTER("data.filter", R.string.sheets_menu_filter, "filter"),

    /** R5 wave 2: Insert › Chart (a type picker, then `insert.chart` on the selection). */
    INSERT_CHART("insert.chart", R.string.sheets_insert_chart, "insertchart"),

    /** R5 wave 2: Insert › PivotTable (`insert.pivotTable` from the selection, on a new sheet). */
    INSERT_PIVOT("insert.pivotTable", R.string.sheets_insert_pivot, "insertpivot"),

    /** R5 wave 2: the PivotTable field panel, on a cell of a PivotTable's report. */
    PIVOT_FIELDS(null, R.string.sheets_pivot_fields, "pivotfields", changes = false),

    /** Phones (R3 Part 2): opens the format sheet; each format in it is its own command. */
    FORMAT(null, R.string.sheets_menu_format, "format"),

    /** R4: opens Ask Senko on the selection; the agent's edits then arrive through the editor. */
    ASK(null, R.string.sheets_ask, "ask", changes = false),
}

/** Which context-menu items show for a selection, and which of them are enabled. No Android types. */
object SheetMenu {
    data class Item(val action: SheetAction, val enabled: Boolean)

    /**
     * The menu for [selection]: Cut, Copy, Paste, Paste Values (only while GridCraft holds a copy), Fill, Fill Down
     * and Fill Right (for more than one row or column), Series…, Clear Contents, Insert and Delete (as rows for whole rows,
     * columns for whole columns, a choice for cells), Sort and Filter. An item is enabled when its command is in
     * [commands] and enabled; content-changing items need an [editable] file; Paste needs text on the system
     * clipboard ([canPaste]).
     */
    fun items(
        selection: SheetSelection, commands: SheetCommands, editable: Boolean, format: Boolean = false, canPaste: Boolean = true,
        ask: Boolean = false, pivot: Boolean = false,
        /** Ask Senko's item: enabled while Senko holds the sheet too (the user's edits wait, the panel doesn't). */
        askEnabled: Boolean = editable,
    ): List<Item> {
        fun item(action: SheetAction) = Item(action, enabled(action, commands, editable) && (action != SheetAction.PASTE || canPaste))
        val out = ArrayList<Item>()
        out += item(SheetAction.CUT)
        out += item(SheetAction.COPY)
        out += item(SheetAction.PASTE)
        if (commands.enabled("edit.pasteSpecial")) out += item(SheetAction.PASTE_VALUES)
        out += item(SheetAction.FILL)
        if (selection.range.rows > 1 && selection.kind != SheetSelection.Kind.ROWS) out += item(SheetAction.FILL_DOWN)
        if (selection.range.cols > 1 && selection.kind != SheetSelection.Kind.COLUMNS) out += item(SheetAction.FILL_RIGHT)
        out += item(SheetAction.FILL_SERIES)
        out += item(SheetAction.CLEAR)
        when (selection.kind) {
            SheetSelection.Kind.ROWS -> { out += item(SheetAction.INSERT_ROWS); out += item(SheetAction.DELETE_ROWS) }
            SheetSelection.Kind.COLUMNS -> { out += item(SheetAction.INSERT_COLUMNS); out += item(SheetAction.DELETE_COLUMNS) }
            SheetSelection.Kind.CELLS -> { out += item(SheetAction.INSERT_CHOICE); out += item(SheetAction.DELETE_CHOICE) }
            SheetSelection.Kind.ALL -> {}
        }
        out += item(SheetAction.SORT_ASCENDING)
        out += item(SheetAction.SORT_DESCENDING)
        out += item(SheetAction.FILTER)
        // R5 wave 2: Insert Chart and Insert PivotTable from the selection; on a PivotTable's report, its fields.
        out += item(SheetAction.INSERT_CHART)
        out += item(SheetAction.INSERT_PIVOT)
        if (pivot) out += Item(SheetAction.PIVOT_FIELDS, true)
        // Ask Senko about the selection (R4), on an editable file.
        if (ask) out += Item(SheetAction.ASK, askEnabled)
        // Phones: Format… (wide windows have the ribbon).
        if (format) out += item(SheetAction.FORMAT)
        return out
    }

    /** The choice an Insert or Delete item opens on a cell range. */
    fun choices(action: SheetAction, commands: SheetCommands, editable: Boolean): List<Item> = when (action) {
        SheetAction.INSERT_CHOICE -> listOf(SheetAction.INSERT_ROWS, SheetAction.INSERT_COLUMNS)
        SheetAction.DELETE_CHOICE -> listOf(SheetAction.DELETE_ROWS, SheetAction.DELETE_COLUMNS)
        else -> emptyList()
    }.map { Item(it, enabled(it, commands, editable)) }

    fun enabled(action: SheetAction, commands: SheetCommands, editable: Boolean): Boolean {
        if (action.changes && !editable) return false
        return when (action) {
            SheetAction.INSERT_CHOICE -> commands.enabled("home.insertRows") || commands.enabled("home.insertColumns")
            SheetAction.DELETE_CHOICE -> commands.enabled("home.deleteRows") || commands.enabled("home.deleteColumns")
            SheetAction.FORMAT, SheetAction.ASK, SheetAction.PIVOT_FIELDS -> true
            else -> action.command?.let(commands::enabled) == true
        }
    }
}

/** What Copy puts on the system clipboard, and what Paste sends (editing-commands.md, Clipboard). */
object SheetClipboard {
    /** One clipboard item with two representations: plain [text] and, when GridCraft gave one, [html]. */
    data class Clip(val text: String, val html: String?)

    /** `edit.copy` / `edit.cut`'s result: `{"range", "text", "html"?}`. Null without text. */
    fun fromCopy(result: JSONObject?): Clip? {
        val text = result?.takeIf { it.has("text") && !it.isNull("text") }?.optString("text") ?: return null
        val html = result.takeIf { it.has("html") && !it.isNull("html") }?.optString("html")?.takeIf { it.isNotEmpty() }
        return Clip(text, html)
    }

    /** `edit.paste`'s params: the active cell, and the system clipboard's text and HTML when it holds them. */
    fun pasteParams(at: String, clip: Clip?): JSONObject = JSONObject().apply {
        put("at", at)
        clip?.text?.let { put("text", it) }
        clip?.html?.let { put("html", it) }
    }

    /**
     * The range a paste filled, to select it: `{"pasted": "D1:E2"}` (GridCraft's own copy) or `{"rows", "cols"}`
     * (text) from the cell at [row], [col]. Null when the answer says neither.
     */
    fun pasted(result: JSONObject?, row: Int, col: Int): SheetRange? {
        if (result == null) return null
        result.optString("pasted").takeIf { it.isNotEmpty() }?.let { a1 -> return SheetRange.fromA1(a1) }
        val rows = result.optInt("rows", 0)
        val cols = result.optInt("cols", 0)
        if (rows <= 0 || cols <= 0) return null
        return SheetRange(row, col, minOf(rows, SheetAxis.MAX_ROWS - row), minOf(cols, SheetAxis.MAX_COLS - col))
    }
}

/** The sheet tabs' menus: what each offers on a workbook, by GridCraft's rules and a CSV's one sheet. */
object SheetTabRules {
    data class TabMenu(
        val rename: Boolean,
        val duplicate: Boolean,
        val moveLeft: Boolean,
        val moveRight: Boolean,
        val hide: Boolean,
        val delete: Boolean,
        /** A hidden sheet shown as a tab offers only Unhide (GridCraft won't delete it while one sheet is visible). */
        val unhide: Boolean,
        /** "A CSV file holds one sheet.": Duplicate is off for that reason. */
        val csvNote: Boolean,
    )

    fun visible(sheets: List<SheetInfo>): List<Int> = sheets.indices.filter { sheets[it].visibility == SheetInfo.Visibility.VISIBLE }

    /** Sheets the + menu can unhide (very hidden ones never show). */
    fun hidden(sheets: List<SheetInfo>): List<Int> = sheets.indices.filter { sheets[it].visibility == SheetInfo.Visibility.HIDDEN }

    fun menu(sheets: List<SheetInfo>, index: Int, csv: Boolean, editable: Boolean): TabMenu {
        val info = sheets.getOrNull(index)
        if (info == null || !editable) return TabMenu(false, false, false, false, false, false, false, csv)
        if (info.visibility != SheetInfo.Visibility.VISIBLE) {
            return TabMenu(false, false, false, false, false, false, unhide = !csv, csvNote = csv)
        }
        val lastVisible = visible(sheets).size <= 1
        return TabMenu(
            rename = true,
            duplicate = !csv,
            moveLeft = moveTarget(sheets, index, -1) != null,
            moveRight = moveTarget(sheets, index, 1) != null,
            hide = !lastVisible,
            delete = !lastVisible,
            unhide = false,
            csvNote = csv,
        )
    }

    /** Whether + can add a sheet: never on a CSV, whose save writes only the active sheet. */
    fun canAdd(csv: Boolean, editable: Boolean): Boolean = editable && !csv

    fun canUnhide(csv: Boolean, editable: Boolean): Boolean = editable && !csv

    /**
     * `sheet.move`'s `to` for a step left or right ([direction] -1 or 1): the index of the next visible tab that
     * way. GridCraft removes the sheet, then inserts it at `to`, so it lands exactly where that tab was.
     */
    fun moveTarget(sheets: List<SheetInfo>, index: Int, direction: Int): Int? {
        var i = index + direction
        while (i in sheets.indices) {
            if (sheets[i].visibility == SheetInfo.Visibility.VISIBLE) return i
            i += direction
        }
        return null
    }

    /** The visible sheet to show after [removed] went away (deleted or hidden), from the list before: its neighbour. */
    fun neighbour(before: List<SheetInfo>, removed: Int, after: List<SheetInfo>): Int {
        val name = (removed + 1 until before.size).map { before[it] }.firstOrNull { it.visibility == SheetInfo.Visibility.VISIBLE }?.name
            ?: (removed - 1 downTo 0).map { before[it] }.firstOrNull { it.visibility == SheetInfo.Visibility.VISIBLE }?.name
        return after.indexOfFirst { it.name == name }.takeIf { it >= 0 }
            ?: after.indexOfFirst { it.visibility == SheetInfo.Visibility.VISIBLE }.coerceAtLeast(0)
    }
}

/** Sheet-name refusals: GridCraft's `reason` codes (editing-commands.md, Sheets) as short sentences. */
object SheetNames {
    /** The sentence for [reason], or null for a reason this build doesn't know (show the engine's message). */
    @StringRes
    fun message(reason: String?): Int? = when (reason) {
        "empty" -> R.string.sheets_name_empty
        "too_long" -> R.string.sheets_name_too_long
        "invalid_char" -> R.string.sheets_name_invalid_char
        "apostrophe" -> R.string.sheets_name_apostrophe
        "reserved" -> R.string.sheets_name_reserved
        "duplicate" -> R.string.sheets_name_duplicate
        else -> null
    }
}
