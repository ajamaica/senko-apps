package com.usesenko.app.ui.chat.core

/**
 * Pure text rules for things that get spliced into the composer or into a
 * prompt.
 */
internal object ComposerText {

    /**
     * The draft after "Add to input" appends [snippet], or null when the
     * trimmed snippet is empty (leave the draft alone).
     *
     * Only the SNIPPET is trimmed. The draft comes back byte-for-byte — a
     * trailing newline the user just typed is a paragraph break, not noise —
     * and a separator space is added only when the draft does not already end
     * in whitespace. A whitespace-only draft counts as empty. Mirrors iOS
     * e6c0ace6a.
     */
    fun appendSnippet(draft: String, snippet: String): String? {
        val piece = snippet.trim()
        if (piece.isEmpty()) return null
        if (draft.isBlank()) return "$piece "
        val gap = if (draft.last().isWhitespace()) "" else " "
        return "$draft$gap$piece "
    }

    /** ASCII characters that could close a quoted list item and start an instruction. */
    private val asciiBreakers = Regex("[\"'\\[\\]{};\\\\]")

    /** Curly and CJK quote marks a model reads as quoting just like ASCII ones. */
    private val quoteLookalikes = Regex("[\\u2018\\u2019\\u201C\\u201D\\u300C\\u300D\\u300E\\u300F]")

    /** Invisible format and bidi controls (RLO, ZWJ, …). */
    private val formatControls = Regex("\\p{Cf}")

    /**
     * Every whitespace run, including the line/paragraph separators and NBSP
     * that plain `\s` (no UNICODE_CHARACTER_CLASS) misses.
     */
    private val anyWhitespace = Regex("[\\s\\p{Z}\\u0085\\u2028\\u2029]+")

    /**
     * User-authored text (group names, descriptions) made safe to sit inside
     * the title prompt's `"name" — desc; …` list, cut to [max] characters.
     *
     * Characters that could break out of the list are REPLACED BY SPACES rather
     * than escaped, so the model can echo the name back and it still matches
     * the real folder after trim + case-fold.
     */
    fun promptSafe(raw: String, max: Int): String {
        val flattened = raw
            .replace(asciiBreakers, " ")
            .replace(quoteLookalikes, " ")
            .replace(formatControls, "")
            .replace(anyWhitespace, " ")
            .trim()
        // Trim again: the cut can end on a space, and matching compares trimmed values.
        return flattened.take(max).trim()
    }
}
