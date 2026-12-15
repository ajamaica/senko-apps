package com.usesenko.app.ui.settings

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.test.resetMain
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AuditRevertStateTest {
    @Test fun rejectsDuplicateAndQueuesIndependentResultsUntilAcknowledged() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        try {
            val a = CompletableDeferred<AuditRevertOutcome>()
            val b = CompletableDeferred<AuditRevertOutcome>()
            val calls = mutableListOf<String>()
            val state = AuditRevertState { id -> calls += id; if (id == "A") a.await() else b.await() }
            assertTrue(calls.isEmpty()) // Merely showing or cancelling a confirmation never calls the bridge.
            val first = state.confirm("A")!!
            assertNull(state.confirm("A"))
            val second = state.confirm("B")!!
            assertEquals(setOf("A", "B"), state.pending)
            runCurrent()
            assertEquals(listOf("A", "B"), calls)
            // No tab observes or acknowledges the state while both operations finish.
            a.complete(AuditRevertOutcome(false, "policy denied: exact reason\nkeep this"))
            runCurrent()
            assertEquals(setOf("B"), state.pending)
            b.complete(AuditRevertOutcome(true))
            runCurrent()
            first.join(); second.join()
            assertTrue(state.pending.isEmpty())
            assertEquals("A", state.result?.entryID)
            assertEquals("policy denied: exact reason\nkeep this", state.result?.outcome?.reason)
            state.acknowledge()
            assertEquals("B", state.result?.entryID)
            assertTrue(state.result!!.outcome.ok)
            state.acknowledge()
            assertNull(state.result)
            state.acknowledge()
            assertNull(state.result)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun exceptionPreservesReasonAndCancellationClearsOnlyItsPendingId() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        try {
            val wait = CompletableDeferred<AuditRevertOutcome>()
            val state = AuditRevertState { id -> if (id == "error") error("distinct failure") else wait.await() }
            state.confirm("error")!!
            val cancelled = state.confirm("cancelled")!!
            runCurrent()
            assertEquals(setOf("cancelled"), state.pending)
            assertEquals("distinct failure", state.result?.outcome?.reason)
            cancelled.cancel(); runCurrent(); cancelled.join()
            assertTrue(state.pending.isEmpty())
            state.acknowledge()
            assertNull(state.result)
        } finally { Dispatchers.resetMain() }
    }
}
