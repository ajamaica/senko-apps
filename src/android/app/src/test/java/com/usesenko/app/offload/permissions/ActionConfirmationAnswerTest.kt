package com.usesenko.app.offload

import android.content.SharedPreferences
import com.usesenko.app.browser.BrowserConfirmationAnswer
import com.usesenko.app.offload.OffloadPermissionManager.ActionConfirmation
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
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * [OffloadPermissionManager.confirmAnswer] (Task 8): allowed, declined and unanswered told apart; cancel clears the card;
 * cards and permission requests share one queue, and each one's time to answer starts when it is shown (R14 I3/M2),
 * while a queued request still never shows after its own caller's time ran out. Virtual time. iOS twin:
 * ActionConfirmationTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class ActionConfirmationAnswerTest {
    private val manager = OffloadPermissionManager
    private val tool = manager.toolRegistry.first { it.defaultLevel == PermissionLevel.ASK_ONCE }
    private val session = "confirmation-answer-test"
    private val prefsField = OffloadPermissionManager::class.java.getDeclaredField("prefs").apply { isAccessible = true }
    private var savedPrefs: Any? = null

    @Before fun noStoredLevels() {
        savedPrefs = runCatching { prefsField.get(manager) }.getOrNull()
        val empty = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, _, _ -> null }
        prefsField.set(manager, empty)
    }

    @After fun restoreManager() {
        manager.clearSessionGrants(session)
        prefsField.set(manager, savedPrefs)
    }

    private fun card(detail: String = "shop.example") = ActionConfirmation("Allow Senko to run a script on shop.example?", "Browser", "shop.example", detail)

    private fun TestScope.cards(): List<ActionConfirmation> {
        val shown = ArrayList<ActionConfirmation>()
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) { manager.pendingConfirmation.filterNotNull().collect { shown += it } }
        return shown
    }

    private fun TestScope.requests(): List<PermissionRequest> {
        val shown = ArrayList<PermissionRequest>()
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) { manager.pendingRequest.filterNotNull().collect { shown += it } }
        return shown
    }

    @Test fun allowedDeclinedAndUnanswered() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val allowed = async { manager.confirmAnswer(card(), 5_000) }
        runCurrent()
        manager.respondToConfirmation(true, shown.last().id)
        assertEquals(BrowserConfirmationAnswer.ALLOWED, allowed.await())

        val declined = async { manager.confirmAnswer(card(), 5_000) }
        runCurrent()
        manager.respondToConfirmation(false, shown.last().id)
        assertEquals(BrowserConfirmationAnswer.DECLINED, declined.await())

        val unanswered = async { manager.confirmAnswer(card(), 1_000) }
        runCurrent()
        advanceTimeBy(1_001)
        runCurrent()
        assertEquals(BrowserConfirmationAnswer.UNANSWERED, unanswered.await())
        assertNull(manager.pendingConfirmation.value)
    }

    @Test fun confirmDelegatesToTheAnswer() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val yes = async { manager.confirm(card(), 5_000) }
        runCurrent()
        manager.respondToConfirmation(true, shown.last().id)
        assertTrue(yes.await())
        val late = async { manager.confirm(card(), 100) }
        runCurrent()
        advanceTimeBy(101)
        assertFalse(late.await())
    }

    @Test fun browserCardsGetTwoMinutes() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val answer = async { manager.confirmAnswer(card()) }
        runCurrent()
        advanceTimeBy(119_000)
        runCurrent()
        assertEquals("still up at 119 s", shown.single(), manager.pendingConfirmation.value)
        advanceTimeBy(1_001)
        assertEquals(BrowserConfirmationAnswer.UNANSWERED, answer.await())
    }

    @Test fun cancelWhileWaitingClearsTheCard() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val active = async { manager.confirmAnswer(card("first"), 5_000) }
        val queued = async { manager.confirmAnswer(card("second"), 5_000) }
        runCurrent()
        assertEquals(listOf("first"), shown.map { it.detail })
        queued.cancel()
        runCurrent()
        active.cancel()
        runCurrent()
        assertNull("no card left", manager.pendingConfirmation.value)
        assertEquals("the cancelled queued card never showed", listOf("first"), shown.map { it.detail })
        assertTrue(active.isCancelled && queued.isCancelled)
    }

    @Test fun alreadyCancelledNeverShows() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val job = async { manager.confirmAnswer(card(), 5_000) }
        job.cancel()
        runCurrent()
        assertTrue(shown.isEmpty())
        assertTrue(job.isCancelled)
    }

    @Test fun cardQueuedBehindCardGetsFullTime() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val first = async { manager.confirmAnswer(card("first"), 5_000) }
        val second = async { manager.confirmAnswer(card("second"), 1_500) }
        runCurrent()
        advanceTimeBy(1_000)
        runCurrent()
        manager.respondToConfirmation(false, shown.single().id)
        assertEquals(BrowserConfirmationAnswer.DECLINED, first.await())
        runCurrent()
        assertEquals("second", shown.last().detail)
        advanceTimeBy(1_200)
        runCurrent()
        assertEquals("still up 1.2 s after it showed (2.2 s after it was queued)", "second", manager.pendingConfirmation.value?.detail)
        manager.respondToConfirmation(true, shown.last().id)
        assertEquals(BrowserConfirmationAnswer.ALLOWED, second.await())
    }

    /** The mixed queue: a permission request queued behind a card, past its own time, still gets its full time once shown. */
    @Test fun requestQueuedBehindCardGetsFullTime() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val prompts = requests()
        val first = async { manager.confirmAnswer(card(), 5_000) }
        runCurrent()
        val request = async { manager.ask(tool.toolName, tool.displayName, session, 1_500) }
        runCurrent()
        assertTrue("one at a time", prompts.isEmpty())
        advanceTimeBy(1_000)
        runCurrent()
        manager.respondToConfirmation(true, shown.single().id)
        assertEquals(BrowserConfirmationAnswer.ALLOWED, first.await())
        runCurrent()
        val prompt = prompts.single()
        advanceTimeBy(1_200)
        runCurrent()
        assertEquals("still up 1.2 s after it showed", prompt, manager.pendingRequest.value)
        manager.respondToRequest(Response.ALLOW_ONCE, prompt.id)
        assertEquals(true, request.await())
    }

    /** A card queued behind a request waits its turn, then gets its own time. */
    @Test fun cardQueuedBehindRequestWaitsItsTurn() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val prompts = requests()
        val request = async { manager.ask(tool.toolName, tool.displayName, session, 5_000) }
        runCurrent()
        val confirmation = async { manager.confirmAnswer(card(), 1_500) }
        runCurrent()
        assertTrue("one at a time", shown.isEmpty())
        advanceTimeBy(1_000)
        manager.respondToRequest(Response.ALLOW_ONCE, prompts.single().id)
        assertEquals(true, request.await())
        runCurrent()
        advanceTimeBy(1_200)
        runCurrent()
        assertEquals(shown.single(), manager.pendingConfirmation.value)
        manager.respondToConfirmation(false, shown.single().id)
        assertEquals(BrowserConfirmationAnswer.DECLINED, confirmation.await())
    }

    /**
     * A request whose caller gave up never shows: one still queued when its own time to answer has passed since it was
     * asked (its "not after") ends unanswered, so no prompt appears for an invocation that is gone.
     */
    @Test fun requestPastItsNotAfterNeverShows() = runTest(timeout = 5.seconds) {
        val shown = cards()
        val prompts = requests()
        val first = async { manager.confirmAnswer(card(), 10_000) }
        runCurrent()
        val request = async { manager.ask(tool.toolName, tool.displayName, session, 1_000) }
        runCurrent()
        advanceTimeBy(1_001)
        runCurrent()
        assertNull("timed out in the queue", request.await())
        manager.respondToConfirmation(true, shown.single().id)
        assertEquals(BrowserConfirmationAnswer.ALLOWED, first.await())
        runCurrent()
        assertTrue("never shown", prompts.isEmpty())
        assertNull(manager.pendingRequest.value)
    }
}
