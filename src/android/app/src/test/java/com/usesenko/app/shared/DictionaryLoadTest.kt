package com.usesenko.app.shared

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Kotlin side of loading the Chinese dictionary: docs/cleanroom/android/jieba-bridge.md, Fixed after the rewrite. */
class DictionaryLoadTest {
    private val events = mutableListOf<String>()
    private val errors = mutableListOf<String>()
    private var intact = true
    private var answers = ArrayDeque<Boolean>()
    private var copyFailure: Throwable? = null

    private fun loader() = DictionaryLoad(
        intact = { intact },
        copy = { events += "copy"; copyFailure?.let { throw it } },
        load = { events += "load"; answers.removeFirstOrNull() ?: false },
        report = { message, _ -> errors += message },
    )

    @Test fun goodFilesAreLoadedOnceAndNeverCopied() {
        answers.add(true)
        val loader = loader()
        repeat(3) { assertTrue(loader.ensure()) }
        assertTrue(loader.isReady)
        assertEquals(listOf("load"), events)
        assertTrue(errors.isEmpty())
    }

    @Test fun missingFilesAreCopiedBeforeTheFirstLoad() {
        intact = false
        answers.add(true)
        assertTrue(loader().ensure())
        assertEquals(listOf("copy", "load"), events)
    }

    @Test fun aRefusedLoadCopiesTheBundledFilesAgainOnceAndTriesAgain() {
        // What a copy cut short leaves behind: the files are there, and the native load says no.
        answers.addAll(listOf(false, true))
        val loader = loader()
        assertTrue(loader.ensure())
        assertTrue(loader.isReady)
        assertEquals(listOf("load", "copy", "load"), events)
        assertTrue(errors.isEmpty())
        assertTrue(loader.ensure())
        assertEquals(3, events.size)
    }

    @Test fun aLoadThatStillFailsAfterTheRepairGivesUpForThisLaunchWithOneErrorLine() {
        answers.addAll(listOf(false, false, true, true))
        val loader = loader()
        assertFalse(loader.ensure())
        assertEquals(listOf("load", "copy", "load"), events)
        assertEquals(1, errors.size)
        // Every later call answers at once: no copy, no load, no further line.
        repeat(5) { assertFalse(loader.ensure()) }
        assertFalse(loader.isReady)
        assertEquals(3, events.size)
        assertEquals(1, errors.size)
    }

    @Test fun freshlyCopiedFilesThatDoNotLoadAreNotCopiedASecondTime() {
        intact = false
        val loader = loader()
        assertFalse(loader.ensure())
        assertEquals(listOf("copy", "load"), events)
        assertEquals(1, errors.size)
        assertFalse(loader.ensure())
        assertEquals(2, events.size)
    }

    @Test fun aCopyThatThrowsGivesUpForThisLaunchWithOneErrorLine() {
        intact = false
        copyFailure = java.io.IOException("no space")
        val loader = loader()
        repeat(4) { assertFalse(loader.ensure()) }
        assertEquals(listOf("copy"), events)
        assertEquals(1, errors.size)
    }

    @Test fun aRepairCopyThatThrowsGivesUpToo() {
        answers.add(false)
        copyFailure = java.io.IOException("no space")
        val loader = loader()
        repeat(3) { assertFalse(loader.ensure()) }
        assertEquals(listOf("load", "copy"), events)
        assertEquals(1, errors.size)
    }
}
