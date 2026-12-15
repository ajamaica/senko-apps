package com.usesenko.app.ui.chat.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SlashMenuMachineTest {

    private val closed = SlashMenuState()

    @Test
    fun `slash detection accepts ascii and full-width slashes only at the start`() {
        assertTrue(SlashMenuMachine.leadsWithSlash("/x"))
        assertTrue(SlashMenuMachine.leadsWithSlash("／x"))
        assertFalse(SlashMenuMachine.leadsWithSlash(" /x"))
        assertFalse(SlashMenuMachine.leadsWithSlash(""))
    }

    @Test
    fun `typed query opens with everything after the slash`() {
        val s = SlashMenuMachine.onTextChanged(closed.copy(highlighted = 4), "/co mp")
        assertEquals(SlashMenuState(visible = true, filter = "co mp", highlighted = -1), s)
    }

    @Test
    fun `typed query closes on a newline or at the length limit, keeping the filter`() {
        val open = SlashMenuMachine.onTextChanged(closed, "/ab")
        assertEquals(SlashMenuState(filter = "ab"), SlashMenuMachine.onTextChanged(open, "/ab\nx"))
        val limit = "/" + "a".repeat(SlashMenuMachine.MAX_TYPED_QUERY - 1)
        assertFalse(SlashMenuMachine.onTextChanged(open, limit).visible)
        assertTrue(SlashMenuMachine.onTextChanged(open, limit.dropLast(1)).visible)
    }

    @Test
    fun `over-content mode filters on the first token only`() {
        val saved = closed.copy(visible = true, savedOriginal = "body text")
        assertEquals("ski", SlashMenuMachine.onTextChanged(saved, "/ski body text").filter)
        assertEquals("", SlashMenuMachine.onTextChanged(saved, "/ body text").filter)
        assertEquals("body text", SlashMenuMachine.onTextChanged(saved, "/x body").savedOriginal)
    }

    @Test
    fun `over-content mode ends when the slash is deleted`() {
        val saved = closed.copy(visible = true, filter = "k", highlighted = 2, savedOriginal = "body")
        assertEquals(SlashMenuState(filter = "k"), SlashMenuMachine.onTextChanged(saved, "k body"))
    }

    @Test
    fun `button transitions`() {
        assertEquals(SlashMenuStep(SlashMenuState(visible = true), "/"), SlashMenuMachine.openFromButton(closed, " \n"))
        assertEquals(
            SlashMenuStep(SlashMenuState(visible = true, savedOriginal = "hi"), "/ hi", caret = 1),
            SlashMenuMachine.openFromButton(closed.copy(filter = "old"), "hi"),
        )
        assertEquals(
            SlashMenuStep(SlashMenuState(visible = true, filter = "me"), "/me"),
            SlashMenuMachine.openFromButton(closed.copy(savedOriginal = "stale"), "/me"),
        )
    }

    @Test
    fun `dismiss restores the saved original with the caret at its end`() {
        val step = SlashMenuMachine.dismiss(SlashMenuState(true, "x", 3, "orig"), "/x orig")
        assertEquals(SlashMenuStep(SlashMenuState(filter = "x"), "orig", caret = 4), step)
    }

    @Test
    fun `dismiss clears a typed query and leaves other text alone`() {
        assertEquals("", SlashMenuMachine.dismiss(closed, "/q").composer)
        assertEquals("", SlashMenuMachine.dismiss(closed, "／q").composer)
        val plain = SlashMenuMachine.dismiss(closed, "plain")
        assertEquals("plain", plain.composer)
        assertNull(plain.caret)
    }

    @Test
    fun `ending for a send resets every field`() {
        assertEquals(closed, SlashMenuMachine.endForSend(SlashMenuState(true, "f", 2, "saved")))
    }
}
