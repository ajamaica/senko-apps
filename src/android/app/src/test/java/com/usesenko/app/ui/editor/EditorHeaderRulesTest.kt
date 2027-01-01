package com.usesenko.app.ui.editor

import com.usesenko.app.R
import com.usesenko.app.images.ui.ImagesChrome
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The shared editor header rules (Videos); twins of iOS `EditorHeaderRulesTests`. */
class EditorHeaderRulesTest {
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
}
