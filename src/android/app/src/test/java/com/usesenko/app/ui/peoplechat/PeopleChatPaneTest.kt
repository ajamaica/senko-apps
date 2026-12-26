package com.usesenko.app.ui.peoplechat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PeopleChatPaneTest {
    @Test
    fun `a group chat's pane id names its chat`() {
        assertEquals("trip-1", PeopleChatPane.chatId(PeopleChatPane.id("trip-1")))
    }

    @Test
    fun `the person's own chats, drafts and Home are not group chats`() {
        assertNull(PeopleChatPane.chatId(null))
        assertNull(PeopleChatPane.chatId("__home__"))
        assertNull(PeopleChatPane.chatId("__new__4f6c"))
        assertNull(PeopleChatPane.chatId("0b9d6c1e-session"))
        assertNull(PeopleChatPane.chatId(PeopleChatPane.id("")))
    }
}
