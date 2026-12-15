package com.usesenko.app.office.sheets

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Sheets screen saves 1 s after the last edit, and at once when it goes away. */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetSaverTest {
    @Test fun editsSaveOnceASecondAfterTheLastOne() = runTest {
        val writes = mutableListOf<Long>()
        val saver = SheetSaver(backgroundScope) { writes += it; true }
        saver.opened(1)
        saver.changed(2)
        advanceTimeBy(600)
        saver.changed(3)
        advanceTimeBy(600)
        runCurrent()
        assertEquals("the second edit restarted the wait", emptyList<Long>(), writes)
        assertTrue(saver.dirty)
        advanceTimeBy(500)
        runCurrent()
        assertEquals(listOf(3L), writes)
        assertFalse(saver.dirty)
    }

    @Test fun flushSavesNowAndOnlyWhenSomethingChanged() = runTest {
        val writes = mutableListOf<Long>()
        val saver = SheetSaver(backgroundScope) { writes += it; true }
        saver.opened(1)
        saver.flush()
        assertEquals("nothing unsaved", emptyList<Long>(), writes)
        saver.changed(2)
        saver.flush()
        assertEquals(listOf(2L), writes)
        advanceTimeBy(2_000)
        runCurrent()
        assertEquals("the cancelled debounce never saves again", listOf(2L), writes)
    }

    @Test fun aFailedSaveIsRetriedByTheNextFlush() = runTest {
        var fail = true
        val writes = mutableListOf<Long>()
        val saver = SheetSaver(backgroundScope) { writes += it; !fail }
        saver.opened(5)
        saver.changed(6)
        advanceTimeBy(1_001)
        runCurrent()
        assertTrue(saver.dirty)
        fail = false
        saver.flush()
        assertEquals(listOf(6L, 6L), writes)
        assertFalse(saver.dirty)
    }
}
