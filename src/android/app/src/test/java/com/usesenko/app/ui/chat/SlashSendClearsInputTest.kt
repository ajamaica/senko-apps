package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.core.SlashMenuMachine
import com.usesenko.app.ui.chat.core.SlashMenuState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Opening the "/" menu over a draft saves the draft so dismissing can give it back. Sending must end
 * that session, or a later tap on the chat list would restore text that was already sent.
 */
class SlashSendClearsInputTest {

    /** The composer and menu as the chat screen holds them. */
    private class Composer(var text: String) {
        var menu = SlashMenuState()
        var caret: Int? = null

        fun tapSlash() = SlashMenuMachine.openFromButton(menu, text).let { show(it.state, it.composer, it.caret) }

        /** Sends the composer; the clear does not pass through the text-changed path. */
        fun send(): String {
            val sent = text
            text = ""
            menu = SlashMenuMachine.endForSend(menu)
            return sent
        }

        fun tapList() {
            if (menu.visible) SlashMenuMachine.dismiss(menu, text).let { show(it.state, it.composer, it.caret) }
        }

        private fun show(state: SlashMenuState, composer: String, newCaret: Int?) {
            menu = state
            text = composer
            caret = newCaret
        }
    }

    @Test
    fun `tapping slash over a draft shows it after the slash and saves it`() {
        val c = Composer("hello")
        c.tapSlash()
        assertEquals("/ hello", c.text)
        assertEquals("hello", c.menu.savedOriginal)
        assertTrue(c.menu.visible)
        assertEquals(1, c.caret)
    }

    @Test
    fun `sending ends the slash session`() {
        val c = Composer("hello")
        c.tapSlash()
        assertEquals("/ hello", c.send())
        assertEquals("", c.text)
        assertNull(c.menu.savedOriginal)
        assertFalse(c.menu.visible)
    }

    @Test
    fun `a list tap after sending restores nothing`() {
        val c = Composer("hello")
        c.tapSlash()
        c.send()
        c.tapList()
        assertEquals("", c.text)
    }

    @Test
    fun `without ending the session the sent draft would come back`() {
        val opened = SlashMenuMachine.openFromButton(SlashMenuState(), "hello")
        val dismissed = SlashMenuMachine.dismiss(opened.state, "")
        assertEquals("hello", dismissed.composer)
    }

    @Test
    fun `an ordinary send leaves nothing saved`() {
        val c = Composer("plain message")
        assertEquals("plain message", c.send())
        assertEquals("", c.text)
        assertNull(c.menu.savedOriginal)
    }

    @Test
    fun `dismissing without sending gives the draft back`() {
        val c = Composer("keep me")
        c.tapSlash()
        assertEquals("/ keep me", c.text)
        assertEquals("keep me", c.menu.savedOriginal)

        c.tapList()
        assertEquals("keep me", c.text)
        assertEquals(7, c.caret)
        assertNull(c.menu.savedOriginal)
    }
}
