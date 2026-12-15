package com.usesenko.app.office.editor

/** Case-insensitive matching and the next / previous match from the caret, wrapping around. */
object OfficeFind {
    fun matches(text: CharSequence, query: String): List<IntRange> {
        if (query.isEmpty()) return emptyList()
        val string = text.toString()
        val result = mutableListOf<IntRange>()
        var from = 0
        while (true) {
            val at = string.indexOf(query, from, ignoreCase = true)
            if (at < 0) break
            result.add(at until at + query.length)
            from = at + query.length
        }
        return result
    }

    /**
     * The [matches] Replace may change: inside [text], and never over a
     * paragraph mark or an object (U+FFFC), which belong to the document's
     * structure rather than its words. Sorted, without overlaps.
     */
    fun replaceable(text: CharSequence, matches: List<IntRange>): List<IntRange> {
        val result = mutableListOf<IntRange>()
        for (match in matches.sortedBy { it.first }) {
            if (match.isEmpty() || match.first < 0 || match.last >= text.length) continue
            if (result.isNotEmpty() && match.first <= result.last().last) continue
            if ((match.first..match.last).any { text[it] == '\n' || text[it] == OBJECT }) continue
            result.add(match)
        }
        return result
    }

    /**
     * Where each of [ranges] (sorted, as [replaceable] gives them) lies once
     * every one is replaced by [replacement]: the earlier replacements shift the later ones.
     */
    fun replaced(ranges: List<IntRange>, replacement: String): List<IntRange> {
        var shift = 0
        return ranges.map { range ->
            val start = range.first + shift
            shift += replacement.length - (range.last - range.first + 1)
            start until start + replacement.length
        }
    }

    /** What Replace may insert: no paragraph marks or objects. */
    fun replacementText(string: String): String = string.filter { it != '\n' && it != '\r' && it != OBJECT }

    private const val OBJECT = '\uFFFC'

    fun atOrAfter(matches: List<IntRange>, caret: Int): Int = matches.indexOfFirst { it.first >= caret }.let { if (it < 0) 0 else it }
    fun after(matches: List<IntRange>, caret: Int): Int = matches.indexOfFirst { it.first > caret }.let { if (it < 0) 0 else it }
    fun before(matches: List<IntRange>, caret: Int): Int = matches.indexOfLast { it.first < caret }.let { if (it < 0) matches.lastIndex else it }
}
