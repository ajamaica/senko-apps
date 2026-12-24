package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject

/**
 * Reuse Slides: the picked presentation's slides (`slide.reuseList`) and the import that inserts the ticked ones
 * (`slide.reuse`). A query's input is capped at 16 MiB of JSON, so a file over [MAX_BYTES] is refused before it is
 * encoded. Pure; iOS twin: SlideReuse.swift.
 */
object SlideReuse {
    const val MAX_BYTES = 10L * 1024 * 1024

    data class Slide(val index: Int, val title: String, val hidden: Boolean)

    fun fits(bytes: Long): Boolean = bytes <= MAX_BYTES

    fun listQuery(name: String, data: String): JSONObject = JSONObject().put("name", name).put("data", data)

    /** The slides of a `slide.reuseList` answer, in the file's order. */
    fun slides(answer: Any?): List<Slide> {
        val list = (answer as? JSONObject)?.optJSONArray("slides") ?: return emptyList()
        return (0 until list.length()).mapNotNull { i ->
            val e = list.optJSONObject(i) ?: return@mapNotNull null
            val index = (e.opt("index") as? Number)?.toInt() ?: return@mapNotNull null
            Slide(index, e.opt("title") as? String ?: "", e.opt("hidden") == true)
        }
    }

    /** "N. title" as the checklist shows a slide. */
    fun row(slide: Slide): String = "${slide.index + 1}. ${slide.title}".trimEnd()

    /** The `slide.reuse` import's params: the ticked slides in the file's order. */
    fun params(ticked: Set<Int>, keepFormatting: Boolean): JSONObject =
        JSONObject().put("slides", JSONArray(ticked.sorted())).put("keepFormatting", keepFormatting)
}

/**
 * Compare's review (`review.revisions`): the differences with the picked file, and the commands that take or drop them.
 * Pure; iOS twin: SlideCompare.swift.
 */
object SlideCompare {
    enum class Kind { INSERTED, DELETED, CHANGED }

    /** [index] is the change's place in the list (what accept and reject take); [slide] the slide's index, [number] the one shown. */
    data class Change(val index: Int, val kind: Kind, val slide: Int, val number: Int, val details: List<String>)

    /** At most this many detail lines show under a change. */
    const val DETAIL_LINES = 3

    /** The changes of a `review.revisions` answer; an error or no comparison is none. An unknown kind reads as changed. */
    fun changes(answer: Any?): List<Change> {
        val list = (answer as? JSONObject)?.optJSONArray("changes") ?: return emptyList()
        return (0 until list.length()).mapNotNull { i ->
            val e = list.optJSONObject(i) ?: return@mapNotNull null
            val kind = when (e.opt("kind") as? String) { "inserted" -> Kind.INSERTED; "deleted" -> Kind.DELETED; else -> Kind.CHANGED }
            val slide = (e.opt("slide") as? Number)?.toInt() ?: 0
            val details = e.optJSONArray("details")?.let { d -> (0 until d.length()).mapNotNull { d.opt(it) as? String } }.orEmpty()
            Change(i, kind, slide, (e.opt("number") as? Number)?.toInt() ?: (slide + 1), details.take(DETAIL_LINES))
        }
    }

    fun one(index: Int): JSONObject = JSONObject().put("index", index)
    fun all(): JSONObject = JSONObject().put("all", true)
}

/**
 * The file picker's types by what it picks for: a presentation (.pptx and its kin, and Senko's own .deckcraft, which
 * providers give as plain bytes) for Reuse Slides, Compare and Browse for Themes; anything for the media imports.
 */
object SlidePresentationFiles {
    /** Reuse Slides' pick: the file is read and listed before `slide.reuse` imports it. */
    const val REUSE = "slide.reuseList"
    const val COMPARE = "review.compare"
    const val THEME = "design.browseTheme"

    val PRESENTATIONS = listOf(
        "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "application/vnd.openxmlformats-officedocument.presentationml.template",
        "application/vnd.openxmlformats-officedocument.presentationml.slideshow",
        "application/octet-stream",
    )

    fun types(id: String): Array<String> = if (id in setOf(REUSE, COMPARE, THEME)) PRESENTATIONS.toTypedArray() else arrayOf("*/*")
}
