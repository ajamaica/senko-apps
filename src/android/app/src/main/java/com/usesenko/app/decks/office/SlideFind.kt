package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject

/**
 * Find and Replace's data: the `ui.find` query's matches, the row each shows and the `text.replace` params that replace
 * one match or all of them. Pure; iOS twin: SlideFind.swift.
 */
object SlideFind {
    /** The results refresh this long after the last change to the text or the toggles. */
    const val DEBOUNCE_MS = 250L

    /**
     * One match: [slide] is the slide's index, [number] the number it shows; [shape] and [cell] are as the engine gave
     * them (a number or JSON null, a `[row, column]` pair or JSON null) and go back to it untouched in `at`.
     */
    data class Match(
        val slide: Int, val number: Int, val shape: Any, val cell: Any, val para: Int, val start: Int, val end: Int,
        val notes: Boolean, val before: String, val match: String, val after: String,
    ) {
        /** Where this match is, for a row's key and for telling the current row after a refresh. */
        val place: String get() = "$slide:$shape:$cell:$para:$start:$end:$notes"
    }

    /** A row's line: [text] is before + match + after, the match at [start] until [end] (emphasised by the view). */
    data class Line(val text: String, val start: Int, val end: Int)

    fun query(text: String, matchCase: Boolean, wholeWords: Boolean): JSONObject =
        JSONObject().put("text", text).put("matchCase", matchCase).put("wholeWords", wholeWords)

    /** The matches of a `ui.find` answer; anything that is not a match object with its numbers is left out. */
    fun matches(answer: Any?): List<Match> {
        val list = answer as? JSONArray ?: return emptyList()
        return (0 until list.length()).mapNotNull { i ->
            val e = list.optJSONObject(i) ?: return@mapNotNull null
            fun int(key: String) = (e.opt(key) as? Number)?.toInt()
            val slide = int("slide") ?: return@mapNotNull null
            Match(
                slide, int("number") ?: (slide + 1), e.opt("shape") ?: JSONObject.NULL, e.opt("cell") ?: JSONObject.NULL,
                int("para") ?: 0, int("start") ?: return@mapNotNull null, int("end") ?: return@mapNotNull null,
                e.opt("notes") == true, e.opt("before") as? String ?: "", e.opt("match") as? String ?: "", e.opt("after") as? String ?: "",
            )
        }
    }

    /** One string in reading order with the match's range, so the row is one run of text in either direction. */
    fun line(match: Match): Line {
        // A line break in the surroundings would split the row; the row shows one line.
        val before = match.before.replace('\n', ' ')
        val found = match.match.replace('\n', ' ')
        return Line(before + found + match.after.replace('\n', ' '), before.length, before.length + found.length)
    }

    /** The match Replace acts on: the current row's when it is still there, else the first. */
    fun target(matches: List<Match>, current: String?): Match? = matches.firstOrNull { it.place == current } ?: matches.firstOrNull()

    /** `text.replace` for [only] (its place copied into `at`), or for every match when null. An empty [with] deletes the text. */
    fun replace(text: String, with: String, matchCase: Boolean, wholeWords: Boolean, only: Match?): JSONObject {
        val params = query(text, matchCase, wholeWords).put("with", with)
        if (only != null) {
            params.put("at", JSONObject().put("slide", only.slide).put("shape", only.shape).put("cell", only.cell)
                .put("para", only.para).put("start", only.start).put("end", only.end))
        }
        return params
    }
}
