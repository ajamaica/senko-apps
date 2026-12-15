package com.usesenko.app.office.sheets

import org.json.JSONArray

/**
 * R5 wave 2: the chart types Insert › Chart and Change Type offer, as `insert.chart`'s `type` and `subtype`
 * (editing-commands.md "Charts"). The recommendations (`insert.chartRecommendations`) come first, then the main types
 * they didn't name. No Android types (JVM tests).
 */
object SheetChartTypes {
    /**
     * One choice: GridCraft's [type] and [subtype], and [label] (the engine's English, shown only for a type the app has
     * no name for).
     */
    data class Type(val type: String, val subtype: String? = null, val label: String? = null) {
        /** The same chart whatever the label; "clustered" is GridCraft's default subtype, so `column` = `column/clustered`. */
        val key: String get() = type + "/" + (subtype?.takeUnless { it == "clustered" } ?: "")
    }

    /** The main types, when the engine recommends none (and after the ones it does). */
    val MAIN = listOf(
        Type("column", "clustered"), Type("bar", "clustered"), Type("line"), Type("line", "markers"), Type("pie"),
        Type("doughnut"), Type("area"), Type("scatter"), Type("radar"),
    )

    /** `insert.chartRecommendations`' result: `[{type, subtype, label}]`, best first; a malformed entry is skipped. */
    fun recommendations(result: Any?): List<Type> {
        val a = result as? JSONArray ?: return emptyList()
        val out = ArrayList<Type>()
        for (i in 0 until a.length()) {
            val o = a.optJSONObject(i) ?: continue
            val type = o.optString("type").takeIf { it.isNotEmpty() } ?: continue
            out += Type(type, o.optString("subtype").ifEmpty { null }, o.optString("label").ifEmpty { null })
        }
        return out
    }

    /** The recommendations, then the main types not among them. */
    fun merge(recommended: List<Type>): List<Type> {
        val seen = recommended.map { it.key }.toHashSet()
        return recommended + MAIN.filter { seen.add(it.key) }
    }
}
