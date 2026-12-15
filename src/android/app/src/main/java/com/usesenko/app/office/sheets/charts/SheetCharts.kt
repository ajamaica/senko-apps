package com.usesenko.app.office.sheets.charts

import com.usesenko.app.office.sheets.core.SheetRange
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * R5 wave 2 (charts): a sheet's charts as `SS_LAYOUT` lists them, and one chart's display list as `SS_CHART_RENDER`
 * draws it (src/shared/core/include/senko_sheets.h; editing-commands.md "Charts"). No Android types (JVM tests). iOS
 * mirror: SheetsCharts.swift.
 */
data class SheetChart(
    /** GridCraft's object id (stable while the workbook is open); null for a chart GridCraft skipped. */
    val id: Long?,
    /** `columnClustered`, `pie`, …, or `unsupported`. */
    val kind: String,
    /** The title GridCraft draws (its own, or the only series' name); null without one. */
    val title: String?,
    val series: Int,
    /** For a PivotChart, its PivotTable (`Sheet1!Sales`). */
    val pivot: String?,
    val anchor: Anchor,
    /** A skipped chart's plot (`surface3D`, `regionMap`) and GridCraft's English reason. */
    val unsupportedType: String? = null,
    val reason: String? = null,
) {
    /** Where a chart sits, in points: [row] and [col] of its top-left cell (0-based), offsets into it, and its size. */
    data class Anchor(val row: Int, val col: Int, val dx: Double, val dy: Double, val width: Double, val height: Double, val range: SheetRange?)

    val unsupported: Boolean get() = id == null || kind == UNSUPPORTED

    companion object {
        const val UNSUPPORTED = "unsupported"

        /** The layout's `charts` array; a malformed entry is skipped, never the whole layout. */
        fun list(a: JSONArray?): List<SheetChart> {
            if (a == null) return emptyList()
            val out = ArrayList<SheetChart>(a.length())
            for (i in 0 until a.length()) {
                val o = a.optJSONObject(i) ?: continue
                runCatching { parse(o) }.getOrNull()?.let(out::add)
            }
            return out
        }

        fun parse(o: JSONObject): SheetChart {
            val a = o.getJSONObject("anchor")
            val anchor = Anchor(
                row = a.getInt("row"), col = a.getInt("col"), dx = a.optDouble("dx", 0.0), dy = a.optDouble("dy", 0.0),
                width = a.getDouble("width"), height = a.getDouble("height"),
                range = a.optString("range").takeIf { it.isNotEmpty() }?.let(SheetRange::fromA1),
            )
            val kind = o.getString("kind")
            return SheetChart(
                id = if (o.has("id") && !o.isNull("id")) o.getLong("id") else null,
                kind = kind,
                title = o.optString("title").takeIf { o.has("title") && !o.isNull("title") && it.isNotEmpty() },
                series = o.optInt("series", 0),
                pivot = o.optString("pivot").takeIf { o.has("pivot") && !o.isNull("pivot") && it.isNotEmpty() },
                anchor = anchor,
                unsupportedType = if (kind == UNSUPPORTED) o.optString("type").ifEmpty { null } else null,
                reason = if (kind == UNSUPPORTED) o.optString("reason").ifEmpty { null } else null,
            )
        }

        /** The chart family a kind belongs to, for its spoken type ("column chart") and its icon. */
        fun family(kind: String): String = when {
            kind.startsWith("column") -> "column"
            kind.startsWith("bar") -> "bar"
            kind.startsWith("line") -> "line"
            kind.startsWith("area") -> "area"
            kind.startsWith("scatter") -> "scatter"
            else -> kind
        }
    }
}

/** One chart drawn: what `SS_CHART_RENDER` answers. Items are in points from the chart's top-left, y down. */
data class ChartDisplay(
    val chart: Long,
    val width: Double,
    val height: Double,
    val items: List<Item>,
    /** Something was cut to the render bounds: the host shows "Data shortened". */
    val truncated: Boolean,
    val capped: List<String>,
    /**
     * The device pixels per point the list was rendered for (the request's `scale`, density × zoom step). The painter
     * measures and draws text at its real pixel size, under a canvas scaled back to points, so the engine's boxes
     * fit real text (R5e I3).
     */
    val scale: Double = 1.0,
) {
    /** `#RRGGBB` or `#RRGGBBAA` as ARGB. */
    data class Stroke(val color: Int, val width: Double)

    sealed interface Item {
        data class Clip(val x: Double, val y: Double, val w: Double, val h: Double) : Item
        data class Rect(val x: Double, val y: Double, val w: Double, val h: Double, val fill: Int?, val stroke: Stroke?, val radius: Double) : Item
        data class Line(val points: List<Pair<Double, Double>>, val color: Int, val width: Double, val dash: Boolean) : Item
        data class Path(val ops: List<Op>, val fill: Int?, val stroke: Stroke?) : Item
        data class Text(
            val role: String, val x: Double, val y: Double, val text: String,
            val size: Double, val bold: Boolean, val color: Int,
            val rotation: Double, val left: Double, val width: Double, val baseline: Double,
            val anchor: Anchor = Anchor.START,
        ) : Item {
            /** Where the run sits in its box [left, left + width] (the contract's textAnchor). */
            enum class Anchor { START, MIDDLE, END }
        }
    }

    /** A path step: move, line, arc (angles in radians, 0 at 12 o'clock, clockwise) or close. */
    sealed interface Op {
        data class Move(val x: Double, val y: Double) : Op
        data class LineTo(val x: Double, val y: Double) : Op
        data class Arc(val cx: Double, val cy: Double, val r: Double, val a0: Double, val a1: Double) : Op
        data object Close : Op
    }

    companion object {
        /** Parses an `SS_CHART_RENDER` answer. An unknown item type is skipped (a newer engine may add some). */
        fun parse(o: JSONObject): ChartDisplay {
            val items = o.getJSONArray("items")
            val out = ArrayList<Item>(items.length())
            for (i in 0 until items.length()) item(items.getJSONObject(i))?.let(out::add)
            val capped = o.optJSONArray("capped")?.let { a -> List(a.length()) { a.getString(it) } }.orEmpty()
            return ChartDisplay(o.getLong("chart"), o.getDouble("width"), o.getDouble("height"), out, o.optBoolean("truncated", false), capped)
        }

        private fun item(o: JSONObject): Item? = when (o.getString("type")) {
            "clip" -> Item.Clip(o.getDouble("x"), o.getDouble("y"), o.getDouble("w"), o.getDouble("h"))
            "rect" -> Item.Rect(
                o.getDouble("x"), o.getDouble("y"), o.getDouble("w"), o.getDouble("h"),
                o.optString("fill").ifEmpty { null }?.let(::color), stroke(o.optJSONObject("stroke")), o.optDouble("radius", 0.0),
            )
            "line" -> {
                val p = o.getJSONArray("points")
                Item.Line(List(p.length()) { p.getJSONArray(it).let { xy -> xy.getDouble(0) to xy.getDouble(1) } }, color(o.getString("color")),
                    o.getDouble("width"), o.optBoolean("dash", false))
            }
            "path" -> Item.Path(ops(o.getJSONArray("d")), o.optString("fill").ifEmpty { null }?.let(::color), stroke(o.optJSONObject("stroke")))
            "text" -> {
                val f = o.getJSONObject("font")
                Item.Text(
                    role = o.optString("role"), x = o.getDouble("x"), y = o.getDouble("y"), text = o.getString("text"),
                    size = f.getDouble("size"), bold = f.optInt("weight", 400) >= 600,
                    color = color(f.getString("color")), rotation = o.optDouble("rotation", 0.0),
                    left = o.getDouble("left"), width = o.getDouble("width"), baseline = o.getDouble("baseline"),
                    anchor = textAnchor(o),
                )
            }
            else -> null
        }

        /** textAnchor (start, middle, end); an older list that has only `align` (left, center, right) maps the same way. */
        private fun textAnchor(o: JSONObject): Item.Text.Anchor = when (o.optString("textAnchor").ifEmpty { o.optString("align") }) {
            "middle", "center" -> Item.Text.Anchor.MIDDLE
            "end", "right" -> Item.Text.Anchor.END
            else -> Item.Text.Anchor.START
        }

        private fun stroke(o: JSONObject?): Stroke? = o?.let { Stroke(color(it.getString("color")), it.getDouble("width")) }

        private fun ops(d: JSONArray): List<Op> = List(d.length()) { i ->
            val step = d.getJSONArray(i)
            when (val op = step.getString(0)) {
                "M" -> Op.Move(step.getDouble(1), step.getDouble(2))
                "L" -> Op.LineTo(step.getDouble(1), step.getDouble(2))
                "A" -> Op.Arc(step.getDouble(1), step.getDouble(2), step.getDouble(3), step.getDouble(4), step.getDouble(5))
                "Z" -> Op.Close
                else -> throw JSONException("Unknown path step $op")
            }
        }

        /** `#RRGGBB` (opaque) or `#RRGGBBAA` as ARGB. */
        fun color(hex: String): Int {
            val h = hex.removePrefix("#")
            return when (h.length) {
                6 -> (0xFF shl 24) or h.toLong(16).toInt()
                8 -> {
                    val rgba = h.toLong(16)
                    (((rgba and 0xFF) shl 24) or (rgba ushr 8)).toInt()
                }
                else -> throw JSONException("Not a colour: $hex")
            }
        }
    }
}

/**
 * Which charts need `SS_CHART_RENDER` again (R5 wave 2): a chart is drawn from its last display list until the workbook
 * changes (an edit can change its data or anchor; the layout is read again after every edit), the zoom moves by a step
 * (the scale the engine thinned strokes for), or the appearance (light or dark) changes. Keyed by sheet and chart id.
 * Not thread-safe: the model touches it on the main thread.
 */
class ChartCache {
    /** What a display list was rendered for. */
    data class Key(val sheet: Int, val chart: Long, val revision: Long, val width: Double, val height: Double, val scale: Double, val dark: Boolean)

    private val entries = HashMap<Pair<Int, Long>, Pair<Key, ChartDisplay>>()

    /** The zoom steps the cache renders at: a drawn chart is re-rendered when the zoom crosses into another step. */
    fun scaleStep(scale: Double): Double = (Math.round(scale * 4.0) / 4.0).coerceIn(1.0, 16.0)

    fun needs(key: Key): Boolean = entries[key.sheet to key.chart]?.first != key

    /** The last display list for the chart, whatever it was rendered for (drawn until a fresh one comes). */
    fun get(sheet: Int, chart: Long): ChartDisplay? = entries[sheet to chart]?.second

    fun put(key: Key, display: ChartDisplay) {
        entries[key.sheet to key.chart] = key to display
    }

    /** Drops the charts no longer in [sheet]'s list (deleted or moved away). */
    fun keep(sheet: Int, ids: Set<Long>) {
        entries.keys.removeAll { it.first == sheet && it.second !in ids }
    }

    fun clear() = entries.clear()

    val size: Int get() = entries.size

    companion object {
        /**
         * `SS_CHART_RENDER`'s request: the chart at its anchor's unzoomed size (points, 1..4096) and [scale], the device
         * pixels per point (density × zoom, at most 16), in [dark] or light appearance.
         */
        fun request(sheet: Int, chart: SheetChart, scale: Double, dark: Boolean): String = JSONObject()
            .put("sheet", sheet).put("chart", chart.id)
            .put("width", chart.anchor.width.coerceIn(1.0, 4096.0)).put("height", chart.anchor.height.coerceIn(1.0, 4096.0))
            .put("scale", scale.coerceIn(1.0, 16.0)).put("appearance", if (dark) "dark" else "light")
            .toString()
    }
}
