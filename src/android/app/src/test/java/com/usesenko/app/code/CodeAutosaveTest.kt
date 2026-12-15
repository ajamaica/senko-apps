package com.usesenko.app.code

import com.usesenko.app.code.core.CodeAutosave
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestCoroutineScheduler
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** [CodeAutosave] on virtual time ([TestCoroutineScheduler]). iOS twin: CodeEditorTests' autosave tests. */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeAutosaveTest {
    @Test
    fun autosaveWaitsTwoSecondsAfterLastKey() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val saves = mutableListOf<Long>()
        val autosave = CodeAutosave(backgroundScope, delayMillis = 2_000) { saves += testScheduler.currentTime }

        autosave.touched()                       // 0 s
        advanceTimeBy(1_500); runCurrent()
        autosave.touched()                       // 1.5 s
        advanceTimeBy(1_500); runCurrent()
        autosave.touched()                       // 3 s
        advanceTimeBy(1_900); runCurrent()
        assertEquals("nothing saves while keys keep coming", emptyList<Long>(), saves)
        advanceTimeBy(100); runCurrent()
        assertEquals(listOf(5_000L), saves)
        advanceTimeBy(5_000); runCurrent()
        assertEquals("one save for the run", listOf(5_000L), saves)

        // A flush with nothing pending saves nothing; one with a pending key saves at once.
        autosave.flush()
        assertEquals(1, saves.size)
        autosave.touched()
        assertTrue(autosave.hasPending)
        autosave.flush()
        assertEquals(2, saves.size)
        assertFalse(autosave.hasPending)
        advanceTimeBy(10_000); runCurrent()
        assertEquals("the flushed save isn't repeated by the timer", 2, saves.size)
    }

    /** Flushes that wait on one save never start a second save while another runs. */
    @Test
    fun flushesNeverOverlapSaves() = runTest {
        var running = 0
        var most = 0
        var saves = 0
        val gates = mutableListOf<CompletableDeferred<Unit>>()
        val autosave = CodeAutosave(backgroundScope, delayMillis = 3_600_000) {
            running += 1
            most = maxOf(most, running)
            saves += 1
            val gate = CompletableDeferred<Unit>()
            gates += gate
            gate.await()
            running -= 1
        }
        suspend fun TestScope.finishSave() {
            runCurrent()
            gates.removeAt(0).complete(Unit)
            runCurrent()
        }
        autosave.touched()
        val a = launch { autosave.flush() }
        runCurrent()
        assertEquals(1, saves)
        autosave.touched()
        val b = launch { autosave.flush() }
        val c = launch { autosave.flush() }
        runCurrent()
        assertEquals("a flush waits for the running save", 1, saves)
        finishSave()                        // save 1 ends; one waiter starts save 2
        assertEquals(2, saves)
        autosave.touched()
        val d = launch { autosave.flush() }
        runCurrent()
        assertEquals("a flush waits for the running save", 2, saves)
        finishSave()                        // save 2 ends; d starts save 3
        assertEquals(3, saves)
        finishSave()
        listOf(a, b, c, d).forEach { it.join() }
        assertEquals("saves never overlap", 1, most)
        assertEquals(3, saves)
    }

    /** A failed save stays pending (the next flush tries again) and the flush throws it. */
    @Test
    fun failedSaveStaysPending() = runTest {
        var fail = true
        var saves = 0
        val autosave = CodeAutosave(backgroundScope, delayMillis = 2_000) {
            saves += 1
            if (fail) throw IllegalStateException("disk")
        }
        autosave.touched()
        try {
            autosave.flush()
            fail("the save's failure is thrown")
        } catch (expected: IllegalStateException) {
        }
        assertTrue(autosave.hasPending)
        fail = false
        autosave.flush()
        assertEquals(2, saves)
        assertFalse(autosave.hasPending)
        advanceUntilIdle()
        assertEquals(2, saves)
    }
}
