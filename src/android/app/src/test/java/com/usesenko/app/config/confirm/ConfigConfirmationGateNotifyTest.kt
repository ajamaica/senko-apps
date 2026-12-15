package com.usesenko.app.config.confirm

import com.usesenko.app.config.ConfigRisk
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ConfigConfirmationGateNotifyTest {
    private val main = StandardTestDispatcher()
    private val notified = mutableListOf<String>()
    private val cancelled = mutableListOf<String>()
    @Volatile private var inForeground = false

    @Before
    fun installHooks() {
        Dispatchers.setMain(main)
        notified.clear()
        cancelled.clear()
        inForeground = false
        with(ConfigConfirmationGate) {
            backgroundNotifier = { change ->
                if (inForeground) false else {
                    notified += change.id
                    true
                }
            }
            cancelNotification = { id -> cancelled += id }
        }
    }

    @After
    fun removeHooks() {
        // The gate is process-wide: settle anything still waiting before the next test.
        with(ConfigConfirmationGate) {
            userReject()
            backgroundNotifier = null
            cancelNotification = null
        }
        Dispatchers.resetMain()
    }

    private fun change(caption: String = "cap") = PendingConfigChange(
        items = listOf(
            PendingConfigChangeItem(
                displayName = "Field", path = "a.b", oldDisplay = "1", newDisplay = "2", verb = "set", risk = ConfigRisk.NORMAL,
            ),
        ),
        caption = caption,
    )

    private fun TestScope.request(change: PendingConfigChange) {
        launch { ConfigConfirmationGate.requestConfirmation(change) }
        runCurrent()
    }

    private fun TestScope.settle(action: () -> Unit) {
        action()
        runCurrent()
    }

    @Test
    fun backgroundRequestIsNotifiedOnce() = runTest(main) {
        val pending = change()
        request(pending)
        assertEquals(listOf(pending.id), notified)
        settle { ConfigConfirmationGate.notifyPending() }
        assertEquals(listOf(pending.id), notified)
        settle { ConfigConfirmationGate.userReject() }
    }

    @Test
    fun foregroundRequestIsNotNotified() = runTest(main) {
        inForeground = true
        request(change())
        assertTrue(notified.isEmpty())
        settle { ConfigConfirmationGate.userReject() }
    }

    @Test
    fun answeredRequestCancelsItsNoticeAndTheNextOneIsNotified() = runTest(main) {
        val first = change()
        request(first)
        assertEquals(listOf(first.id), notified)
        settle { ConfigConfirmationGate.userReject() }
        assertEquals(listOf(first.id), cancelled)

        val second = change()
        request(second)
        assertEquals(listOf(first.id, second.id), notified)
        settle { ConfigConfirmationGate.userReject() }
    }

    @Test
    fun waitingRequestIsNotifiedWhenItReachesTheFront() = runTest(main) {
        val first = change("first")
        val second = change("second")
        request(first)
        request(second)
        assertEquals(listOf(first.id), notified)
        settle { ConfigConfirmationGate.userReject() }
        assertEquals(listOf(first.id, second.id), notified)
        settle { ConfigConfirmationGate.userReject() }
    }

    @Test
    fun goingToBackgroundNotifiesTheOpenRequest() = runTest(main) {
        inForeground = true
        val pending = change()
        request(pending)
        assertTrue(notified.isEmpty())
        inForeground = false
        settle { ConfigConfirmationGate.notifyPending() }
        assertEquals(listOf(pending.id), notified)
        settle { ConfigConfirmationGate.userReject() }
    }
}
