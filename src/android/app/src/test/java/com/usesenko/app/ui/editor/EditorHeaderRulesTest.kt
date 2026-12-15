package com.usesenko.app.ui.editor

import com.usesenko.app.R
import com.usesenko.app.images.ui.ImagesChrome
import com.usesenko.app.ui.editor.EditorHeaderItem.MORE
import com.usesenko.app.ui.editor.EditorHeaderItem.REDO
import com.usesenko.app.ui.editor.EditorHeaderItem.SHARE
import com.usesenko.app.ui.editor.EditorHeaderItem.UNDO
import com.usesenko.app.ui.editor.EditorHeaderItem.ASK
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The shared editor header rules (Photos, Videos); twins of iOS `EditorHeaderRulesTests`. */
class EditorHeaderRulesTest {
    private val five = listOf(UNDO, REDO, ASK, SHARE, MORE)
    private val four = listOf(UNDO, REDO, SHARE, MORE)

    /** The rule written out: margins + labelled Done + gap + the capsule (its items and a 4dp inset at each end) ≤ width. */
    private fun formula(width: Int, label: Float, count: Int): Boolean {
        val shown = if (width >= 2 * 12 + 48 + 8 + count * 48 + 2 * 4) count else count - 1
        return 2 * 12 + maxOf(58f, label + 48f) + 8 + shown * 48 + 2 * 4 <= width
    }

    @Test fun redoMinWidthMatchesImages() {
        assertEquals(328, EditorHeaderRules.redoMinWidthDp(5))
        assertEquals(ImagesChrome.REDO_MIN_WIDTH_DP, EditorHeaderRules.redoMinWidthDp(5))
        assertEquals(280, EditorHeaderRules.redoMinWidthDp(4))
        assertEquals(4 * 48 + 2 * 4, EditorHeaderRules.trailingWidth(4))
        // Photos' bar is the kit's at every width.
        for (width in 200..1400) assertEquals("$width", EditorHeaderRules.items(five, width), ImagesChrome.headerItems(width))
    }

    @Test fun fourItemsFoldRedoBelow280() {
        assertEquals(listOf(UNDO, SHARE, MORE), EditorHeaderRules.items(four, 279))
        assertEquals(four, EditorHeaderRules.items(four, 280))
        assertEquals(four, EditorHeaderRules.items(four, 360))
    }

    @Test fun shareNeverFolds() {
        for (width in 100..1400) {
            assertTrue("$width", SHARE in EditorHeaderRules.items(four, width))
            assertTrue("$width", SHARE in EditorHeaderRules.items(five, width))
        }
    }

    @Test fun doneLabelRule() {
        // English "Done" as ImagesHeaderRulesTest takes it.
        assertTrue(EditorHeaderRules.doneShowsLabel(411, ENGLISH_DONE_DP, 4))
        // German "Fertig" on a 360dp phone: no room beside Photos' five items; the four-item bar is what the formula says.
        assertFalse(EditorHeaderRules.doneShowsLabel(360, GERMAN_DONE_DP, 5))
        assertEquals(formula(360, GERMAN_DONE_DP, 4), EditorHeaderRules.doneShowsLabel(360, GERMAN_DONE_DP, 4))
        // Photos' rule is the kit's with five items.
        for (width in 200..1400) for (label in listOf(4f, ENGLISH_DONE_DP, GERMAN_DONE_DP, 56f, 120f)) {
            assertEquals("$width $label", formula(width, label, 5), EditorHeaderRules.doneShowsLabel(width, label, 5))
            assertEquals("$width $label", formula(width, label, 4), EditorHeaderRules.doneShowsLabel(width, label, 4))
            assertEquals("$width $label", ImagesChrome.doneShowsLabel(width, label), EditorHeaderRules.doneShowsLabel(width, label, 5))
        }
    }

    @Test fun validTitle() {
        assertNull(EditorHeaderRules.validTitle("  "))
        assertNull(EditorHeaderRules.validTitle(""))
        assertEquals(80, EditorHeaderRules.validTitle("a".repeat(200))?.length)
        assertEquals("Trip", EditorHeaderRules.validTitle(" Trip "))
        // Photos keeps its titles uncut (its field caps typing at 80).
        assertEquals(200, ImagesChrome.validTitle("a".repeat(200))?.length)
    }

    /** The 80-character cut counts graphemes: an emoji, a flag or an accented letter is never split (Task 2 carry M4). */
    @Test fun validTitleNeverSplitsAnEmoji() {
        val family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66" // 👨‍👩‍👧‍👦: 7 code points, 11 UTF-16 units
        assertEquals(listOf(family), EditorHeaderRules.graphemes(family))
        // 79 letters then the family: the family is the 80th character and stays whole.
        assertEquals("a".repeat(79) + family, EditorHeaderRules.validTitle("a".repeat(79) + family + "bbb"))
        // 80 letters first: the family is cut whole, never down to a lone surrogate or half a ZWJ sequence.
        assertEquals("a".repeat(80), EditorHeaderRules.validTitle("a".repeat(80) + family))
        val flag = "\uD83C\uDDE9\uD83C\uDDEA" // 🇩🇪
        assertEquals(listOf(flag, flag), EditorHeaderRules.graphemes(flag + flag))
        assertEquals("a".repeat(79) + flag, EditorHeaderRules.validTitle("a".repeat(79) + flag + flag))
        val thumbs = "\uD83D\uDC4D\uD83C\uDFFD" // 👍🏽
        val accented = "e\u0301" // é as e + combining acute
        val heart = "\u2764\uFE0F" // ❤️
        assertEquals(listOf(thumbs, accented, heart, "x"), EditorHeaderRules.graphemes(thumbs + accented + heart + "x"))
        assertEquals("a".repeat(79) + accented, EditorHeaderRules.validTitle("a".repeat(79) + accented + "z"))
        // Every cut is valid UTF-16 (no lone surrogate).
        for (n in 70..90) {
            val title = EditorHeaderRules.validTitle("a".repeat(n) + family + thumbs + flag)!!
            assertTrue(title.indices.none { Character.isHighSurrogate(title[it]) && (it + 1 >= title.length || !Character.isLowSurrogate(title[it + 1])) })
            assertTrue(EditorHeaderRules.graphemes(title).size <= 80)
        }
    }

    @Test fun saveState() {
        assertEquals(R.string.editor_saved, EditorHeaderRules.saveState(busy = false, saved = true, failed = false))
        assertEquals(R.string.editor_editing, EditorHeaderRules.saveState(busy = true, saved = true, failed = false))
        assertEquals(R.string.editor_editing, EditorHeaderRules.saveState(busy = false, saved = false, failed = false))
        assertEquals(R.string.editor_not_saved, EditorHeaderRules.saveState(busy = false, saved = true, failed = true))
    }

    private companion object {
        /** "Done" in labelLarge semibold, as ImagesHeaderRulesTest takes it. */
        const val ENGLISH_DONE_DP = 36f
        /** "Fertig" in labelLarge semibold, measured by ImagesAskFlowTest.headerFitsInEnglishFrenchAndGerman on the API 34 emulator (FITREPORT de@360: label=40.4). */
        const val GERMAN_DONE_DP = 40.4f
    }
}
