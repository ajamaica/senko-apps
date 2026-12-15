package com.usesenko.app.main

import java.io.File
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class CrashSavesTest {
    private val zip = File("crash.zip")
    private val events = mutableListOf<String>()

    private fun TestScope.saves() = CrashSaves(backgroundScope, StandardTestDispatcher(testScheduler))

    @Test fun `the restart waits for a running copy`() = runTest {
        val saves = saves()
        val copyMayEnd = CompletableDeferred<Unit>()
        saves.begin(zip) { events += "done" }
        saves.finish(write = { copyMayEnd.await(); events += "written" }, afterWrite = { events += "opened" })
        runCurrent()

        // What a recreated Activity does when it finds no pending dialog.
        saves.whenIdle { events += "restart" }
        runCurrent()
        assertEquals(emptyList<String>(), events)

        copyMayEnd.complete(Unit)
        runCurrent()
        assertEquals(listOf("written", "opened", "done", "restart"), events)
    }

    @Test fun `the restart waits for a picker left open across a recreation`() = runTest {
        val saves = saves()
        saves.begin(zip) { events += "done" }
        saves.whenIdle { events += "restart" }
        assertEquals(emptyList<String>(), events)

        // The replacement Activity receives the result, for the pick the old one started.
        saves.finish(write = { events += "written" }, afterWrite = {})
        runCurrent()
        assertEquals(listOf("written", "done", "restart"), events)
    }

    @Test fun `every recreated Activity waits for the same save`() = runTest {
        val saves = saves()
        val copyMayEnd = CompletableDeferred<Unit>()
        saves.begin(zip) { events += "done" }
        saves.finish(write = { copyMayEnd.await() }, afterWrite = {})
        runCurrent()
        saves.whenIdle { events += "first" }
        saves.whenIdle { events += "second" }
        assertEquals(emptyList<String>(), events)

        copyMayEnd.complete(Unit)
        runCurrent()
        assertEquals(listOf("done", "first", "second"), events)
    }

    @Test fun `the restart waits for both of two running copies`() = runTest {
        val saves = saves()
        val firstMayEnd = CompletableDeferred<Unit>()
        val secondMayEnd = CompletableDeferred<Unit>()
        saves.begin(zip) { events += "first done" }
        saves.finish(write = { firstMayEnd.await() }, afterWrite = {})
        saves.begin(zip) { events += "second done" }
        saves.finish(write = { secondMayEnd.await() }, afterWrite = {})
        runCurrent()
        saves.whenIdle { events += "restart" }

        firstMayEnd.complete(Unit)
        runCurrent()
        assertEquals(listOf("first done"), events)

        secondMayEnd.complete(Unit)
        runCurrent()
        assertEquals(listOf("first done", "second done", "restart"), events)
    }

    @Test fun `a replaced pick cannot restart around the new one`() = runTest {
        val saves = saves()
        saves.begin(zip) { saves.whenIdle { events += "restart" }; events += "first done" }
        saves.begin(zip) { events += "second done" }
        assertEquals(listOf("first done"), events)

        saves.finish(write = { events += "written" }, afterWrite = {})
        runCurrent()
        assertEquals(listOf("first done", "written", "second done", "restart"), events)
    }

    @Test fun `done queued from inside itself still runs after the save closes`() = runTest {
        val saves = saves()
        saves.begin(zip) { saves.whenIdle { events += "restart" }; events += "done" }
        saves.abandon()
        assertEquals(listOf("done", "restart"), events)
    }

    @Test fun `a failed copy settles once and opens nothing`() = runTest {
        val saves = saves()
        saves.begin(zip) { events += "done" }
        saves.finish(write = { throw IOException("full") }, afterWrite = { events += "opened" })
        runCurrent()
        saves.whenIdle { events += "restart" }
        assertEquals(listOf("done", "restart"), events)
    }

    @Test fun `a cancelled picker settles at once`() = runTest {
        val saves = saves()
        saves.begin(zip) { events += "done" }
        saves.abandon()
        saves.abandon()
        assertEquals(listOf("done"), events)
    }

    @Test fun `a result with no open pick does nothing`() = runTest {
        val saves = saves()
        saves.finish(write = { events += "written" }, afterWrite = {})
        runCurrent()
        assertEquals(emptyList<String>(), events)
    }

    @Test fun `nothing open restarts immediately`() = runTest {
        saves().whenIdle { events += "restart" }
        assertEquals(listOf("restart"), events)
    }
}
