package com.usesenko.app.offload

import android.content.SharedPreferences
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.offload.OffloadPermissionManager.PermissionRequest
import com.usesenko.app.offload.OffloadPermissionManager.Response
import java.lang.reflect.Proxy
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Pins what the Ask Once dialog relies on: an answer counts only for the request it was shown for.
 * Runs on virtual time, with the prompts recorded from before each request starts, so a short prompt
 * can't appear and expire unseen.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class PermissionRequestAnswerTest {
    private val manager = OffloadPermissionManager
    private val tool = manager.toolRegistry.first { it.defaultLevel == PermissionLevel.ASK_ONCE }
    private val session = "stale-answer-test"
    private val prefsField = OffloadPermissionManager::class.java.getDeclaredField("prefs").apply { isAccessible = true }
    private var savedPrefs: Any? = null

    @Before
    fun noStoredLevels() {
        savedPrefs = prefsField.get(manager)
        val empty = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, _, _ -> null }
        prefsField.set(manager, empty)
    }

    @After
    fun restoreManager() {
        manager.clearSessionGrants(session)
        prefsField.set(manager, savedPrefs)
    }

    private fun TestScope.recordPrompts(): List<PermissionRequest> {
        val prompts = ArrayList<PermissionRequest>()
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            manager.pendingRequest.filterNotNull().collect { prompts += it }
        }
        return prompts
    }

    private fun TestScope.ask(timeoutMs: Long) = async { manager.ask(tool.toolName, tool.displayName, session, timeoutMs) }

    @Test
    fun `an answer to an earlier request does not touch the one on screen`() = runTest(timeout = 5.seconds) {
        val prompts = recordPrompts()
        val check = ask(5_000)
        runCurrent()
        val request = prompts.single()
        manager.respondToRequest(Response.ALLOW_ONCE, "stale")
        assertEquals(request, manager.pendingRequest.value)
        manager.respondToRequest(Response.DENY_SESSION, request.id)
        assertEquals(false, check.await())
        assertNull(manager.pendingRequest.value)
    }

    @Test
    fun `an answer after a prompt timed out is ignored`() = runTest(timeout = 5.seconds) {
        val prompts = recordPrompts()
        val first = ask(100)
        runCurrent()
        val expired = prompts.single()
        advanceTimeBy(101)
        runCurrent()
        assertNull(first.await())
        assertNull(manager.pendingRequest.value)

        val second = ask(5_000)
        runCurrent()
        val current = prompts.last()
        assertNotEquals(expired.id, current.id)
        manager.respondToRequest(Response.ALLOW_SESSION, expired.id)
        assertEquals(current, manager.pendingRequest.value)
        manager.respondToRequest(Response.ALLOW_ONCE, current.id)
        assertTrue(second.await() == true)
    }
}
