package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.core.MessageWindow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

/**
 * The rows handed to the chat list for a long session are a copy, never a live view of the message
 * list, so appending a message while the list is being compared cannot throw.
 */
class UiMessagesSubListCmeTest {

    private fun messages(count: Int) = (0 until count).mapTo(ArrayList()) { i ->
        ChatMessage(id = "m$i", role = if (i % 2 == 0) "user" else "assistant", content = "message $i")
    }

    @Test
    fun `a short session is passed through as the same list`() {
        val all = messages(10)
        assertSame(all, MessageWindow.visible(all, cap = 40))

        val atThreshold = messages(MessageWindow.LONG_SESSION)
        assertSame(atThreshold, MessageWindow.visible(atThreshold, cap = MessageWindow.INITIAL_CAP))
    }

    @Test
    fun `a long session shows only the newest rows`() {
        val all = messages(MessageWindow.LONG_SESSION + 50)
        val shown = MessageWindow.visible(all, cap = MessageWindow.INITIAL_CAP)
        assertEquals(MessageWindow.INITIAL_CAP, shown.size)
        assertEquals(all[all.size - MessageWindow.INITIAL_CAP].id, shown.first().id)
        assertEquals(all.last().id, shown.last().id)
    }

    @Test
    fun `changing the session afterwards does not touch the shown rows`() {
        val all = messages(MessageWindow.LONG_SESSION + 50)
        val shown = MessageWindow.visible(all, cap = MessageWindow.INITIAL_CAP)
        val before = shown.map { it.id }

        all.add(ChatMessage(id = "late", role = "user", content = "arrived while drawing"))
        assertEquals(before, shown.map { it.id })

        all.clear()
        assertEquals(MessageWindow.INITIAL_CAP, shown.size)
    }

    @Test
    fun `internal bridge rows are not shown`() {
        val bridge = ChatMessage(
            id = "bridge",
            role = "assistant",
            content = "(Interrupted mid-task to handle your new message. Will return to the prior task after.)",
        )
        val all = messages(4).apply { add(2, bridge) }
        val shown = MessageWindow.visible(all, cap = MessageWindow.INITIAL_CAP)
        assertEquals(listOf("m0", "m1", "m2", "m3"), shown.map { it.id })
    }

    @Test
    fun `a long session within a raised cap is passed through as the same list`() {
        val all = messages(MessageWindow.LONG_SESSION + 50)
        assertSame(all, MessageWindow.visible(all, cap = all.size + 50))
    }
}
