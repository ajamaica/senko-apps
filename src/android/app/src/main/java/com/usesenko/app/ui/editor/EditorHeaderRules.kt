package com.usesenko.app.ui.editor

import com.usesenko.app.R

/** An editor's save state and its project's name, pure so they are unit-tested. The bar itself is the shell's
 *  (ui/shell/ShellBar.kt). iOS twin: `EditorHeaderRules`; Photos' `ImagesChrome` delegates here. */
object EditorHeaderRules {
    /** The longest title a rename keeps. */
    const val TITLE_LIMIT = 80

    /** String resource for `Saved`, `Editing…` or `Not saved`. */
    fun saveState(busy: Boolean, saved: Boolean, failed: Boolean): Int = when {
        failed -> R.string.editor_not_saved
        busy || !saved -> R.string.editor_editing
        else -> R.string.editor_saved
    }

    /**
     * The trimmed title cut to [limit] characters (no cut when null), or null when nothing is left to name the project.
     * A character is a grapheme ([graphemes]): the cut never splits an emoji, a flag or an accented letter.
     */
    fun validTitle(raw: String, limit: Int? = TITLE_LIMIT): String? =
        raw.trim().let { if (limit != null) cut(it, limit).trimEnd() else it }.takeIf { it.isNotEmpty() }

    /** [text]'s first [limit] graphemes (all of it when shorter). */
    fun cut(text: String, limit: Int): String {
        val parts = graphemes(text)
        return if (parts.size <= limit) text else parts.take(limit).joinToString("")
    }

    /**
     * [text] split into user-perceived characters, the same on the JVM and every Android version (java.text.BreakIterator
     * keeps a ZWJ family together only from JDK 20). Joins: CR LF; combining marks, variation selectors, ZWJ and what
     * follows it, emoji skin tones, tag characters (subdivision flags), Hangul vowel/trailing jamo, and regional
     * indicators in pairs (country flags).
     */
    fun graphemes(text: String): List<String> {
        val parts = mutableListOf<StringBuilder>()
        var previous = -1
        var regional = 0
        var index = 0
        while (index < text.length) {
            val code = text.codePointAt(index)
            val joins = previous >= 0 && when {
                previous == 0x0D && code == 0x0A -> true
                previous == 0x200D -> true
                code == 0x200D -> true
                code in 0xFE00..0xFE0F || code in 0xE0100..0xE01EF -> true
                code in 0x1F3FB..0x1F3FF -> true
                code in 0xE0020..0xE007F -> true
                code in 0x1160..0x11FF || code in 0xD7B0..0xD7FF -> true
                code in 0x1F1E6..0x1F1FF && regional % 2 == 1 -> true
                else -> when (Character.getType(code).toByte()) {
                    Character.NON_SPACING_MARK, Character.ENCLOSING_MARK, Character.COMBINING_SPACING_MARK -> true
                    else -> false
                }
            }
            regional = if (code in 0x1F1E6..0x1F1FF) (if (joins) regional + 1 else 1) else 0
            if (joins) parts.last().appendCodePoint(code) else parts.add(StringBuilder().appendCodePoint(code))
            previous = code
            index += Character.charCount(code)
        }
        return parts.map { it.toString() }
    }
}
