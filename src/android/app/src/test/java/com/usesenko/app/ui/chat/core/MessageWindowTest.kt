package com.usesenko.app.ui.chat.core

import com.usesenko.app.ui.chat.ChatMessage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageWindowTest {

    private val bridge = "(Interrupted mid-task to handle your new message. Will return to the prior task after.)"

    private fun msgs(n: Int) = List(n) { ChatMessage(id = "m$it", role = "user", content = "x") }

    @Test
    fun `short sessions pass through as the same instance`() {
        val all = msgs(300)
        assertSame(all, MessageWindow.visible(all, 10))
    }

    @Test
    fun `a session within the cap passes through`() {
        val all = msgs(350)
        assertSame(all, MessageWindow.visible(all, 400))
    }

    @Test
    fun `long sessions show the newest cap rows as a copy`() {
        val all = msgs(350)
        val shown = MessageWindow.visible(all, 200)
        assertEquals(200, shown.size)
        assertEquals("m150", shown.first().id)
        assertEquals("m349", shown.last().id)
        assertTrue(shown is ArrayList<*>)
    }

    @Test
    fun `bridge rows are removed, and only then is a new list built`() {
        val all = listOf(
            ChatMessage(id = "u", role = "user", content = "hi"),
            ChatMessage(id = "b", role = "assistant", content = "  $bridge \n"),
            ChatMessage(id = "ub", role = "user", content = bridge),
        )
        val shown = MessageWindow.visible(all, 200)
        assertNotSame(all, shown)
        assertEquals(listOf("u", "ub"), shown.map { it.id })
    }

    @Test
    fun `the window applies after bridge removal`() {
        val all = msgs(301) + ChatMessage(id = "b", role = "assistant", content = bridge)
        // 302 raw, 301 after the filter: still windowed at cap 300.
        val shown = MessageWindow.visible(all, 300)
        assertEquals(300, shown.size)
        assertEquals("m1", shown.first().id)
    }

    @Test
    fun `older rows exist only for long sessions beyond the cap`() {
        assertFalse(MessageWindow.hasOlder(300, 200))
        assertTrue(MessageWindow.hasOlder(301, 200))
        assertFalse(MessageWindow.hasOlder(301, 301))
    }

    @Test
    fun `loading older grows by one step and saturates`() {
        assertNull(MessageWindow.grown(300, 200))
        assertEquals(300, MessageWindow.grown(450, 200))
        assertEquals(450, MessageWindow.grown(450, 400))
        assertNull(MessageWindow.grown(450, 450))
    }
}
