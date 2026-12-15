package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.core.UserTurnWalk
import com.usesenko.app.ui.chat.core.UserTurnWalk.Turn
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The chat's "up" button walks back one user turn per tap. */
class UpButtonTurnWalkTest {

    /** Alternating user / assistant turns u1, a1, u2, a2, … for [turns] exchanges. */
    private fun conversation(turns: Int) = (1..turns).flatMap { listOf(Turn("u$it", true), Turn("a$it", false)) }

    private val three = conversation(3)
    private val five = conversation(5)

    private fun target(messages: List<Turn>, topRow: String?, lastJumped: String? = null, visible: Set<String> = emptySet()) =
        UserTurnWalk.target(messages, topRow, lastJumped, visible)

    @Test
    fun `the first tap lands on the start of the turn being read`() {
        assertEquals("u3", target(three, "mdblock:a3"))
        assertEquals("u2", target(three, "mdblock:a2"))
    }

    @Test
    fun `a fresh tap on a user row stays on it`() {
        assertEquals("u2", target(three, "user:u2"))
    }

    @Test
    fun `each further tap steps one turn back`() {
        assertEquals("u2", target(three, "user:u3", lastJumped = "u3"))
        assertEquals("u1", target(three, "user:u2", lastJumped = "u2"))
    }

    @Test
    fun `the first turn is a floor`() {
        assertEquals("u1", target(three, "user:u1", lastJumped = "u1"))
    }

    @Test
    fun `a walk continues from the last jump even when the viewport shows an older turn`() {
        assertEquals("u3", target(five, "user:u1", lastJumped = "u4"))
    }

    @Test
    fun `a top row outside the loaded window anchors on the oldest loaded turn`() {
        assertEquals("u1", target(three, "mdblock:NOT_LOADED"))
    }

    @Test
    fun `a conversation without user turns has no target`() {
        assertNull(target(listOf(Turn("a1", false), Turn("a2", false)), "mdblock:a2"))
    }

    @Test
    fun `turns already fully on screen are skipped`() {
        assertEquals("u1", target(three, "mdblock:a3", visible = setOf("u3", "u2")))
        assertEquals("u1", target(three, "mdblock:a3", visible = setOf("u3", "u2", "u1")))
    }

    @Test
    fun `the message id is the second segment of a row key`() {
        val cases = mapOf(
            "mdblock:a3:text_a3_0:1" to "a3",
            "user:u3" to "u3",
            "thinking:a3" to "a3",
            "__resume_banner__" to null,
        )
        cases.forEach { (key, id) -> assertEquals(key, id, UserTurnWalk.messageIdOfKey(key)) }
    }
}
