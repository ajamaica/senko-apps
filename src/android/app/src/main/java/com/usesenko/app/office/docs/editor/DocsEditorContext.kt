package com.usesenko.app.office.docs.editor

import org.json.JSONArray
import org.json.JSONObject

/**
 * What the editor's contextual tools need to know about the caret and the view: the `editor` object of WordCraft's
 * inspection (`WD_INSPECT`), read on every refresh. iOS: DocsEditorContext.swift.
 */
data class DocsEditorContext(
    val story: Story = Story.BODY,
    val readMode: Boolean = false,
    /** Non-null while outline view shows. */
    val outline: Outline? = null,
    /** Reading view's text size in percent, its line spacing (null: the document's) and page colour ("none", "sepia", "inverse"). */
    val readTextSize: Int = 100,
    val readLineSpacing: Double? = null,
    val readPageColor: String = "none",
    val trackChanges: Boolean = false,
    val control: Control? = null,
    val chart: Chart? = null,
    val diagram: Diagram? = null,
    /** The selected chart's or diagram's alt text. */
    val objectAlt: String = "",
) {
    enum class Story { BODY, HEADER, FOOTER, TEXT_BOX }

    /** A content control the caret is in or beside. */
    data class Control(
        /** "text", "richText", "checkBox", "dropDown", "comboBox" or "date". */
        val type: String = "",
        val title: String = "",
        val checked: Boolean = false,
        /** What a list control offers, as shown. */
        val items: List<String> = emptyList(),
        val text: String = "",
        /** A date control's date, `YYYY-MM-DD`; empty when none is set. */
        val date: String = "",
        /** A position inside the control, for the commands that fill it in. */
        val at: DocsPos? = null,
    ) {
        val isList: Boolean get() = type == "dropDown" || type == "comboBox"
    }

    data class Series(val name: String, val values: List<Double?>)

    data class Chart(
        val type: String = "column",
        val title: String = "",
        /** "right", "left", "top", "bottom"; null for none. */
        val legend: String? = null,
        val dataLabels: Boolean = false,
        val categories: List<String> = emptyList(),
        val series: List<Series> = emptyList(),
    )

    data class DiagramItem(val text: String, val level: Int)

    data class Diagram(val layout: String = "basicList", val colors: String = "accent1", val items: List<DiagramItem> = emptyList())

    /** Outline view's own state: the deepest level shown (null: all). */
    data class Outline(val showLevel: Int? = null, val firstLineOnly: Boolean = false)

    companion object {
        private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key)
        private fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }

        fun from(json: JSONObject?): DocsEditorContext {
            if (json == null) return DocsEditorContext()
            val view = json.optJSONObject("view")
            val read = view?.optJSONObject("read")
            val outline = if (view?.text("mode") == "outline") {
                val state = view.optJSONObject("outline")
                Outline((state?.opt("showLevel") as? Number)?.toInt()?.takeIf { it > 0 }, state?.optBoolean("firstLineOnly") ?: false)
            } else null
            val control = json.optJSONObject("control")?.let { found ->
                Control(
                    type = found.optString("type"), title = found.optString("title"), checked = found.optBoolean("checked"),
                    items = found.optJSONArray("items").objects().map { it.optString("display") },
                    text = if (found.optBoolean("showingPlaceholder")) "" else found.optString("text"),
                    date = (found.text("date") ?: "").take(10), at = DocsPos.from(found.optJSONObject("at")),
                )
            }
            val obj = json.optJSONObject("object")
            val chart = obj?.optJSONObject("chart")?.let { found ->
                val categories = found.optJSONArray("categories")
                Chart(
                    type = found.text("type") ?: "column", title = found.text("title") ?: "", legend = found.text("legend"),
                    dataLabels = found.optBoolean("dataLabels"),
                    categories = if (categories == null) emptyList() else (0 until categories.length()).map { categories.optString(it) },
                    series = found.optJSONArray("series").objects().map { series ->
                        val values = series.optJSONArray("values")
                        Series(series.optString("name"), if (values == null) emptyList() else (0 until values.length()).map { (values.opt(it) as? Number)?.toDouble() })
                    },
                )
            }
            val diagram = obj?.optJSONObject("smartArt")?.let { found ->
                Diagram(found.text("layout") ?: "basicList", found.text("colors") ?: "accent1",
                    found.optJSONArray("items").objects().map { DiagramItem(it.optString("text"), it.optInt("level")) })
            }
            return DocsEditorContext(
                story = when (json.text("story")) {
                    "header" -> Story.HEADER
                    "footer" -> Story.FOOTER
                    "textBox" -> Story.TEXT_BOX
                    else -> Story.BODY
                },
                readMode = view?.optBoolean("readMode") ?: false, outline = outline,
                readTextSize = (read?.opt("textSize") as? Number)?.toInt() ?: 100,
                readLineSpacing = (read?.opt("lineSpacing") as? Number)?.toDouble(),
                readPageColor = read?.text("pageColor") ?: "none",
                trackChanges = json.optBoolean("trackChanges"), control = control, chart = chart, diagram = diagram,
                objectAlt = obj?.text("alt") ?: "",
            )
        }
    }
}

/** The text the tool forms show and take for a chart's data and a diagram's items. iOS: DocsToolText. */
object DocsToolText {
    /** A chart's data as lines: the categories, comma separated, then one line per series ("name, 1, 2, 3"). */
    fun chartData(chart: DocsEditorContext.Chart): String =
        (listOf(chart.categories.joinToString(", ")) + chart.series.map { series ->
            (listOf(series.name) + series.values.map { it?.let(::number) ?: "" }).joinToString(", ")
        }).joinToString("\n")

    /** `chart.editData`'s `data` from the form's lines; null when there is no category or no series with a number. */
    fun parseChartData(text: String): JSONObject? {
        val lines = text.lines().map { line -> line.split(",").map { it.trim() } }.filter { cells -> cells.any { it.isNotEmpty() } }
        val categories = lines.firstOrNull()?.filter { it.isNotEmpty() }.orEmpty()
        if (categories.isEmpty() || lines.size < 2) return null
        val series = JSONArray()
        for (line in lines.drop(1)) {
            val values = categories.indices.map { index -> line.getOrNull(index + 1)?.replace(" ", "")?.toDoubleOrNull() }
            if (values.all { it == null }) return null
            series.put(JSONObject().put("name", line[0]).put("values", JSONArray(values.map { it ?: JSONObject.NULL })))
        }
        return JSONObject().put("categories", JSONArray(categories)).put("series", series)
    }

    /** A diagram's items, one per line; each "-" in front is one level down. */
    fun diagramItems(items: List<DocsEditorContext.DiagramItem>): String =
        items.joinToString("\n") { "-".repeat(maxOf(0, it.level)) + (if (it.level > 0) " " else "") + it.text }

    /** `smartArt.items`' `items` from the form's lines (text and level); null when there is none. */
    fun parseDiagramItems(text: String): List<DocsEditorContext.DiagramItem>? {
        val items = mutableListOf<DocsEditorContext.DiagramItem>()
        for (raw in text.lines()) {
            var line = raw
            var level = 0
            while (true) {
                line = when {
                    line.startsWith("-") -> line.drop(1)
                    line.startsWith("  ") -> line.drop(2)
                    line.startsWith("\t") -> line.drop(1)
                    else -> break
                }
                level += 1
            }
            val item = line.trim()
            if (item.isEmpty()) continue
            // The first item is always a top one, and an item is at most one level under the one before it.
            val deepest = if (items.isEmpty()) 0 else items.last().level + 1
            items.add(DocsEditorContext.DiagramItem(item, minOf(level, deepest, 7)))
        }
        return items.ifEmpty { null }
    }

    /** A list control's entries, one per line. */
    fun lines(text: String): List<String> = text.lines().map { it.trim() }.filter { it.isNotEmpty() }

    private fun number(value: Double): String =
        if (value == Math.rint(value) && Math.abs(value) < 1e15) value.toLong().toString() else value.toString()
}

/** The find bar's options (WordCraft's `edit.find`, `edit.replace` and `edit.replaceAll` take the same ones). */
data class DocsFindOptions(val matchCase: Boolean = false, val wholeWord: Boolean = false, val wildcards: Boolean = false) {
    val isDefault: Boolean get() = this == DocsFindOptions()

    /** [params] with the options that are on. */
    fun params(params: JSONObject): JSONObject {
        if (matchCase) params.put("matchCase", true)
        if (wholeWord) params.put("wholeWord", true)
        if (wildcards) params.put("wildcards", true)
        return params
    }
}
