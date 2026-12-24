package com.usesenko.app.office.sheets.core

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// Typed answers of the viewer's queries (`SS_VIEWPORT`, `SS_LAYOUT` and the sheet list of
// `SS_INSPECT`; see src/shared/core/include/senko_sheets.h). [SheetsEngine] parses them on its
// core thread, never on the main thread. Sizes are in points. iOS: SheetModels.swift.

/** An `#RRGGBB` colour. */
data class SheetColor(val rgb: Int) {
    val red: Int get() = rgb shr 16 and 0xFF
    val green: Int get() = rgb shr 8 and 0xFF
    val blue: Int get() = rgb and 0xFF

    /** Opaque ARGB, as Compose's `Color(Int)` and Android's `Color` take it. */
    val argb: Int get() = rgb or (0xFF shl 24)

    companion object {
        fun parse(text: String): SheetColor {
            if (text.length != 7 || text[0] != '#') throw JSONException("Not #RRGGBB: $text")
            return SheetColor(text.substring(1).toIntOrNull(16) ?: throw JSONException("Not #RRGGBB: $text"))
        }
    }
}

/** A rectangle of cells, 0-based. */
data class SheetRange(val row: Int, val col: Int, val rows: Int, val cols: Int) {
    companion object {
        /** `A1` or `A1:C3`, or null when it isn't one. */
        fun fromA1(a1: String): SheetRange? {
            val parts = a1.split(':')
            if (parts.size !in 1..2) return null
            val start = cell(parts[0]) ?: return null
            val end = cell(parts.last()) ?: return null
            if (end.first < start.first || end.second < start.second) return null
            return SheetRange(start.first, start.second, end.first - start.first + 1, end.second - start.second + 1)
        }

        private fun cell(text: String): Pair<Int, Int>? {
            val letters = text.takeWhile { it in 'A'..'Z' || it in 'a'..'z' }
            val row = text.drop(letters.length).toIntOrNull()
            if (letters.isEmpty() || letters.length > 3 || row == null || row < 1) return null
            val col = letters.uppercase().fold(0) { n, c -> n * 26 + (c - 'A' + 1) }
            return (row - 1) to (col - 1)
        }
    }
}

/** Frozen rows (top) and columns (left). */
data class SheetFrozen(val rows: Int, val cols: Int)

/** Lines `start until start + count` of one axis, each [size] points when shown. */
data class SheetSizeRun(val start: Int, val count: Int, val size: Double, val hidden: Boolean = false)

/**
 * What a cell draws beyond the workbook default. Null parts are the default: the layout's font,
 * automatic (black) colours, no fill or border, left and bottom alignment.
 */
data class SheetStyle(val font: Font?, val fill: SheetColor?, val borders: Borders?, val align: Alignment?) {
    enum class Underline { SINGLE, DOUBLE }

    data class Font(
        val family: String?,
        val size: Double?,
        val bold: Boolean,
        val italic: Boolean,
        val underline: Underline?,
        val strike: Boolean,
        val color: SheetColor?,
    )

    enum class BorderStyle(val json: String) {
        THIN("thin"), MEDIUM("medium"), THICK("thick"), DASHED("dashed"), DOTTED("dotted"), DOUBLE("double"),
        HAIR("hair"), MEDIUM_DASHED("mediumDashed"), DASH_DOT("dashDot"), MEDIUM_DASH_DOT("mediumDashDot"),
        DASH_DOT_DOT("dashDotDot"), MEDIUM_DASH_DOT_DOT("mediumDashDotDot"), SLANT_DASH_DOT("slantDashDot"),
    }

    /** [color] null is automatic (black). */
    data class Border(val style: BorderStyle, val color: SheetColor?)

    data class Borders(val left: Border?, val right: Border?, val top: Border?, val bottom: Border?)

    /** General is already resolved by the cell's kind; null is left. */
    enum class Horizontal(val json: String) {
        CENTER("center"), RIGHT("right"), FILL("fill"), JUSTIFY("justify"),
        CENTER_CONTINUOUS("centerContinuous"), DISTRIBUTED("distributed"),
    }

    /** Null is bottom. */
    enum class Vertical(val json: String) { TOP("top"), CENTER("center"), JUSTIFY("justify"), DISTRIBUTED("distributed") }

    /** [rotation] is degrees counterclockwise, -90 to 90; [stacked] is vertical text. */
    data class Alignment(
        val horizontal: Horizontal?,
        val vertical: Vertical?,
        val wrap: Boolean,
        val indent: Int,
        val rotation: Int,
        val stacked: Boolean,
        val shrink: Boolean,
    )
}

/** One `SS_VIEWPORT` answer: a rectangle's cells, the styles they point into, its sizes, merges and frozen panes. */
data class SheetViewport(
    val sheet: Int,
    val name: String,
    val cells: List<Cell>,
    val styles: List<SheetStyle>,
    val rowHeights: List<SheetSizeRun>,
    val colWidths: List<SheetSizeRun>,
    val merges: List<SheetRange>,
    val frozen: SheetFrozen?,
) {
    /** At most 10,000 cells; [sheet] null is the active sheet. */
    data class Request(val sheet: Int? = null, val row: Int, val col: Int, val rows: Int, val cols: Int) {
        fun json(): String = JSONObject().apply {
            if (sheet != null) put("sheet", sheet)
            put("row", row).put("col", col).put("rows", rows).put("cols", cols)
        }.toString()
    }

    enum class Kind { EMPTY, NUMBER, TEXT, BOOL, ERROR, ARRAY }

    /** A number format's repeat fill (`*c`): the character, repeated at a UTF-16 index of `text`. */
    data class RepeatFill(val char: String, val index: Int)

    /** [color] is the number format's colour name (`Red`, `Color 10`, …); it wins over the font colour.
     *  [style] indexes [styles]; null is the default style. */
    data class Cell(
        val row: Int,
        val col: Int,
        val text: String,
        val kind: Kind,
        val formula: Boolean,
        val color: String?,
        val fill: RepeatFill?,
        val style: Int?,
    )

    /** The style [cell] draws with, or null for the default. */
    fun styleOf(cell: Cell): SheetStyle? = cell.style?.let { styles.getOrNull(it) }
}

/** One `SS_LAYOUT` answer: what a virtualized grid needs before it reads any cells. */
data class SheetLayout(
    val sheet: Int,
    val name: String,
    val defaultRowHeight: Double,
    val defaultColWidth: Double,
    /** The workbook's default font, which styles leave out. */
    val fontFamily: String,
    val fontSize: Double,
    /** The rectangle holding every stored cell, or null for an empty sheet. */
    val used: SheetRange?,
    val frozen: SheetFrozen?,
    val showGridlines: Boolean,
    /** Percent. */
    val zoom: Int,
    val rightToLeft: Boolean,
    val rowHeights: List<SheetSizeRun>,
    val colWidths: List<SheetSizeRun>,
    /** More than 65,536 runs on an axis: lines past the last run take the default size. */
    val truncated: Boolean,
    /** R5 wave 2: the sheet's charts in drawing order, then the ones GridCraft skipped (`unsupported`). */
    val charts: List<com.usesenko.app.office.sheets.charts.SheetChart> = emptyList(),
    /** The sheet's outline; null when no row or column is grouped. */
    val outline: SheetOutline? = null,
)

/** The deepest group level of the rows and of the columns (1…7) and where the summary lines sit. */
data class SheetOutline(val rows: Int, val cols: Int, val summaryBelow: Boolean, val summaryRight: Boolean)

/** A sheet's tab. */
data class SheetInfo(val name: String, val visibility: Visibility, val tabColor: SheetColor?, val kind: Kind) {
    enum class Visibility { VISIBLE, HIDDEN, VERY_HIDDEN }
    enum class Kind { WORKSHEET }
}

/** The workbook's sheets, in tab order, and the active one's index. */
data class SheetList(val sheets: List<SheetInfo>, val active: Int)

/**
 * What opening or saving a workbook kept, will drop, or will change (src/shared/sheets/warnings.md).
 * [code] is stable (localize by it); [message] is the engine's English text, unchanged since R2;
 * [part] is the sheet (by name) or package part the warning is about; [summary] is a short English
 * noun phrase for a list such as "Saving will remove: …".
 */
data class SheetWarning(val code: String, val message: String, val effect: Effect, val part: String? = null, val summary: String? = null) {
    enum class Effect {
        /** Preserved but not active (macros that don't run, links that aren't refreshed). */
        KEPT,

        /** Content a save removes. */
        DROPPED,

        /** Content a save alters without removing it. */
        CHANGED,
    }

    companion object {
        /** The code of the CSV save note the R2 editors explain with their own note. */
        const val CSV_FORMULAS_AS_VALUES = "csv_formulas_as_values"
    }
}

/** The R2 list of strings: every message but [SheetWarning.CSV_FORMULAS_AS_VALUES], which the R2
 *  editors already explain themselves. The R2 UI reads warnings through this until it uses `effect`. */
val List<SheetWarning>.messages: List<String>
    get() = filter { it.code != SheetWarning.CSV_FORMULAS_AS_VALUES }.map { it.message }

/** The warnings whose content a save removes (user decision U-3: "Saving will remove: …"). */
val List<SheetWarning>.dropped: List<SheetWarning>
    get() = filter { it.effect == SheetWarning.Effect.DROPPED }

/** Parses the answers. Throws [JSONException] on a malformed one. */
internal object SheetJson {
    /** A `warnings` array. An effect this build doesn't know reads as dropped, never as harmless. */
    fun warnings(a: JSONArray): List<SheetWarning> = a.objects().map { w ->
        SheetWarning(
            code = w.getString("code"),
            message = w.getString("message"),
            effect = when (w.getString("effect")) {
                "kept" -> SheetWarning.Effect.KEPT
                "changed" -> SheetWarning.Effect.CHANGED
                else -> SheetWarning.Effect.DROPPED
            },
            part = w.string("part"),
            summary = w.string("summary"),
        )
    }

    fun viewport(o: JSONObject) = SheetViewport(
        sheet = o.getInt("sheet"),
        name = o.getString("name"),
        cells = o.getJSONArray("cells").objects().map(::cell),
        styles = o.getJSONArray("styles").objects().map(::style),
        rowHeights = runs(o.getJSONArray("rowHeights")),
        colWidths = runs(o.getJSONArray("colWidths")),
        merges = o.getJSONArray("merges").let { a ->
            List(a.length()) { SheetRange.fromA1(a.getString(it)) ?: throw JSONException("Not a range: ${a.getString(it)}") }
        },
        frozen = o.optJSONObject("frozen")?.let(::frozen),
    )

    fun layout(o: JSONObject): SheetLayout {
        val font = o.getJSONObject("font")
        return SheetLayout(
            sheet = o.getInt("sheet"),
            name = o.getString("name"),
            defaultRowHeight = o.getDouble("defaultRowHeight"),
            defaultColWidth = o.getDouble("defaultColWidth"),
            fontFamily = font.getString("family"),
            fontSize = font.getDouble("size"),
            used = o.optJSONObject("used")?.let { SheetRange(it.getInt("row"), it.getInt("col"), it.getInt("rows"), it.getInt("cols")) },
            frozen = o.optJSONObject("frozen")?.let(::frozen),
            showGridlines = o.getBoolean("showGridlines"),
            zoom = o.getInt("zoom"),
            rightToLeft = o.getBoolean("rightToLeft"),
            rowHeights = runs(o.getJSONArray("rowHeights")),
            colWidths = runs(o.getJSONArray("colWidths")),
            truncated = o.getBoolean("truncated"),
            charts = com.usesenko.app.office.sheets.charts.SheetChart.list(o.optJSONArray("charts")),
            outline = o.optJSONObject("outline")?.let {
                SheetOutline(it.optInt("rows"), it.optInt("cols"), it.optBoolean("summaryBelow", true), it.optBoolean("summaryRight", true))
            },
        )
    }

    fun sheets(o: JSONObject) = SheetList(
        sheets = o.getJSONArray("sheets").objects().map { s ->
            SheetInfo(
                name = s.getString("name"),
                visibility = when (val v = s.getString("visibility")) {
                    "visible" -> SheetInfo.Visibility.VISIBLE
                    "hidden" -> SheetInfo.Visibility.HIDDEN
                    "veryHidden" -> SheetInfo.Visibility.VERY_HIDDEN
                    else -> throw JSONException("Unknown visibility $v")
                },
                tabColor = s.color("tabColor"),
                kind = when (val k = s.getString("kind")) {
                    "worksheet" -> SheetInfo.Kind.WORKSHEET
                    else -> throw JSONException("Unknown sheet kind $k")
                },
            )
        },
        active = o.getInt("active"),
    )

    private fun JSONArray.objects(): List<JSONObject> = List(length()) { getJSONObject(it) }

    private fun JSONObject.string(key: String): String? = if (has(key) && !isNull(key)) getString(key) else null

    private fun JSONObject.color(key: String): SheetColor? = string(key)?.let(SheetColor::parse)

    private fun frozen(o: JSONObject) = SheetFrozen(o.getInt("rows"), o.getInt("cols"))

    private fun runs(a: JSONArray): List<SheetSizeRun> = List(a.length()) {
        val run = a.getJSONArray(it)
        SheetSizeRun(run.getInt(0), run.getInt(1), run.getDouble(2), run.length() > 3 && run.getBoolean(3))
    }

    private fun cell(o: JSONObject) = SheetViewport.Cell(
        row = o.getInt("r"),
        col = o.getInt("c"),
        text = o.getString("text"),
        kind = when (val k = o.getString("kind")) {
            "empty" -> SheetViewport.Kind.EMPTY
            "number" -> SheetViewport.Kind.NUMBER
            "text" -> SheetViewport.Kind.TEXT
            "bool" -> SheetViewport.Kind.BOOL
            "error" -> SheetViewport.Kind.ERROR
            "array" -> SheetViewport.Kind.ARRAY
            else -> throw JSONException("Unknown kind $k")
        },
        formula = o.optBoolean("formula", false),
        color = o.string("color"),
        fill = o.optJSONObject("fill")?.let { SheetViewport.RepeatFill(it.getString("char"), it.getInt("index")) },
        style = if (o.has("style")) o.getInt("style") else null,
    )

    private fun <T : Enum<T>> named(values: Array<T>, json: (T) -> String, text: String): T =
        values.firstOrNull { json(it) == text } ?: throw JSONException("Unknown value $text")

    private fun style(o: JSONObject) = SheetStyle(
        font = o.optJSONObject("font")?.let { f ->
            SheetStyle.Font(
                family = f.string("family"),
                size = if (f.has("size")) f.getDouble("size") else null,
                bold = f.optBoolean("bold", false),
                italic = f.optBoolean("italic", false),
                underline = when (val u = f.string("underline")) {
                    null -> null
                    "single" -> SheetStyle.Underline.SINGLE
                    "double" -> SheetStyle.Underline.DOUBLE
                    else -> throw JSONException("Unknown underline $u")
                },
                strike = f.optBoolean("strike", false),
                color = f.color("color"),
            )
        },
        fill = o.color("fill"),
        borders = o.optJSONObject("borders")?.let { b ->
            fun side(key: String) = b.optJSONObject(key)?.let {
                SheetStyle.Border(named(SheetStyle.BorderStyle.entries.toTypedArray(), { s -> s.json }, it.getString("style")), it.color("color"))
            }
            SheetStyle.Borders(side("left"), side("right"), side("top"), side("bottom"))
        },
        align = o.optJSONObject("align")?.let { a ->
            SheetStyle.Alignment(
                horizontal = a.string("h")?.let { named(SheetStyle.Horizontal.entries.toTypedArray(), { h -> h.json }, it) },
                vertical = a.string("v")?.let { named(SheetStyle.Vertical.entries.toTypedArray(), { v -> v.json }, it) },
                wrap = a.optBoolean("wrap", false),
                indent = a.optInt("indent", 0),
                rotation = a.optInt("rotation", 0),
                stacked = a.optBoolean("stacked", false),
                shrink = a.optBoolean("shrink", false),
            )
        },
    )
}
