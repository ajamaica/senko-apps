package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.ChatViewModelStore.PendingTransfer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

/** "Move to…" hands the composer to one target chat, once, within the time limit. */
class MoveToStashBindingTest {

    private val target = "session-B"

    @Before
    fun drainTheSlot() {
        // Single process-wide slot: an expired or claimable stash is cleared by any read below.
        ChatViewModelStore.consumePendingTransfer(target)
        ChatViewModelStore.consumePendingTransfer("drain-other")
    }

    private fun stash(stashedAtMs: Long = System.currentTimeMillis()) =
        ChatViewModelStore.stashPendingTransfer(
            PendingTransfer(inputText = "payload", attachments = emptyList(), targetId = target, stashedAtMs = stashedAtMs),
        )

    @Test
    fun `the target chat receives the stash`() {
        stash()
        assertEquals("payload", ChatViewModelStore.consumePendingTransfer(target)?.inputText)
    }

    @Test
    fun `a stash is taken only once`() {
        stash()
        assertEquals("payload", ChatViewModelStore.consumePendingTransfer(target)?.inputText)
        assertNull(ChatViewModelStore.consumePendingTransfer(target))
    }

    @Test
    fun `another chat leaves the stash for its target`() {
        stash()
        assertNull(ChatViewModelStore.consumePendingTransfer("session-C"))
        assertEquals("payload", ChatViewModelStore.consumePendingTransfer(target)?.inputText)
    }

    @Test
    fun `a stash older than the limit is thrown away`() {
        stash(stashedAtMs = System.currentTimeMillis() - 301_000)
        assertNull(ChatViewModelStore.consumePendingTransfer(target))
        assertNull(ChatViewModelStore.consumePendingTransfer(target))
    }
}
