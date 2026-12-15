package com.usesenko.app.ui.settings

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The import sheet's one import at a time. Made-up messages only. */
@OptIn(ExperimentalCoroutinesApi::class)
class SkillImportRunTest {
    @Test fun aSecondImportWhileOneRunsIsRefusedAndNeverStarts() = runTest {
        val run = SkillImportRun()
        val first = CompletableDeferred<String?>()
        var secondRan = false
        assertFalse(run.running)
        assertTrue(run.start(this) { first.await() })
        assertTrue("it counts as running before its first line has run", run.running)
        assertFalse(run.start(this) { secondRan = true; null })
        runCurrent()
        assertFalse(run.start(this) { secondRan = true; null })
        first.complete(null)
        advanceUntilIdle()
        assertFalse(run.running)
        assertFalse(secondRan)
        assertTrue("a later one may start", run.start(this) { null })
        advanceUntilIdle()
    }

    @Test fun aNewAttemptClearsThePreviousErrorAtOnceAndShowsItsOwnWhenItEnds() = runTest {
        val run = SkillImportRun()
        run.start(this) { "made-up first error" }
        advanceUntilIdle()
        assertEquals("made-up first error", run.error)
        val second = CompletableDeferred<String?>()
        run.start(this) { second.await() }
        assertNull("cleared before the new attempt has done anything", run.error)
        runCurrent()
        assertNull(run.error)
        second.complete("made-up second error")
        advanceUntilIdle()
        assertEquals("made-up second error", run.error)
        run.start(this) { null }
        advanceUntilIdle()
        assertNull("a success leaves no message", run.error)
    }

    @Test fun aRefusedSecondImportLeavesTheMessageAlone() = runTest {
        val run = SkillImportRun()
        val first = CompletableDeferred<String?>()
        run.start(this) { first.await() }
        runCurrent()
        run.error = "made-up message"
        assertFalse(run.start(this) { null })
        assertEquals("made-up message", run.error)
        first.complete(null)
        advanceUntilIdle()
    }

    @Test fun anImportStoppedWithItsSheetFreesTheRun() = runTest {
        val run = SkillImportRun()
        val sheet = CoroutineScope(StandardTestDispatcher(testScheduler) + Job())
        run.start(sheet) { CompletableDeferred<String?>().await() }
        runCurrent()
        assertTrue(run.running)
        sheet.cancel()
        runCurrent()
        assertFalse(run.running)
    }
}
