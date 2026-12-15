package com.usesenko.app.offload

import com.usesenko.app.offload.OffloadPermissionManager.ActionConfirmation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ActionConfirmationTest {
    private val manager = OffloadPermissionManager
    private fun request() = ActionConfirmation("Send this reply?", "Messages", "Ana", "On my way")
    private suspend fun shown() = manager.pendingConfirmation.filterNotNull().first()

    @Test fun approvalAllowsOnlyThatCall() = runBlocking {
        val first = async(Dispatchers.Default) { manager.confirm(request(), 5_000) }
        manager.respondToConfirmation(true, shown().id)
        assertTrue(first.await())

        val second = async(Dispatchers.Default) { manager.confirm(request(), 5_000) }
        val prompt = shown()
        assertEquals("On my way", prompt.detail)
        manager.respondToConfirmation(false, prompt.id)
        assertFalse(second.await())
    }

    @Test fun anAnswerToAnotherPromptIsIgnored() = runBlocking {
        val result = async(Dispatchers.Default) { manager.confirm(request(), 5_000) }
        val prompt = shown()
        manager.respondToConfirmation(true, "stale")
        delay(50)
        assertEquals(prompt, manager.pendingConfirmation.value)
        manager.respondToConfirmation(false, prompt.id)
        assertFalse(result.await())
    }

    @Test fun noAnswerRefusesAndClearsThePrompt() = runBlocking {
        assertFalse(manager.confirm(request(), 100))
        assertNull(manager.pendingConfirmation.value)
    }
}
