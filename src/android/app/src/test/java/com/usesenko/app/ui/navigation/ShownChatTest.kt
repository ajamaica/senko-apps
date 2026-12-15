package com.usesenko.app.ui.navigation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A pane leaving never clears the chat another pane still shows. */
class ShownChatTest {

    @Test
    fun `the outgoing pane of the same chat leaves it shown`() {
        val outgoing = ShownChat.show("x")
        val incoming = ShownChat.show("x")
        ShownChat.hide(outgoing)
        assertEquals("x", ShownChat.id.value)
        ShownChat.hide(incoming)
        assertNull(ShownChat.id.value)
    }

    @Test
    fun `switching chats shows the newer one after the old pane leaves`() {
        val first = ShownChat.show("a")
        val second = ShownChat.show("b")
        ShownChat.hide(first)
        assertEquals("b", ShownChat.id.value)
        ShownChat.hide(second)
        assertNull(ShownChat.id.value)
    }

    @Test
    fun `hiding the newest pane falls back to the one still shown`() {
        val older = ShownChat.show("a")
        val newer = ShownChat.show("b")
        ShownChat.hide(newer)
        assertEquals("a", ShownChat.id.value)
        ShownChat.hide(older)
        assertNull(ShownChat.id.value)
    }
}
