package com.usesenko.app.ui.chat.core

/**
 * Detects "select a span, type over it" in the composer, the trigger for
 * learning a voice-dictation correction.
 *
 * Purely structural: the previous value must have had a non-empty selection
 * and the new text must equal the old one with exactly that span swapped for
 * different, non-blank text. Plain typing is append-only and never matches;
 * deletion carries nothing to learn. Whether the swap is a real correction is
 * decided later by the recorder (phonetic similarity, length ratio).
 */
internal object SelectionEdit {

    /** What was replaced and what replaced it. */
    data class Replacement(val before: String, val after: String)

    /**
     * @param selectionStart / [selectionEnd] the previous selection, in either
     *   order (a backwards drag reports start > end).
     */
    fun replacement(previousText: String, selectionStart: Int, selectionEnd: Int, nextText: String): Replacement? {
        val from = minOf(selectionStart, selectionEnd)
        val to = maxOf(selectionStart, selectionEnd)
        if (from < 0 || to > previousText.length || from >= to) return null
        val before = previousText.substring(from, to)
        if (before.isBlank()) return null
        val head = previousText.substring(0, from)
        val tail = previousText.substring(to)
        // The untouched text around the span must survive unchanged.
        if (!nextText.startsWith(head) || !nextText.endsWith(tail)) return null
        val insertedEnd = nextText.length - tail.length
        if (insertedEnd < head.length) return null
        val after = nextText.substring(head.length, insertedEnd)
        if (after.isBlank() || after == before) return null
        return Replacement(before, after)
    }
}
