package com.usesenko.app.ui.chat.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Same cases as UpButtonTurnWalkTest (which mirrors ChatScreen), run on the extracted rule. */
class UserTurnWalkTest {

    private fun u(id: String) = UserTurnWalk.Turn(id, isUser = true)
    private fun a(id: String) = UserTurnWalk.Turn(id, isUser = false)
    private val convo = listOf(u("u1"), a("a1"), u("u2"), a("a2"), u("u3"), a("a3"))

    @Test
    fun `key parsing takes the segment after the first colon`() {
        assertEquals("abc", UserTurnWalk.messageIdOfKey("mdblock:abc:text_abc_0:1"))
        assertEquals("u1", UserTurnWalk.messageIdOfKey("user:u1"))
        assertNull(UserTurnWalk.messageIdOfKey("typing:"))
        assertNull(UserTurnWalk.messageIdOfKey(null))
        assertNull(UserTurnWalk.messageIdOfKey("nocolon"))
    }

    @Test
    fun `first tap lands on the current turn`() {
        assertEquals("u3", UserTurnWalk.target(convo, "mdblock:a3:b:0", null))
        assertEquals("u2", UserTurnWalk.target(convo, "header:a2", null))
        assertEquals("u2", UserTurnWalk.target(convo, "user:u2", null))
    }

    @Test
    fun `repeated taps walk back and stop at the first turn`() {
        assertEquals("u2", UserTurnWalk.target(convo, "user:u3", "u3"))
        assertEquals("u1", UserTurnWalk.target(convo, "user:u2", "u2"))
        assertEquals("u1", UserTurnWalk.target(convo, "user:u1", "u1"))
    }

    @Test
    fun `a started walk ignores the viewport`() {
        assertEquals("u1", UserTurnWalk.target(convo, "mdblock:a3:b:0", "u2"))
    }

    @Test
    fun `unknown top rows anchor on the oldest loaded message`() {
        assertEquals("u1", UserTurnWalk.target(convo, "mdblock:gone:b:0", null))
        assertEquals("u1", UserTurnWalk.target(convo, null, null))
    }

    @Test
    fun `a stale last jump falls back to the viewport`() {
        assertEquals("u3", UserTurnWalk.target(convo, "header:a3", "deleted"))
    }

    @Test
    fun `turns already fully visible are skipped`() {
        assertEquals("u2", UserTurnWalk.target(convo, "user:u3", null, setOf("u3")))
        assertEquals("u1", UserTurnWalk.target(convo, "user:u3", null, setOf("u3", "u2")))
        assertEquals("u1", UserTurnWalk.target(convo, "user:u3", null, setOf("u1", "u2", "u3")))
    }

    @Test
    fun `no user turns means no target`() {
        assertNull(UserTurnWalk.target(listOf(a("a")), "header:a", null))
    }
}
