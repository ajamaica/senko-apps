package com.usesenko.app.code

import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.ui.CodeHoldOwner
import com.usesenko.app.code.ui.CodeHoldState
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The workspace's hold owner ([CodeHoldOwner]) on the JVM, with a counting fake coordinator. */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeWorkspaceHoldTest {
    private val id = CodeProjectId("4f0c2d38-9b7e-4a51-8d11-2b9c7f6a0e15")

    /** Holds taken minus holds given back, like the coordinator's count. */
    private class Coordinator {
        var holds = 0
        var opens = 0
        var gate: CompletableDeferred<Unit>? = null
        var failure: Exception? = null

        suspend fun open(@Suppress("UNUSED_PARAMETER") id: CodeProjectId) {
            opens += 1
            gate?.await()
            failure?.let { throw it }
            holds += 1
        }

        fun close(@Suppress("UNUSED_PARAMETER") id: CodeProjectId) { holds -= 1 }
    }

    private fun TestScope.owner(coordinator: Coordinator) =
        CodeHoldOwner(CoroutineScope(StandardTestDispatcher(testScheduler)), coordinator::open, coordinator::close)

    @Test
    fun openRecreateClearKeepsOneHold() = runTest {
        val coordinator = Coordinator()
        val owner = owner(coordinator)
        owner.start(id)
        advanceUntilIdle()
        // A recreated activity starts again on the same owner: no second hold.
        owner.start(id)
        advanceUntilIdle()
        assertEquals(1, coordinator.opens)
        assertEquals(1, coordinator.holds)
        assertEquals(CodeHoldState.Open, owner.state.value)
        owner.clear()
        advanceUntilIdle()
        assertEquals(0, coordinator.holds)
        assertEquals(CodeHoldState.Released, owner.state.value)
        // Clearing again gives nothing back twice.
        owner.clear()
        advanceUntilIdle()
        assertEquals(0, coordinator.holds)
    }

    @Test
    fun aFailedOpenHoldsNothingAndSaysWhy() = runTest {
        val coordinator = Coordinator().apply { failure = CodeFailureException(CodeFailure.NotOpen) }
        val owner = owner(coordinator)
        owner.start(id)
        advanceUntilIdle()
        val state = owner.state.value
        assertTrue(state is CodeHoldState.Failed)
        assertEquals(CodeFailure.NotOpen, ((state as CodeHoldState.Failed).error as CodeFailureException).failure)
        owner.clear()
        advanceUntilIdle()
        assertEquals(0, coordinator.holds)
    }

    @Test
    fun clearDuringOpenGivesTheHoldBackWhenTheOpenReturns() = runTest {
        val coordinator = Coordinator().apply { gate = CompletableDeferred() }
        val owner = owner(coordinator)
        owner.start(id)
        advanceUntilIdle()
        assertEquals(CodeHoldState.Opening, owner.state.value)
        owner.clear()
        advanceUntilIdle()
        coordinator.gate!!.complete(Unit)
        advanceUntilIdle()
        assertEquals(1, coordinator.opens)
        assertEquals(0, coordinator.holds)
        assertEquals(CodeHoldState.Released, owner.state.value)
    }
}
