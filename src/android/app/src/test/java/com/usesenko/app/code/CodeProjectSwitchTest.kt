package com.usesenko.app.code

import com.usesenko.app.code.ui.CodeProjectSwitch
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Another project's chat row while a project is open (CodeActivity.onNewIntent): the open workspace closes first, then
 * the other project opens, once, whatever the taps; a close that fails or stalls still opens it.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeProjectSwitchTest {
    private class Workspace {
        var closes = 0
        val release = CompletableDeferred<Unit>()
        var failure: Exception? = null
        var stall = false

        suspend fun close() {
            closes += 1
            if (stall) awaitCancellation()
            release.await()
            failure?.let { throw it }
        }
    }

    private fun TestScope.switch(workspace: Workspace) =
        CodeProjectSwitch<String>(CoroutineScope(StandardTestDispatcher(testScheduler)), close = workspace::close, waitMillis = 10_000)

    @Test fun theOtherProjectOpensOnlyAfterTheClose() = runTest {
        val workspace = Workspace()
        val switch = switch(workspace)
        val opened = mutableListOf<String>()
        assertTrue(switch.request("b") { opened += it })
        runCurrent()
        assertEquals(1, workspace.closes)
        assertTrue("nothing opens while the close runs", opened.isEmpty())
        assertTrue(switch.inProgress)
        workspace.release.complete(Unit)
        advanceUntilIdle()
        assertEquals(listOf("b"), opened)
        assertFalse(switch.inProgress)
    }

    @Test fun aSecondTapDuringTheCloseMakesOneCloseAndOneOpenOfTheNewest() = runTest {
        val workspace = Workspace()
        val switch = switch(workspace)
        val opened = mutableListOf<String>()
        assertTrue(switch.request("b") { opened += it })
        runCurrent()
        // Tapped again (another row) before the close has finished: the newest row wins, nothing more starts.
        assertFalse(switch.request("c") { opened += "second:$it" })
        runCurrent()
        workspace.release.complete(Unit)
        advanceUntilIdle()
        assertEquals(1, workspace.closes)
        assertEquals("one open, of the newest row", listOf("second:c"), opened)
    }

    @Test fun aCloseThatFailsStillOpensTheOtherProject() = runTest {
        val workspace = Workspace().apply { failure = IllegalStateException("close failed") }
        val switch = switch(workspace)
        val opened = mutableListOf<String>()
        switch.request("b") { opened += it }
        workspace.release.complete(Unit)
        advanceUntilIdle()
        assertEquals(listOf("b"), opened)
    }

    @Test fun aCloseThatStallsOpensTheOtherProjectAfterTheWait() = runTest {
        val workspace = Workspace().apply { stall = true }
        val switch = switch(workspace)
        val opened = mutableListOf<String>()
        switch.request("b") { opened += it }
        advanceTimeBy(9_000)
        runCurrent()
        assertTrue(opened.isEmpty())
        advanceTimeBy(2_000)
        runCurrent()
        assertEquals(listOf("b"), opened)
    }
}
