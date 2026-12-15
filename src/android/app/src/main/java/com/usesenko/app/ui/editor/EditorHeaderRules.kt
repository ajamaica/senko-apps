package com.usesenko.app.ui.editor

import com.usesenko.app.R

/** One trailing header button of a Senko editor (Photos, Videos). Twin of iOS `EditorHeaderItem`. */
enum class EditorHeaderItem { UNDO, REDO, ASK, SHARE, MORE }

/**
 * The editor header's rules, pure so they are unit-tested. Twin of iOS `EditorHeaderRules`; Photos' `ImagesChrome`
 * delegates here.
 *
 * Done leads; the items trail as 48dp buttons side by side (no gaps) in one capsule ([EditorHeaderCapsule], a surface
 * pill with [CAPSULE_INSET_DP] inside each end, as iOS). Every item stays in the bar from
 * [redoMinWidthDp] up; narrower, Redo moves into ⋯. Share never leaves the bar. Done shows its label only where it fits
 * beside the trailing buttons ([doneShowsLabel]), else only its checkmark (described "Done"). Measured on the API 34
 * emulator (ImagesAskFlowTest.headerFits*, FITREPORT): the editor's 12dp margins, 48dp IconButtons, and Done's
 * TextButton = 12dp padding + 18dp check + 6dp + label + 12dp padding (at least the button's 58dp). Unlike iOS, the row
 * never folds its trailing part, so the gap is only room. The width is the editor pane's width (no inset step).
 */
object EditorHeaderRules {
    /** The editor's side margins (each side). */
    const val MARGIN_DP = 12
    /** One trailing button (and Done's checkmark-only button): a 48dp target. */
    const val SLOT_DP = 48
    /** The least room kept between Done and the trailing buttons. */
    const val GAP_DP = 8
    /** The trailing capsule's inset inside each end, before the first and after the last button. */
    const val CAPSULE_INSET_DP = 4
    /** Done's TextButton beyond its label: the padding, the checkmark and the space after it. */
    const val DONE_CHROME_DP = 48f
    /** A Material TextButton is at least this wide. */
    const val DONE_MIN_DP = 58f
    /** The longest title a rename keeps. */
    const val TITLE_LIMIT = 80

    /** Narrower than this, Redo moves into ⋯: Done's checkmark, the gap and the capsule of [itemCount] items need it. 5 → 328, 4 → 280. */
    fun redoMinWidthDp(itemCount: Int): Int = 2 * MARGIN_DP + SLOT_DP + GAP_DP + trailingWidth(itemCount)

    /** The items in the bar at [widthDp]: [all] from `redoMinWidthDp(all.size)` up, else [all] without Redo. */
    fun items(all: List<EditorHeaderItem>, widthDp: Int): List<EditorHeaderItem> =
        if (widthDp >= redoMinWidthDp(all.size)) all else all.filter { it != EditorHeaderItem.REDO }

    /** The trailing capsule's width for [count] items: the buttons and the capsule's inset at each end. */
    fun trailingWidth(count: Int): Int = count * SLOT_DP + 2 * CAPSULE_INSET_DP

    /** The labelled Done's width for a label [labelDp] wide. */
    fun doneWidth(labelDp: Float): Float = maxOf(DONE_MIN_DP, labelDp + DONE_CHROME_DP)

    /**
     * Whether Done shows its label at [widthDp]: margins + labelled Done + gap + the trailing capsule fit. [labelDp]: the
     * localized "Done" measured in the button's font (labelLarge, semibold; the screen measures it). [itemCount]: the full
     * item list, Redo included; below `redoMinWidthDp(itemCount)` the bar holds one fewer (Redo is in ⋯).
     */
    fun doneShowsLabel(widthDp: Int, labelDp: Float, itemCount: Int): Boolean {
        val shown = if (widthDp >= redoMinWidthDp(itemCount)) itemCount else itemCount - 1
        return 2 * MARGIN_DP + doneWidth(labelDp) + GAP_DP + trailingWidth(shown) <= widthDp
    }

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
