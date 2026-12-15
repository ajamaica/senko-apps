package com.usesenko.app.ui.chat.core

/**
 * Pure rules of the composer's @-file picker: where the active `@token`
 * starts, how a chosen path replaces it, and how the keyboard highlight
 * moves. Mirrors iOS `updateMentionMenuState` / `selectMention`.
 */
internal object MentionMenuMachine {

    const val NO_ANCHOR = -1

    private const val FULL_WIDTH_AT = '＠'

    private fun isAtSign(c: Char) = c == '@' || c == FULL_WIDTH_AT

    /**
     * Index of the `@` that opens the token the caret is in, or [NO_ANCHOR].
     *
     * The token may not contain whitespace, and the `@` must start the text
     * or follow whitespace — so "foo@bar.com" never opens the picker.
     */
    fun anchorAt(text: String, caret: Int): Int {
        var i = caret.coerceIn(0, text.length) - 1
        while (i >= 0) {
            val c = text[i]
            if (c.isWhitespace()) return NO_ANCHOR
            if (isAtSign(c)) {
                val atWordStart = i == 0 || text[i - 1].isWhitespace()
                return if (atWordStart) i else NO_ANCHOR
            }
            i--
        }
        return NO_ANCHOR
    }

    /** The filter typed so far: from just after [anchor] to the (clamped) caret. */
    fun filterAt(text: String, anchor: Int, caret: Int): String =
        text.substring(anchor + 1, caret.coerceIn(0, text.length))

    /**
     * Replace the token starting at [anchor] (up to the next whitespace) with
     * `@<path> ` and return the new text and the caret just after the space.
     * Null when [anchor] is negative or beyond the end of [text].
     *
     * Known bug, kept on purpose (pinned by MentionMenuMachineTest): an
     * anchor EQUAL to the text length passes the guard, and the suffix read
     * then throws StringIndexOutOfBoundsException.
     */
    fun insertPath(text: String, anchor: Int, path: String): Pair<String, Int>? {
        if (anchor < 0 || anchor > text.length) return null
        var end = anchor + 1
        while (end < text.length && !text[end].isWhitespace()) end++
        val inserted = "@$path "
        return text.substring(0, anchor) + inserted + text.substring(end) to anchor + inserted.length
    }

    /** Highlight after an Up press, wrapping to the last row; null when empty. */
    fun highlightUp(current: Int, count: Int): Int? =
        if (count <= 0) null else if (current <= 0) count - 1 else current - 1

    /** Highlight after a Down press, wrapping to the first row; null when empty. */
    fun highlightDown(current: Int, count: Int): Int? =
        if (count <= 0) null else if (current >= count - 1) 0 else current + 1

    /** Row Return commits: the highlight when valid, else the top match. */
    fun rowToCommit(current: Int, count: Int): Int = if (current in 0 until count) current else 0
}
