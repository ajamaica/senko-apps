package com.usesenko.app.sandbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

/** What a reset does when it fails part way: docs/cleanroom/android/sandbox-kernel.md, rule R4 as fixed. */
class ResetRollbackTest {
    @get:Rule val temporary = TemporaryFolder()

    private val events = mutableListOf<String>()
    private var pointerFailure: Throwable? = null
    private val failure = IllegalStateException("the reset failed")

    private val rollback = ResetRollback<String>(
        cancel = { events += "cancel $it" },
        resume = { events += "resume $it" },
        restorePointer = { events += "pointer $it"; pointerFailure?.let { failure -> throw failure } },
        makeCurrent = { events += "current $it" },
        keepCurrent = { events += "keep $it" },
        retireSessions = { events += "retire" },
        discardAttempt = { events += "discard" },
    )

    @Test fun aLateFailurePutsThePreviousRuntimeBackAndThenDeletesWhatTheAttemptMade() {
        rollback.undo("new", "old", candidateIsCurrent = true, pointerMoved = true, failure = failure)
        // The pointer first: everything after depends on whether it could be rewritten.
        assertEquals(listOf("pointer old", "retire", "cancel new", "current old", "resume old", "discard"), events)
        assertTrue(failure.suppressed.isEmpty())
    }

    @Test fun whenThePointerCannotBeRewrittenTheNewRuntimeStaysCurrentInMemoryToo() {
        pointerFailure = IOException("disk")
        rollback.undo("new", "old", candidateIsCurrent = true, pointerMoved = true, failure = failure)
        // Disk still names the new runtime, so memory does too: not cancelled, nothing deleted,
        // the previous one neither made current nor woken.
        assertEquals(listOf("pointer old", "resume new", "keep new"), events)
        assertSame(pointerFailure, failure.suppressed.single())
    }

    @Test fun anEarlyFailureNeverTouchesThePointerAndDeletesWhatTheAttemptMade() {
        rollback.undo("new", "old", candidateIsCurrent = false, pointerMoved = false, failure = failure)
        assertEquals(listOf("retire", "cancel new", "resume old", "discard"), events)
    }

    @Test fun aFailureBeforeTheNewRuntimeExistsStillDeletesItsFolderAndBackup() {
        rollback.undo(null, "old", candidateIsCurrent = false, pointerMoved = false, failure = failure)
        assertEquals(listOf("retire", "resume old", "discard"), events)
    }

    @Test fun aFailureWhileThePointerWasBeingMovedKeepsTheNewFolderWhenThePointerCannotBePutBack() {
        // Which runtime the disk names is not known for sure here, so nothing is deleted.
        pointerFailure = IOException("disk")
        rollback.undo("new", "old", candidateIsCurrent = false, pointerMoved = true, failure = failure)
        assertEquals(listOf("pointer old", "retire", "cancel new", "resume old"), events)
        assertEquals(1, failure.suppressed.size)
    }

    @Test fun withNoPreviousRuntimeALateFailureKeepsTheNewOneUsable() {
        rollback.undo("new", null, candidateIsCurrent = true, pointerMoved = true, failure = failure)
        assertEquals(listOf("resume new", "keep new"), events)
    }

    @Test fun withNoPreviousRuntimeAnEarlyFailureDeletesWhatTheAttemptMade() {
        rollback.undo("new", null, candidateIsCurrent = false, pointerMoved = false, failure = failure)
        assertEquals(listOf("retire", "cancel new", "discard"), events)
    }

    // ── The pointer on disk ────────────────────────────────────────────────

    @Test fun goingBackToAGenerationRewritesThePointerThroughTheRuntime() {
        val base = temporary.newFolder("senko-runtime")
        val generation = File(base, "generation-0").apply { mkdirs() }
        val activated = mutableListOf<File>()
        selectRuntimeDirectory(base, generation) { activated += it }
        assertEquals(listOf(generation), activated)
    }

    @Test fun goingBackToThePreGenerationStoreRemovesEveryPointerFile() {
        val base = temporary.newFolder("senko-runtime")
        for (name in listOf("current", "current.bak", "current.new")) File(base, name).writeText("generation-x")
        File(base, "store").mkdirs()
        selectRuntimeDirectory(base, base) { throw AssertionError("the base has no pointer to write") }
        assertEquals(listOf("store"), base.list()!!.toList())
        // Nothing to remove is fine too.
        selectRuntimeDirectory(base, base) { throw AssertionError("the base has no pointer to write") }
    }

    @Test fun aPointerFileThatCannotBeRemovedIsAFailureNotASilentHalfRollback() {
        val base = temporary.newFolder("senko-runtime")
        // A folder that is not empty cannot be deleted as a file.
        File(base, "current/held").mkdirs()
        val thrown = runCatching { selectRuntimeDirectory(base, base) {} }.exceptionOrNull()
        assertTrue(thrown is IOException)
        assertFalse(File(base, "store").exists())
    }
}
