package com.usesenko.app.code.senko

import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource
import kotlin.time.TimeSource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Code's lock, the rule itself on an injected clock (Phase 3 Task 8; the engine cases, `typingDuringApplyBecomesPending`
 * included, are CodePendingDeviceTest's): typing within 10 s or unsaved changes make an edit wait; the outline of a
 * waiting change; a suggestion applied to the text as it is then.
 */
class CodePendingTest {
    private val clock = TestTimeSource()

    @Test fun recentTypingMakesEditPending() {
        val typed = clock.markNow()
        clock += 9.seconds
        assertTrue(CodePendingSuggestions.waits(dirty = false, typed = typed, now = clock.markNow()))
    }

    @Test fun oldTypingAppliesDirectly() {
        val typed = clock.markNow()
        clock += 11.seconds
        assertFalse(CodePendingSuggestions.waits(dirty = false, typed = typed, now = clock.markNow()))
        assertFalse("never typed", CodePendingSuggestions.waits(dirty = false, typed = null, now = clock.markNow()))
    }

    @Test fun unsavedEditsMakeEditPending() {
        val typed = clock.markNow()
        clock += 30.seconds
        assertTrue(CodePendingSuggestions.waits(dirty = true, typed = typed, now = clock.markNow()))
        assertTrue(CodePendingSuggestions.waits(dirty = true, typed = null, now = clock.markNow()))
    }

    /** Marks of two clocks can't be compared: the edit waits rather than lands over typing. */
    @Test fun anotherClockCountsAsTyping() {
        assertTrue(CodePendingSuggestions.waits(dirty = false, typed = clock.markNow(), now = TimeSource.Monotonic.markNow()))
    }

    @Test fun outlineCoversTheLinesTheChangeApplies() {
        val pending = CodePendingSuggestions.Pending("p", "a.txt", "k", 3, oldString = "two\nthree", newString = "x")
        assertEquals(listOf(1..2), CodePendingSuggestions.lines(pending, "one\ntwo\nthree\nfour\n"))
        assertEquals(emptyList<IntRange>(), CodePendingSuggestions.lines(pending, "one\nfour\n"))
        val all = pending.copy(oldString = "o", replaceAll = true)
        assertEquals(listOf(0..0, 1..1, 3..3), CodePendingSuggestions.lines(all, "one\ntwo\nthree\nfour\n"))
        val lineBreak = pending.copy(oldString = "\n")
        assertEquals("a match ending in a line break outlines its own line only", listOf(0..0), CodePendingSuggestions.lines(lineBreak, "# Demo\n"))
    }

    @Test fun acceptMatchesAgainOnTheTextAsItIsNow() {
        assertEquals("Zone\nTWO\n", CodeFileTools.matched("two", "TWO", all = false, text = "Zone\ntwo\n"))
        assertNull("the person changed the lines", CodeFileTools.matched("two", "TWO", all = false, text = "one\nt!wo\n"))
        assertNull("two places, not replace_all", CodeFileTools.matched("a", "b", all = false, text = "a a"))
        assertEquals("b b", CodeFileTools.matched("a", "b", all = true, text = "a a"))
    }
}
