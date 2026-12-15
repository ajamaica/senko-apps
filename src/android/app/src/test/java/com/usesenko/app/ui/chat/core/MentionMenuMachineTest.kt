package com.usesenko.app.ui.chat.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class MentionMenuMachineTest {

    private val none = MentionMenuMachine.NO_ANCHOR

    @Test
    fun `anchor rules`() {
        assertEquals(0, MentionMenuMachine.anchorAt("@abc", 4))
        assertEquals(3, MentionMenuMachine.anchorAt("hi @abc", 5))
        assertEquals(3, MentionMenuMachine.anchorAt("hi\n＠x", 5))
        assertEquals(none, MentionMenuMachine.anchorAt("a@b", 3))
        assertEquals(none, MentionMenuMachine.anchorAt("@ab c", 5))
        assertEquals(none, MentionMenuMachine.anchorAt("abc", 3))
        assertEquals(none, MentionMenuMachine.anchorAt("", 0))
        // The caret sitting right before the @ is not inside the token.
        assertEquals(none, MentionMenuMachine.anchorAt("x @a", 2))
        assertEquals(0, MentionMenuMachine.anchorAt("@a", 50))
        assertEquals(none, MentionMenuMachine.anchorAt("@a", -3))
    }

    @Test
    fun `nearest at sign wins and a second at inside a word blocks`() {
        assertEquals(none, MentionMenuMachine.anchorAt("@a@b", 4))
        assertEquals(3, MentionMenuMachine.anchorAt("@a @b", 5))
    }

    @Test
    fun `filter runs to the clamped caret`() {
        assertEquals("ab", MentionMenuMachine.filterAt("@abc", 0, 3))
        assertEquals("abc", MentionMenuMachine.filterAt("@abc", 0, 99))
        assertEquals("", MentionMenuMachine.filterAt("@", 0, 1))
    }

    @Test
    fun `insert replaces the whole token`() {
        assertEquals("see @/p/x.md  now" to 13, MentionMenuMachine.insertPath("see @x.m now", 4, "/p/x.md"))
        assertEquals("@/a " to 4, MentionMenuMachine.insertPath("@", 0, "/a"))
        assertEquals("x @/a " to 6, MentionMenuMachine.insertPath("x @abc", 2, "/a"))
    }

    @Test
    fun `insert refuses an anchor outside the text`() {
        assertNull(MentionMenuMachine.insertPath("abc", -1, "/a"))
        assertNull(MentionMenuMachine.insertPath("abc", 4, "/a"))
    }

    @Test
    fun `known bug - an anchor equal to the text length throws`() {
        // Pre-existing behaviour kept by the rewrite: the guard admits
        // anchor == length, and the suffix read then runs past the end.
        assertThrows(StringIndexOutOfBoundsException::class.java) {
            MentionMenuMachine.insertPath("abc", 3, "/a")
        }
    }

    @Test
    fun `highlight wraps both ways and ignores an empty list`() {
        assertEquals(2, MentionMenuMachine.highlightUp(0, 3))
        assertEquals(2, MentionMenuMachine.highlightUp(-1, 3))
        assertEquals(0, MentionMenuMachine.highlightUp(1, 3))
        assertEquals(0, MentionMenuMachine.highlightDown(2, 3))
        assertEquals(0, MentionMenuMachine.highlightDown(7, 3))
        assertEquals(0, MentionMenuMachine.highlightDown(-1, 3))
        assertNull(MentionMenuMachine.highlightUp(0, 0))
        assertNull(MentionMenuMachine.highlightDown(0, 0))
    }

    @Test
    fun `return commits the highlight or the top row`() {
        assertEquals(1, MentionMenuMachine.rowToCommit(1, 3))
        assertEquals(0, MentionMenuMachine.rowToCommit(-1, 3))
        assertEquals(0, MentionMenuMachine.rowToCommit(3, 3))
    }
}
