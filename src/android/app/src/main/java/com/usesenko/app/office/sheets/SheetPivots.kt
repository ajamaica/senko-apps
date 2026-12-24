package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import org.json.JSONArray
import org.json.JSONObject

/**
 * R5 wave 2 (PivotTables): the PivotTables `pivot.list` gives, a PivotTable's field list (`pivot.fields`), the commands
 * the field panel sends, and how a refusal's `reason` is shown (editing-commands.md "Pivot tables"; never the English
 * message). No Android types (JVM tests). iOS mirror: SheetsPivots.swift.
 */
object SheetPivots {
    enum class Area(val id: String) { ROWS("rows"), COLUMNS("columns"), VALUES("values"), FILTERS("filters") }

    /** Every aggregation GridCraft has (editing-commands.md "Pivot tables"): the panel offers and names each. */
    enum class Func(val id: String) {
        SUM("sum"), COUNT("count"), AVERAGE("average"), MIN("min"), MAX("max"),
        PRODUCT("product"), COUNT_NUMBERS("countNumbers"), STD_DEV("stdDev"), STD_DEV_P("stdDevP"), VAR("var"), VAR_P("varP"),
    }

    /** The aggregation named by GridCraft's [id] (any case); null for one this app doesn't know. */
    fun func(id: String): Func? = Func.entries.firstOrNull { it.id.equals(id, ignoreCase = true) }

    /** One value field: its source [field], [func] and caption ([name], `Sum of Sales`). */
    data class Value(val field: String, val func: String, val name: String)

    /** One PivotTable as `pivot.list` gives it: where its report is and what each area holds. */
    data class Pivot(
        val id: Long,
        val name: String,
        val sheet: String,
        val range: SheetRange?,
        val source: String,
        val rows: List<String>,
        val columns: List<String>,
        val values: List<Value>,
        val filters: List<String>,
        /** Show Details (a double tap on a value in Excel) is allowed (`pivot.options`). */
        val enableShowDetails: Boolean = true,
    ) {
        /** The fields in [area], in order (values by their caption). */
        fun fields(area: Area): List<String> = when (area) {
            Area.ROWS -> rows
            Area.COLUMNS -> columns
            Area.VALUES -> values.map { it.name }
            Area.FILTERS -> filters
        }

        /** Whether the report holds the cell at [row], [col] of [sheetName]. */
        fun holds(sheetName: String?, row: Int, col: Int): Boolean {
            val r = range ?: return false
            return sheetName == sheet && row in r.row until r.row + r.rows && col in r.col until r.col + r.cols
        }
    }

    /** A source field (`pivot.fields`): its header, whether numeric or dates, and the areas it is in. */
    data class Field(val name: String, val numeric: Boolean, val date: Boolean, val areas: Set<Area>)

    /** `pivot.list`'s answer; a malformed entry is skipped. */
    fun list(result: Any?): List<Pivot> {
        val a = result as? JSONArray ?: return emptyList()
        val out = ArrayList<Pivot>()
        for (i in 0 until a.length()) {
            val o = a.optJSONObject(i) ?: continue
            runCatching { pivot(o) }.getOrNull()?.let(out::add)
        }
        return out
    }

    fun pivot(o: JSONObject): Pivot {
        fun names(key: String): List<String> = o.optJSONArray(key)?.let { a ->
            List(a.length()) { i -> a.opt(i).let { e -> if (e is JSONObject) e.optString("field") else e.toString() } }
        }.orEmpty()
        val values = o.optJSONArray("values")?.let { a ->
            List(a.length()) { i ->
                val v = a.getJSONObject(i)
                Value(v.optString("field"), v.optString("func", "sum"), v.optString("name").ifEmpty { v.optString("field") })
            }
        }.orEmpty()
        return Pivot(
            id = o.optLong("id"),
            name = o.getString("name"),
            sheet = o.optString("sheet"),
            range = o.optString("range").takeIf { it.isNotEmpty() }?.substringAfterLast('!')?.replace("$", "")?.let(SheetRange::fromA1),
            source = o.optString("source"),
            rows = names("rows"),
            columns = names("columns"),
            values = values,
            filters = names("filters"),
            enableShowDetails = o.optBoolean("enableShowDetails", true),
        )
    }

    /** `pivot.fields`' answer: the source fields in order. */
    fun fields(result: Any?): List<Field> {
        val a = (result as? JSONObject)?.optJSONArray("fields") ?: return emptyList()
        return List(a.length()) { i ->
            val f = a.getJSONObject(i)
            val areas = f.optJSONArray("areas")?.let { list -> List(list.length()) { list.getString(it) } }.orEmpty()
                .mapNotNull { id -> area(id) }.toSet()
            Field(f.getString("name"), f.optBoolean("numeric"), f.optBoolean("date"), areas)
        }
    }

    /** An area by GridCraft's name for it (`rows`, `row`, `cols`, `data`, …). */
    fun area(id: String): Area? = when (id.lowercase()) {
        "rows", "row" -> Area.ROWS
        "columns", "column", "cols" -> Area.COLUMNS
        "values", "value", "data" -> Area.VALUES
        "filters", "filter" -> Area.FILTERS
        else -> null
    }

    // The panel's commands: each one undo step, `pivot` named every time.

    fun create(source: String, replace: Boolean = false): JSONObject =
        JSONObject().put("source", source).put("destination", "new").apply { if (replace) put("replace", true) }

    fun add(pivot: String, field: String, area: Area): JSONObject =
        JSONObject().put("pivot", pivot).put("field", field).put("area", area.id)

    /** [area] null removes the field from every area it is in: one command, one undo step. */
    fun remove(pivot: String, field: String, area: Area?): JSONObject =
        JSONObject().put("pivot", pivot).put("field", field).apply { area?.let { put("area", it.id) } }

    fun move(pivot: String, field: String, from: Area, to: Area, position: Int? = null): JSONObject =
        JSONObject().put("pivot", pivot).put("field", field).put("from", from.id).put("to", to.id).apply { position?.let { put("position", it) } }

    fun aggregate(pivot: String, caption: String, func: Func): JSONObject =
        JSONObject().put("pivot", pivot).put("field", caption).put("func", func.id)

    fun named(pivot: String): JSONObject = JSONObject().put("pivot", pivot)

    /** Show Details: the source records behind a value cell ([cell], A1), on a new sheet. */
    fun showDetails(cell: String): JSONObject = JSONObject().put("cell", cell)

    /** Whether Show Details is allowed on this PivotTable. */
    fun options(pivot: String, enableShowDetails: Boolean): JSONObject = JSONObject().put("pivot", pivot).put("enableShowDetails", enableShowDetails)

    fun changeSource(pivot: String, source: String): JSONObject = JSONObject().put("pivot", pivot).put("source", source)

    /** The same command, now allowed to replace the cells under the report (after the user agreed). */
    fun replacing(params: JSONObject): JSONObject = JSONObject(params.toString()).put("replace", true)

    /** What a refusal's `reason` means to the screen (editing-commands.md "Refusals"). */
    enum class Refusal {
        /** Ask "Replace the data?", then send the same command with `replace: true`. */
        REPLACE,

        /** The report has no room here: another PivotTable, a table, its source, or the sheet's edge. */
        NO_ROOM,
        NO_SOURCE,
        TOO_LARGE,
        GONE,
        BAD_FIELD,
        TOO_MANY_FIELDS,
        PROTECTED,

        /** Anything else: show GridCraft's message. */
        OTHER,
    }

    fun refusal(reason: String?): Refusal = when (reason) {
        "would_overwrite" -> Refusal.REPLACE
        "overlaps_pivot", "overlaps_table", "overlaps_source", "no_room" -> Refusal.NO_ROOM
        "no_source" -> Refusal.NO_SOURCE
        "source_too_large" -> Refusal.TOO_LARGE
        "no_pivot" -> Refusal.GONE
        "bad_field", "bad_area" -> Refusal.BAD_FIELD
        "too_many_fields" -> Refusal.TOO_MANY_FIELDS
        "protected" -> Refusal.PROTECTED
        else -> Refusal.OTHER
    }
}
