package com.usesenko.app.ui.chat

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Assistant rows written only to keep roles alternating are recognised by their exact text. */
class InternalBridgeFilterTest {

    private val currentBridge =
        "(Interrupted mid-task by a new user message. Decide based on the new message and overall context " +
            "whether the prior task should continue — do not forget or abandon it unless the user explicitly " +
            "says to stop, or the new message makes clear it is no longer needed.)"

    private val legacyBridge = "(Interrupted mid-task to handle your new message. Will return to the prior task after.)"

    private fun message(role: String, content: String) = ChatMessage(id = "x", role = role, content = content)

    @Test
    fun `both bridge texts from the assistant are internal`() {
        assertTrue(message("assistant", currentBridge).isInternalBridge)
        assertTrue(message("assistant", legacyBridge).isInternalBridge)
    }

    @Test
    fun `surrounding whitespace is tolerated`() {
        assertTrue(message("assistant", "  $currentBridge\n").isInternalBridge)
    }

    @Test
    fun `the same text from the user is a real message`() {
        assertFalse(message("user", currentBridge).isInternalBridge)
    }

    @Test
    fun `ordinary and empty replies are shown`() {
        assertFalse(message("assistant", "Sure, here is the answer.").isInternalBridge)
        assertFalse(message("assistant", "").isInternalBridge)
    }

    @Test
    fun `a reply that merely mentions an interruption is shown`() {
        assertFalse(message("assistant", "The task was interrupted mid-task, so I stopped.").isInternalBridge)
    }
}
