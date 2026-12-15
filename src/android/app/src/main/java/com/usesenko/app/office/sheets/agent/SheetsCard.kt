package com.usesenko.app.office.sheets.agent

import com.usesenko.app.office.core.DocsCard
import com.usesenko.app.office.sheets.SheetFiles
import com.usesenko.app.office.sheets.core.SheetRange
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import org.json.JSONArray
import org.json.JSONObject

/**
 * The `spreadsheet` card (src/shared/sheets/agent.md "The card"): the fence `senko-sheets` prints after a create, an
 * edit or an export, and its parsing. The model pastes it, so the body is untrusted text, parsed by the rules of the
 * `document` card: one JSON object of at most 4 KiB, `v` absent or 1, unknown keys ignored.
 *
 * ```spreadsheet
 * {"v":1,"path":"/var/senko/shared/Documents/Budget.xlsx","title":"Budget","sheets":3,"sheet":"Data","range":"A1:D5","preview":[["Month","Sales"],["Jan","1,200"]]}
 * ```
 *
 * `path` is required: a `.xlsx`, `.xlsm` or `.csv` directly in Documents. `title` falls back to the file's stem.
 * `sheets`, `sheet` and `range` are optional; `preview` is at most [MAX_ROWS] rows of [MAX_COLS] display texts, each at
 * most [MAX_CELL] characters. Tapping the card opens the file in Sheets at `sheet`.
 */
object SheetsCard {
    const val LANGUAGE = "spreadsheet"
    const val MAX_BYTES = 4096
    const val MAX_ROWS = 5
    const val MAX_COLS = 4
    const val MAX_CELL = 40
    const val MAX_TITLE = 120
    const val MAX_SHEET = 120
    const val FOLDER = "/var/senko/shared/Documents/"

    data class Card(val path: String, val title: String, val sheets: Int?, val sheet: String?, val range: String?, val preview: List<List<String>>) {
        val fileName: String get() = path.substring(FOLDER.length)
    }

    // The fence

    /** The whole fence, keys in the order v, path, title, sheets, sheet, range, preview; the preview goes to fit 4 KiB. */
    fun fence(card: Card): String {
        val body = json(card, withPreview = true).takeIf { it.toByteArray(Charsets.UTF_8).size <= MAX_BYTES } ?: json(card, withPreview = false)
        return "```$LANGUAGE\n$body\n```"
    }

    private fun json(card: Card, withPreview: Boolean): String {
        val json = StringBuilder("{\"v\":1,\"path\":\"").append(DocsCard.quoted(card.path)).append('"')
        json.append(",\"title\":\"").append(DocsCard.quoted(title(card.title, card.path))).append('"')
        card.sheets?.let { json.append(",\"sheets\":").append(it) }
        card.sheet?.let { json.append(",\"sheet\":\"").append(DocsCard.quoted(DocsCard.cut(it, MAX_SHEET))).append('"') }
        card.range?.let { json.append(",\"range\":\"").append(DocsCard.quoted(it)).append('"') }
        if (withPreview && card.preview.isNotEmpty()) {
            json.append(",\"preview\":[")
            card.preview.take(MAX_ROWS).forEachIndexed { r, row ->
                if (r > 0) json.append(',')
                json.append('[')
                row.take(MAX_COLS).forEachIndexed { c, cell ->
                    if (c > 0) json.append(',')
                    json.append('"').append(DocsCard.quoted(cellText(cell))).append('"')
                }
                json.append(']')
            }
            json.append(']')
        }
        return json.append('}').toString()
    }

    private fun title(title: String, path: String): String =
        DocsCard.trimmed(DocsCard.cut(DocsCard.trimmed(title), MAX_TITLE)).ifEmpty { stem(path.substringAfterLast('/')) }

    /** A preview cell as written: at most [MAX_CELL] characters (a longer one keeps 39 and ends in `…`, as the engine's). */
    fun cellText(text: String): String =
        if (text.codePointCount(0, text.length) <= MAX_CELL) text else DocsCard.cut(text, MAX_CELL - 1) + "…"

    fun stem(name: String): String = if (SheetFiles.isSheet(name)) name.substringBeforeLast('.') else name

    // Parsing

    /** The card, or null when the body breaks a rule (it then renders as a code block). */
    fun parse(body: String): Card? {
        if (body.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
        val obj = try {
            Json.parseToJsonElement(body) as? JsonObject
        } catch (e: Exception) {
            null
        } ?: return null
        obj["v"]?.let { v ->
            if (v !is JsonPrimitive || v.isString || v.booleanOrNull != null || v.doubleOrNull != 1.0) return null
        }
        val path = string(obj["path"]) ?: return null
        if (fileName(path) == null) return null
        val title = string(obj["title"])?.let { DocsCard.cut(DocsCard.trimmed(it), MAX_TITLE) }.orEmpty().ifEmpty { stem(path.substring(FOLDER.length)) }
        // The parsing rules of src/shared/blocks/spreadsheet/README.md (iOS parses by the same ones).
        val sheet = string(obj["sheet"])?.let { DocsCard.cut(it, MAX_SHEET) }?.takeIf { it.isNotEmpty() }
        val sheets = (obj["sheets"] as? JsonPrimitive)
            ?.takeIf { !it.isString && it.booleanOrNull == null && Regex("[0-9]+").matches(it.content) }
            ?.longOrNull?.takeIf { it in 0..MAX_SHEETS }?.toInt()
        val range = string(obj["range"])?.takeIf { it.toByteArray(Charsets.UTF_8).size <= 32 && SheetRange.fromA1(it) != null }
        val rows = obj["preview"]?.let { it as? JsonArray ?: return null }.orEmpty()
        // A row that isn't an array makes the block invalid; a cell that isn't a string reads as empty.
        if (rows.any { it !is JsonArray }) return null
        val preview = rows.take(MAX_ROWS).map { row ->
            (row as JsonArray).take(MAX_COLS).map { cell -> string(cell)?.let { DocsCard.cut(it, MAX_CELL) }.orEmpty() }
        }
        return Card(path, title, sheets, sheet, range, preview)
    }

    private const val MAX_SHEETS = 10_000L

    private fun string(element: kotlinx.serialization.json.JsonElement?): String? =
        (element as? JsonPrimitive)?.takeIf { it.isString }?.content

    /** The file name of a card path, or null when the path isn't a spreadsheet directly in the Documents folder. */
    fun fileName(path: String): String? {
        if (!path.startsWith(FOLDER)) return null
        val name = path.substring(FOLDER.length)
        if (name.contains('/') || name.contains('\u0000') || name.startsWith(".") || !SheetFiles.isSheet(name)) return null
        val stem = stem(name)
        return if (stem.isEmpty() || stem == "." || stem == "..") null else name
    }

    // From the engine's replies

    /** A card from `summarize` (agent.md): `sheetCount`, and `preview`'s `name`, `range` and `cells` when a cell changed. */
    fun fromSummary(path: String, title: String, summary: JSONObject?, sheets: Int? = null): Card {
        val preview = summary?.optJSONObject("preview")
        return Card(
            path, title,
            summary?.optInt("sheetCount", 0)?.takeIf { it > 0 } ?: sheets,
            preview?.optString("name")?.takeIf { it.isNotEmpty() },
            preview?.optString("range")?.takeIf { it.isNotEmpty() },
            grid(preview?.optJSONArray("cells")),
        )
    }

    /** A card from a `read` in `grid` format (export's card: the first sheet's first rows). */
    fun fromRead(path: String, title: String, read: JSONObject?, sheets: Int?): Card = Card(
        path, title, sheets,
        read?.optString("name")?.takeIf { it.isNotEmpty() },
        read?.optString("range")?.takeIf { it.isNotEmpty() && !read.isNull("range") },
        grid(read?.optJSONArray("cells")),
    )

    private fun grid(cells: JSONArray?): List<List<String>> {
        cells ?: return emptyList()
        return (0 until minOf(cells.length(), MAX_ROWS)).mapNotNull { r ->
            val row = cells.optJSONArray(r) ?: return@mapNotNull null
            (0 until minOf(row.length(), MAX_COLS)).map { c -> row.opt(c)?.takeIf { it != JSONObject.NULL }?.toString().orEmpty() }
        }
    }
}
