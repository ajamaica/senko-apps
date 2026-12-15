package com.usesenko.app.offload

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test
import com.usesenko.app.offload.OffloadPermissionManager as Permissions

@OptIn(ExperimentalCoroutinesApi::class)
class PermissionQueueTest {
    @Test fun androidResponsesBelongToTheDisplayedCaller() = runTest {
        val first = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("first")) }
        val second = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("second")) }
        assertEquals(listOf("first"), Permissions.pendingAndroidPermission.value?.permissions)
        Permissions.respondToAndroidPermission(true)
        runCurrent()
        assertEquals(Permissions.AndroidPermissionResult.GRANTED, first.await())
        assertEquals(listOf("second"), Permissions.pendingAndroidPermission.value?.permissions)
        Permissions.respondToAndroidPermission(false)
        assertEquals(Permissions.AndroidPermissionResult.DENIED, second.await())
        assertNull(Permissions.pendingAndroidPermission.value)
    }

    @Test fun cancellingAQueuedCallerKeepsTheDisplayedRequest() = runTest {
        val first = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("first")) }
        val queued = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("queued")) }
        queued.cancelAndJoin()
        assertEquals(listOf("first"), Permissions.pendingAndroidPermission.value?.permissions)
        Permissions.respondToAndroidPermission(true)
        assertEquals(Permissions.AndroidPermissionResult.GRANTED, first.await())
        assertNull(Permissions.pendingAndroidPermission.value)
    }

    @Test fun anExpiredCallerCannotClearTheNextRequest() = runTest {
        val first = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("first")) }
        advanceTimeBy(60_000)
        val second = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("second")) }
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(Permissions.AndroidPermissionResult.TIMEOUT, first.await())
        assertFalse(second.isCompleted)
        assertEquals(listOf("second"), Permissions.pendingAndroidPermission.value?.permissions)
        Permissions.respondToAndroidPermission(true)
        assertEquals(Permissions.AndroidPermissionResult.GRANTED, second.await())
        assertNull(Permissions.pendingAndroidPermission.value)
    }

    @Test fun settingsDecisionsDoNotReplaceAnEarlierPrompt() = runTest {
        fun gate(id: String) = Permissions.SettingsGateRequest(id, "Title", "Message", "fixture.action", true)
        val first = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestSettingsGate(gate("first")) { false } }
        val second = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestSettingsGate(gate("second")) { true } }
        assertEquals("first", Permissions.pendingSettingsGate.value?.id)
        Permissions.respondToSettingsGate(Permissions.SettingsGateDecision.CANCEL)
        runCurrent()
        assertEquals(Permissions.AndroidPermissionResult.DENIED, first.await())
        assertEquals("second", Permissions.pendingSettingsGate.value?.id)
        Permissions.respondToSettingsGate(Permissions.SettingsGateDecision.OPEN)
        assertEquals(Permissions.AndroidPermissionResult.GRANTED, second.await())
        assertNull(Permissions.pendingSettingsGate.value)
    }
    @Test fun identicalRequestsRemainVisibleToADelayedCollector() = runTest {
        val release = CompletableDeferred<Unit>()
        val first = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("same")) }
        val second = async(start = CoroutineStart.UNDISPATCHED) { Permissions.requestAndroidPermission(listOf("same")) }
        var delivered = 0
        val collector = launch {
            Permissions.pendingAndroidPermission.filterNotNull().take(2).collect {
                delivered++
                Permissions.respondToAndroidPermission(true)
                if (delivered == 1) release.await()
            }
        }
        runCurrent()
        assertEquals(1, delivered)
        assertEquals(listOf("same"), Permissions.pendingAndroidPermission.value?.permissions)
        release.complete(Unit)
        runCurrent()
        assertEquals(2, delivered)
        assertEquals(Permissions.AndroidPermissionResult.GRANTED, first.await())
        assertEquals(Permissions.AndroidPermissionResult.GRANTED, second.await())
        collector.join()
    }

}
