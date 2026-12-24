package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetStyle
import com.usesenko.app.office.sheets.core.SheetViewport
import org.json.JSONObject
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale

/**
 * The active cell's format, as the format sheet and the ribbon show it (R3 Part 2, "Format state"). The toggles,
 * the font, the alignment, wrap and the number format come from GridCraft's own style (`cell.get`'s `style`); the
 * colours come from the viewport, which resolves theme colours. No Android types (JVM tests).
 */
data class SheetCellFormat(
    val bold: Boolean = false,
    val italic: Boolean = false,
    val underline: Boolean = false,
    val strike: Boolean = false,
    /** The font family; null when the cell has none of its own (the workbook's default). */
    val font: String? = null,
    /** Points; null for the default. */
    val size: Double? = null,
    /** `RRGGBB`; null is automatic. */
    val color: String? = null,
    /** `RRGGBB`; null is no fill. */
    val fill: String? = null,
    val horizontal: Horizontal = Horizontal.GENERAL,
    val vertical: Vertical = Vertical.BOTTOM,
    val wrap: Boolean = false,
    /** The number format code ("General" by default). */
    val numberCode: String = "General",
    /** The cell is in a merge. */
    val merged: Boolean = false,
) {
    enum class Horizontal { GENERAL, LEFT, CENTER, RIGHT, OTHER }
    enum class Vertical { TOP, MIDDLE, BOTTOM, OTHER }

    /** This format with the viewport's resolved colours for the cell (null style: none). */
    fun withColors(style: SheetStyle?): SheetCellFormat =
        copy(color = style?.font?.color?.let { hex(it.rgb) }, fill = style?.fill?.let { hex(it.rgb) })

    companion object {
        val DEFAULT = SheetCellFormat()

        fun hex(rgb: Int): String = String.format(Locale.ROOT, "%06X", rgb and 0xFFFFFF)

        /**
         * `cell.get`'s answer (`{style, merge, …}`): GridCraft's Style as serde writes it, `{"font": {"name", "size",
         * "bold", "italic", "underline": "None"|"Single"|…, "strike"}, "align": {"h": "General"|"Left"|…, "v":
         * "Bottom"|…, "wrap"}, "num_fmt": "0.00"}`. [defaultFont] and [defaultSize] (the workbook's) read as null.
         */
        fun of(result: JSONObject?, defaultFont: String?, defaultSize: Double?): SheetCellFormat {
            val style = result?.optJSONObject("style") ?: return DEFAULT.copy(merged = result?.isMerged() == true)
            val font = style.optJSONObject("font")
            val align = style.optJSONObject("align")
            val name = font?.optString("name")?.takeIf { it.isNotEmpty() && it != defaultFont }
            val size = font?.optDouble("size")?.takeIf { !it.isNaN() && it != defaultSize }
            return SheetCellFormat(
                bold = font?.optBoolean("bold") == true,
                italic = font?.optBoolean("italic") == true,
                underline = font?.optString("underline", "None").let { it != null && it != "None" },
                strike = font?.optBoolean("strike") == true,
                font = name,
                size = size,
                horizontal = when (align?.optString("h", "General")) {
                    null, "General" -> Horizontal.GENERAL
                    "Left" -> Horizontal.LEFT
                    "Center" -> Horizontal.CENTER
                    "Right" -> Horizontal.RIGHT
                    else -> Horizontal.OTHER
                },
                vertical = when (align?.optString("v", "Bottom")) {
                    null, "Bottom" -> Vertical.BOTTOM
                    "Top" -> Vertical.TOP
                    "Center" -> Vertical.MIDDLE
                    else -> Vertical.OTHER
                },
                wrap = align?.optBoolean("wrap") == true,
                numberCode = style.optString("num_fmt").takeIf { it.isNotEmpty() } ?: "General",
                merged = result.isMerged(),
            )
        }

        private fun JSONObject.isMerged(): Boolean = has("merge") && !isNull("merge")
    }
}

/** A format change for the selection: the command id and params editing-commands.md gives it. */
data class SheetFormatCommand(val id: String, val params: JSONObject)

/** The format commands (editing-commands.md: Font, Fill and borders, Alignment, Number formats, Rows and columns). */
object SheetFormats {
    enum class Toggle(val command: String) {
        BOLD("home.bold"), ITALIC("home.italic"), UNDERLINE("home.underline"), STRIKE("home.strikethrough"), WRAP("home.wrapText");

        fun isOn(format: SheetCellFormat): Boolean = when (this) {
            BOLD -> format.bold
            ITALIC -> format.italic
            UNDERLINE -> format.underline
            STRIKE -> format.strike
            WRAP -> format.wrap
        }
    }

    enum class Align(val command: String) {
        LEFT("home.alignLeft"), CENTER("home.alignCenter"), RIGHT("home.alignRight"),
        TOP("home.alignTop"), MIDDLE("home.alignMiddle"), BOTTOM("home.alignBottom");

        fun isOn(format: SheetCellFormat): Boolean = when (this) {
            LEFT -> format.horizontal == SheetCellFormat.Horizontal.LEFT
            CENTER -> format.horizontal == SheetCellFormat.Horizontal.CENTER
            RIGHT -> format.horizontal == SheetCellFormat.Horizontal.RIGHT
            TOP -> format.vertical == SheetCellFormat.Vertical.TOP
            MIDDLE -> format.vertical == SheetCellFormat.Vertical.MIDDLE
            BOTTOM -> format.vertical == SheetCellFormat.Vertical.BOTTOM
        }
    }

    /** The border presets the format sheet offers (`home.borders`' `preset`). */
    enum class Border(val preset: String) { ALL("all"), OUTSIDE("outside"), NONE("none"), BOTTOM("bottom"), TOP("top"), LEFT("left"), RIGHT("right") }

    /** A toggle sets the whole [range] to the opposite of the active cell's state, as Excel does. */
    fun toggle(toggle: Toggle, range: String, format: SheetCellFormat): SheetFormatCommand =
        SheetFormatCommand(toggle.command, JSONObject().put("range", range).put("on", !toggle.isOn(format)))

    fun align(align: Align, range: String) = SheetFormatCommand(align.command, JSONObject().put("range", range))

    fun fontName(range: String, name: String) = SheetFormatCommand("home.fontName", JSONObject().put("range", range).put("name", name))

    fun fontSize(range: String, points: Double) = SheetFormatCommand("home.fontSize", JSONObject().put("range", range).put("size", points))

    /** [rgb] `RRGGBB`, or null for automatic. */
    fun fontColor(range: String, rgb: String?) =
        SheetFormatCommand("home.fontColor", JSONObject().put("range", range).put("color", rgb?.let { "#$it" } ?: "auto"))

    /** [rgb] `RRGGBB`, or null for no fill. */
    fun fillColor(range: String, rgb: String?) =
        SheetFormatCommand("home.fillColor", JSONObject().put("range", range).put("color", rgb?.let { "#$it" } ?: "none"))

    fun borders(range: String, border: Border) = SheetFormatCommand("home.borders", JSONObject().put("range", range).put("preset", border.preset))

    fun merge(range: String) = SheetFormatCommand("home.mergeCells", JSONObject().put("range", range))

    fun unmerge(range: String) = SheetFormatCommand("home.unmergeCells", JSONObject().put("range", range))

    /** GridCraft's size unit is 1/96 inch: the UI's points × 4/3, rounded to hundredths. */
    fun modelUnits(points: Double): Double = Math.round(points * 4.0 / 3.0 * 100.0) / 100.0

    fun rowHeight(rows: String, points: Double) = SheetFormatCommand("home.rowHeight", JSONObject().put("rows", rows).put("height", modelUnits(points)))

    fun columnWidth(cols: String, points: Double) = SheetFormatCommand("home.columnWidth", JSONObject().put("cols", cols).put("width", modelUnits(points)))

    fun autofitRows(rows: String) = SheetFormatCommand("home.autofitRowHeight", JSONObject().put("rows", rows))

    fun autofitColumns(cols: String) = SheetFormatCommand("home.autofitColumnWidth", JSONObject().put("cols", cols))

    /** Row heights and column widths the UI accepts, in points (Excel's limits: 409 pt rows, 255 characters ≈ 1,790 pt columns). */
    val ROW_POINTS = 0.0..409.0
    val COLUMN_POINTS = 0.0..1790.0

    /** A typed size in points ("18", "18.5", "18,5"), or null when it isn't one or is out of [range]. */
    fun parsePoints(text: String, range: ClosedFloatingPointRange<Double>): Double? =
        text.trim().replace(',', '.').toDoubleOrNull()?.takeIf { !it.isNaN() && it in range }

    /** Fill colours for the swatches (Excel's light fills); null is No Fill. Name resources are the screen's. */
    val FILLS: List<String?> = listOf(null, "FFFF00", "FCE4D6", "E2EFDA", "DDEBF7", "EDE7F6", "D9D9D9", "C00000", "4472C4")
}

/**
 * Number formats (editing-commands.md, Number formats; R3 Part 2, "Number formats"): the categories, the params each
 * sends, the device locale's currency and accounting codes (always built
 * here), the code to preview each category with, and the category a code belongs to.
 */
object SheetNumberFormats {
    enum class Category(val tag: String) {
        GENERAL("general"), NUMBER("number"), CURRENCY("currency"), ACCOUNTING("accounting"), PERCENT("percent"),
        DATE("date"), TIME("time"), TEXT("text"), CUSTOM("custom"),
    }

    /** A locale's currency: its [symbol], before ([prefix]) or after the number, with or without a [space], and its [decimals]. */
    data class Money(val symbol: String, val prefix: Boolean, val space: Boolean, val decimals: Int)

    val US_DOLLAR = Money("$", prefix = true, space = false, decimals = 2)

    /** The device locale's currency symbol and its position, from the locale's own currency pattern. */
    fun money(locale: Locale): Money {
        val format = runCatching { NumberFormat.getCurrencyInstance(locale) as? DecimalFormat }.getOrNull() ?: return US_DOLLAR
        val currency = runCatching { Currency.getInstance(locale) }.getOrNull()
        val symbol = currency?.getSymbol(locale) ?: DecimalFormatSymbols.getInstance(locale).currencySymbol
        if (symbol.isBlank() || symbol == "¤") return US_DOLLAR
        val pattern = format.toPattern().substringBefore(';')
        val sign = pattern.indexOf('¤')
        val digit = pattern.indexOfFirst { it == '#' || it == '0' }
        if (sign < 0 || digit < 0) return US_DOLLAR
        val prefix = sign < digit
        val between = if (prefix) pattern.substring(sign + 1, digit) else pattern.substring(pattern.lastIndexOfAny(charArrayOf('#', '0')) + 1, sign)
        val space = between.any { it.isWhitespace() || it == ' ' || it == ' ' }
        val decimals = (currency?.defaultFractionDigits ?: format.maximumFractionDigits).coerceIn(0, 4)
        return Money(symbol, prefix, space, decimals)
    }

    private fun quoted(symbol: String) = "\"" + symbol.replace("\"", "") + "\""

    private fun number(decimals: Int) = if (decimals <= 0) "#,##0" else "#,##0." + "0".repeat(decimals)

    /** Currency: `"$"#,##0.00`, `#,##0.00 "€"`, `"￥"#,##0`. */
    fun currencyCode(money: Money): String {
        val n = number(money.decimals)
        val s = quoted(money.symbol)
        val gap = if (money.space) " " else ""
        return if (money.prefix) "$s$gap$n" else "$n$gap$s"
    }

    /**
     * Accounting, as Excel writes it for the locale: the symbol at the cell's edge before the number
     * (`_("$"* #,##0.00_);_("$"* (#,##0.00);_("$"* "-"??_);_(@_)`), or after it (`_-* #,##0.00 "€"_-;…`).
     */
    fun accountingCode(money: Money): String {
        val n = number(money.decimals)
        val s = quoted(money.symbol)
        val dash = "\"-\"" + "?".repeat(money.decimals)
        return if (money.prefix) {
            "_($s* ${n}_);_($s* ($n);_($s* ${dash}_);_(@_)"
        } else {
            val gap = if (money.space) " " else ""
            "_-* $n$gap${s}_-;-* $n$gap${s}_-;_-* $dash$gap${s}_-;_-@_-"
        }
    }

    /** `home.numberFormat`'s params for [category] on [range]; [custom] is Custom's code, sent as typed. */
    fun params(category: Category, range: String, money: Money, custom: String? = null): JSONObject {
        val p = JSONObject().put("range", range)
        return when (category) {
            Category.GENERAL -> p.put("format", "General")
            Category.NUMBER -> p.put("format", "Number")
            Category.CURRENCY -> p.put("code", currencyCode(money))
            Category.ACCOUNTING -> p.put("code", accountingCode(money))
            Category.PERCENT -> p.put("format", "Percentage")
            Category.DATE -> p.put("format", "Short Date")
            Category.TIME -> p.put("format", "Time")
            Category.TEXT -> p.put("format", "Text")
            Category.CUSTOM -> p.put("code", custom.orEmpty())
        }
    }

    /** The code a category's example is drawn with (`SS_FORMAT`), the same code the command sets; Custom: [current]. */
    fun exampleCode(category: Category, money: Money, current: String): String = when (category) {
        Category.GENERAL -> "General"
        Category.NUMBER -> "0.00"
        Category.CURRENCY -> currencyCode(money)
        Category.ACCOUNTING -> accountingCode(money)
        Category.PERCENT -> "0.00%"
        Category.DATE -> "m/d/yyyy"
        Category.TIME -> "[$-F400]h:mm:ss AM/PM"
        Category.TEXT -> "@"
        Category.CUSTOM -> current
    }

    /**
     * R5 wave 2: a refused Custom code's `reason` (editing-commands.md "Checked codes") as the app's short message;
     * null for a reason this build doesn't know (the engine's words show instead).
     */
    @androidx.annotation.StringRes
    fun refusal(reason: String?): Int? = when (reason) {
        "empty" -> com.usesenko.app.R.string.sheets_code_empty
        "unclosed_quote" -> com.usesenko.app.R.string.sheets_code_unclosed_quote
        "unclosed_bracket" -> com.usesenko.app.R.string.sheets_code_unclosed_bracket
        "bad_escape" -> com.usesenko.app.R.string.sheets_code_bad_escape
        "sections" -> com.usesenko.app.R.string.sheets_code_sections
        "unknown_token" -> com.usesenko.app.R.string.sheets_code_unknown_token
        else -> null
    }

    /**
     * The category a cell's [code] shows as, as Excel files it: the codes this editor sets, then by the shape of the
     * code's first section (the positive numbers), with colours (`[Red]`), padding (`_)`), escapes (`\x`) and
     * repeat fills (`*x`) taken out, so `#,##0.00;[Red]-#,##0.00` is Number and `"€"#,##0.00;[Red]-"€"#,##0.00` is
     * Currency. Anything else is Custom.
     */
    fun category(code: String, money: Money): Category {
        val c = code.trim()
        if (c.isEmpty() || c.equals("General", ignoreCase = true)) return Category.GENERAL
        if (c == "@") return Category.TEXT
        if (c == currencyCode(money)) return Category.CURRENCY
        if (c == accountingCode(money)) return Category.ACCOUNTING
        val first = firstSection(c)
        val hasDigits = first.contains('0') || first.contains('#')
        // Accounting pads the symbol to the cell's edge with a repeat fill (`* `), and starts with `_(` or `_-`.
        if (hasDigits && (c.startsWith("_(") || c.startsWith("_-") || Regex("\\*.").containsMatchIn(first.replace(Regex("\"[^\"]*\""), "")))) {
            return Category.ACCOUNTING
        }
        val symbol = first.contains('"') || first.contains("[$")
        val bare = first.replace(Regex("\"[^\"]*\""), "").replace(Regex("\\[[^\\]]*\\]"), "")
            .replace(Regex("\\\\."), "").replace(Regex("_."), "").replace(Regex("\\*."), "").trim()
        val lower = bare.lowercase()
        return when {
            symbol && hasDigits && lower.matches(Regex("[-(]?[#0,]*0(\\.0+)?\\)?")) -> Category.CURRENCY
            lower.matches(Regex("[-(]?[#0,]*0(\\.0+)?\\)?")) -> Category.NUMBER
            lower.matches(Regex("[#0,]*0(\\.0+)?%")) -> Category.PERCENT
            lower.contains('h') || lower.contains('s') -> Category.TIME
            lower.contains('y') || lower.contains('d') || lower.contains('m') -> Category.DATE
            else -> Category.CUSTOM
        }
    }

    /** A code's first section: up to the first `;` outside quotes and escapes. */
    private fun firstSection(code: String): String {
        var quoted = false
        var i = 0
        while (i < code.length) {
            val ch = code[i]
            when {
                ch == '\\' -> i++
                ch == '"' -> quoted = !quoted
                ch == ';' && !quoted -> return code.substring(0, i)
            }
            i++
        }
        return code
    }

    /** `SS_FORMAT`'s input: [value] (a number, or text) drawn with [code] in [localeJson]'s conventions. */
    fun formatRequest(value: Any, code: String, localeJson: String): String {
        val v: Any = if (value is Number) value.toDouble() else JSONObject().put("text", value.toString())
        val request = JSONObject().put("value", v).put("code", code)
        runCatching { JSONObject(localeJson) }.getOrNull()?.takeIf { it.length() > 0 }?.let { request.put("locale", it) }
        return request.toString()
    }
}

/** Merging keeps only the upper-left value (editing-commands.md, Alignment): whether a merge would drop others. */
object SheetMerge {
    /** At most this many cells per viewport read. */
    const val MAX_CELLS = 10_000

    /** The parts of [range] that can hold values (its overlap with [used]), in reads of at most [MAX_CELLS] cells. */
    fun reads(range: SheetRange, used: SheetRange?): List<SheetRange> {
        val area = used?.let { SheetSelection.intersection(range, it) } ?: return emptyList()
        val out = ArrayList<SheetRange>()
        val colsPerRead = minOf(area.cols, MAX_CELLS)
        val rowsPerRead = maxOf(1, MAX_CELLS / colsPerRead)
        var c = area.col
        while (c < area.col + area.cols) {
            val cols = minOf(colsPerRead, area.col + area.cols - c)
            var r = area.row
            while (r < area.row + area.rows) {
                val rows = minOf(rowsPerRead, area.row + area.rows - r)
                out += SheetRange(r, c, rows, cols)
                r += rows
            }
            c += cols
        }
        return out
    }

    /** Whether any of [cells] in [range], other than its upper-left one, holds a value or a formula. */
    fun losesValues(range: SheetRange, cells: List<SheetViewport.Cell>): Boolean = cells.any { cell ->
        cell.kind != SheetViewport.Kind.EMPTY &&
            cell.row in range.row until range.row + range.rows && cell.col in range.col until range.col + range.cols &&
            !(cell.row == range.row && cell.col == range.col)
    }
}

/**
 * The wide ribbon (R3 Part 2, "Wide windows: the ribbon"; tabs by the user's decision of 2026-10-13): Docs-style tabs,
 * Home, Cells, Data and Analyze, each a row of groups. Every control is bound to the command ids of editing-commands.md it runs,
 * and is enabled when one of them is enabled in `SS_COMMANDS` (a menu's items each follow their own) and, unless it
 * only reads (Copy), the file is editable. Each control has a fixed [Tool.width] (dp) the screen draws it at, so
 * [OfficeRibbonFit] decides here what the screen shows: every tab fits in one row at 960 dp and on the open Fold
 * (884 dp), and collapses into More below that.
 */
object SheetRibbon {
    enum class Tab(val tag: String) { HOME("home"), CELLS("cells"), DATA("data"), ANALYZE("analyze") }

    enum class Group { CLIPBOARD, FONT, ALIGNMENT, NUMBER, ROWS, COLUMNS, SHEETS, SIZE, SORT_FILTER, FILL, CLEAR, INSERT, ANALYSIS, AUDIT, STRUCTURE, SOLVE }

    /**
     * The widths: Docs' 44 dp button, a 48 dp icon menu, Docs' 56 dp swatch button, a 72 dp labelled button. The font
     * and size fields are at least [FONT_FIELD] and [SIZE_FIELD] wide and grow with their text (a long font name, large
     * text), so they never cut "Calibri" or "11"; the screen measures what it draws and OfficeRibbonFit decides from
     * that, collapsing groups from the end when a grown field leaves too little room.
     */
    const val BUTTON = 44.0
    const val MENU = 48.0
    const val SWATCH = 56.0
    const val LABELLED = 72.0
    const val FONT_FIELD = 100.0
    const val SIZE_FIELD = 64.0

    enum class Tool(val tag: String, val commands: List<String>, val width: Double, val changes: Boolean = true) {
        // Home
        CUT("cut", listOf("edit.cut"), BUTTON),
        COPY("copy", listOf("edit.copy"), BUTTON, changes = false),
        /** Paste ▾: Paste and Paste Values, as Excel's Paste split button. */
        PASTE("paste", listOf("edit.paste", "edit.pasteSpecial"), MENU),
        FONT("font", listOf("home.fontName"), FONT_FIELD),
        SIZE("size", listOf("home.fontSize"), SIZE_FIELD),
        BOLD("bold", listOf("home.bold"), BUTTON),
        ITALIC("italic", listOf("home.italic"), BUTTON),
        /** Underline ▾: Underline and Strikethrough (Excel keeps strikethrough off its ribbon). */
        UNDERLINE("underline", listOf("home.underline", "home.strikethrough"), MENU),
        FONT_COLOR("color", listOf("home.fontColor"), SWATCH),
        FILL_COLOR("fillcolor", listOf("home.fillColor"), SWATCH),
        BORDERS("borders", listOf("home.borders"), MENU),
        /** Align ▾: left, center, right, top, middle, bottom and Wrap Text. */
        ALIGN("align", listOf("home.alignLeft", "home.alignCenter", "home.alignRight", "home.alignTop", "home.alignMiddle", "home.alignBottom", "home.wrapText"), MENU),
        MERGE("merge", listOf("home.mergeCells", "home.unmergeCells"), MENU),
        NUMBER_FORMAT("number", listOf("home.numberFormat"), MENU),

        // Cells
        INSERT_ROWS("insertrows", listOf("home.insertRows"), LABELLED),
        DELETE_ROWS("deleterows", listOf("home.deleteRows"), LABELLED),
        INSERT_COLUMNS("insertcolumns", listOf("home.insertColumns"), LABELLED),
        DELETE_COLUMNS("deletecolumns", listOf("home.deleteColumns"), LABELLED),
        INSERT_SHEET("insertsheet", listOf("home.insertSheet"), LABELLED),
        DELETE_SHEET("deletesheet", listOf("home.deleteSheet"), LABELLED),
        ROW_HEIGHT("rowheight", listOf("home.rowHeight"), LABELLED),
        COLUMN_WIDTH("columnwidth", listOf("home.columnWidth"), LABELLED),
        AUTOFIT_ROWS("autofitrows", listOf("home.autofitRowHeight"), LABELLED),
        AUTOFIT_COLUMNS("autofitcolumns", listOf("home.autofitColumnWidth"), LABELLED),

        // Data
        SORT_ASCENDING("sortascending", listOf("data.sortAscending"), LABELLED),
        SORT_DESCENDING("sortdescending", listOf("data.sortDescending"), LABELLED),
        FILTER("filter", listOf("data.filter"), LABELLED),
        FILL_DOWN("filldown", listOf("edit.fillDown"), LABELLED),
        FILL_RIGHT("fillright", listOf("edit.fillRight"), LABELLED),
        /** R5: Fill › Series…, the Series dialog. */
        FILL_SERIES("fillseries", listOf("edit.fillSeries"), LABELLED),
        CLEAR_CONTENTS("clearcontents", listOf("edit.clearContents"), LABELLED),
        CLEAR_FORMATS("clearformats", listOf("edit.clearFormats"), LABELLED),
        CLEAR_ALL("clearall", listOf("edit.clearAll"), LABELLED),
        /** R5 wave 2: Insert ▾, a menu with Chart… and PivotTable… (one menu, so the Data tab still fits the Fold). */
        INSERT("insert", listOf("insert.chart", "insert.pivotTable"), MENU),

        // Analyze (GridCraft v0.20.0)
        TOTALS("totals", listOf("analysis.addTotal"), LABELLED),
        TO_NUMBERS("tonumbers", listOf("formulas.convertToNumber"), LABELLED),
        /** Precedents ▾: Trace Precedents (arrows) and Go to Precedents (selects them). Reads, so open files too. */
        PRECEDENTS("precedents", listOf("formulas.tracePrecedents", "formulas.selectPrecedents"), MENU, changes = false),
        DEPENDENTS("dependents", listOf("formulas.traceDependents", "formulas.selectDependents"), MENU, changes = false),
        TRACE_ERROR("traceerror", listOf("formulas.traceError"), LABELLED, changes = false),
        REMOVE_ARROWS("removearrows", listOf("formulas.removeArrows"), LABELLED, changes = false),
        /** Outline…: group, ungroup, show and hide detail, the level buttons and where the summary lines are. */
        OUTLINE("outline", listOf("data.group", "data.ungroup", "data.hideDetail", "data.showDetail", "data.showLevels", "data.outlineSettings"), LABELLED),
        PICK_LIST("picklist", listOf("data.validationList"), LABELLED),
        MOVE_CELLS("movecells", listOf("range.move"), LABELLED),
        SOLVER("solver", listOf("data.solver"), LABELLED),
    }

    /** History isn't in the ribbon: Undo and Redo are in the top bar at every width. */
    val TABS: Map<Tab, List<Pair<Group, List<Tool>>>> = linkedMapOf(
        Tab.HOME to listOf(
            Group.CLIPBOARD to listOf(Tool.CUT, Tool.COPY, Tool.PASTE),
            Group.FONT to listOf(Tool.FONT, Tool.SIZE, Tool.BOLD, Tool.ITALIC, Tool.UNDERLINE, Tool.FONT_COLOR, Tool.FILL_COLOR, Tool.BORDERS),
            Group.ALIGNMENT to listOf(Tool.ALIGN, Tool.MERGE),
            Group.NUMBER to listOf(Tool.NUMBER_FORMAT),
        ),
        Tab.CELLS to listOf(
            Group.ROWS to listOf(Tool.INSERT_ROWS, Tool.DELETE_ROWS),
            Group.COLUMNS to listOf(Tool.INSERT_COLUMNS, Tool.DELETE_COLUMNS),
            Group.SHEETS to listOf(Tool.INSERT_SHEET, Tool.DELETE_SHEET),
            Group.SIZE to listOf(Tool.ROW_HEIGHT, Tool.COLUMN_WIDTH, Tool.AUTOFIT_ROWS, Tool.AUTOFIT_COLUMNS),
        ),
        Tab.DATA to listOf(
            Group.SORT_FILTER to listOf(Tool.SORT_ASCENDING, Tool.SORT_DESCENDING, Tool.FILTER),
            Group.FILL to listOf(Tool.FILL_DOWN, Tool.FILL_RIGHT, Tool.FILL_SERIES),
            Group.CLEAR to listOf(Tool.CLEAR_CONTENTS, Tool.CLEAR_FORMATS, Tool.CLEAR_ALL),
            Group.INSERT to listOf(Tool.INSERT),
        ),
        Tab.ANALYZE to listOf(
            Group.ANALYSIS to listOf(Tool.TOTALS, Tool.TO_NUMBERS),
            Group.AUDIT to listOf(Tool.PRECEDENTS, Tool.DEPENDENTS, Tool.TRACE_ERROR, Tool.REMOVE_ARROWS),
            Group.STRUCTURE to listOf(Tool.OUTLINE, Tool.PICK_LIST),
            Group.SOLVE to listOf(Tool.MOVE_CELLS, Tool.SOLVER),
        ),
    )

    /** A tab's groups' item widths (dp), as [OfficeRibbonFit.fit] takes them. */
    fun widths(tab: Tab): List<List<Double>> = TABS.getValue(tab).map { (_, tools) -> tools.map { it.width } }

    /** The ribbon row's horizontal padding, both sides (Docs' row's), so the fit's room is the window less this. */
    const val ROW_PADDING = 2 * com.usesenko.app.office.core.OfficeRibbonFit.ROW_PADDING

    /** R5: Underline ▾ shows on when the active cell is underlined or struck through (Excel shows either on its button). */
    fun underlineOn(format: SheetCellFormat): Boolean = format.underline || format.strike

    /** R5: Align ▾ shows on while the active cell wraps (its alignment choices are a setting, always one of them). */
    fun alignOn(format: SheetCellFormat): Boolean = format.wrap

    fun enabled(tool: Tool, commands: SheetCommands, editable: Boolean): Boolean =
        (!tool.changes || editable) && tool.commands.any(commands::enabled)

    /** One command of a control's menu (Insert › Rows, Clear › Formats): enabled by itself. */
    fun enabled(command: String, commands: SheetCommands, editable: Boolean): Boolean = editable && commands.enabled(command)
}
