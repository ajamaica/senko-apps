package com.usesenko.app.browser

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class InterceptedDialogQueueTest {
    private fun queue(capacity: Int = InterceptedDialogQueue.DEFAULT_MAX_EVENTS) = InterceptedDialogQueue(capacity)

    private fun InterceptedDialogQueue.add(
        message: String = "hello",
        kind: String = "alert",
        defaultText: String? = null,
        pageURL: String? = "https://example.com/",
        response: String = "(dismissed)",
    ) = record(kind, message, defaultText, pageURL, response)

    private fun assertContainsAll(report: String, vararg parts: String) =
        parts.forEach { assertTrue("missing <$it> in:\n$report", report.contains(it)) }

    @Test
    fun emptyQueueHasNoReport() {
        assertNull(queue().drainReport())
    }

    @Test
    fun alertReportQuotesMessageResponseAndPage() {
        val report = queue().apply { add("ALERT-MSG") }.drainReport()!!
        assertContainsAll(report, "alert()", "\"ALERT-MSG\"", "`(dismissed)`", "https://example.com/", "show a dialog")
    }

    @Test
    fun confirmReportShowsTheAnswer() {
        val report = queue().apply { add("Delete everything?", kind = "confirm", response = "false") }.drainReport()!!
        assertContainsAll(report, "confirm()", "`false`")
    }

    @Test
    fun promptReportShowsTheDefaultText() {
        val report = queue().apply { add("Your name?", kind = "prompt", defaultText = "anon", response = "null") }.drainReport()!!
        assertContainsAll(report, "prompt()", "[default text: \"anon\"]", "`null`")
    }

    @Test
    fun severalDialogsArePlural() {
        val report = queue().apply { add(); add() }.drainReport()!!
        assertContainsAll(report, "show 2 dialogs")
    }

    @Test
    fun eachDialogIsReportedOnce() {
        val dialogs = queue().apply { add("once") }
        assertContainsAll(dialogs.drainReport()!!, "once")
        assertNull(dialogs.drainReport())
    }

    @Test
    fun oldestDialogsAreEvicted() {
        val dialogs = queue(3).apply { (1..4).forEach { add("m$it") } }
        assertEquals(3, dialogs.size)
        val report = dialogs.drainReport()!!
        assertFalse(report.contains("m1"))
        assertContainsAll(report, "m2", "m4")
    }

    @Test
    fun droppedDialogsAreCounted() {
        val plural = queue(2).apply { (0..4).forEach { add("m$it") } }.drainReport()!!
        assertContainsAll(plural, "(3 earlier dialogs dropped", "most recent 2")

        val singular = queue(1).apply { add("a"); add("b") }.drainReport()!!
        assertContainsAll(singular, "(1 earlier dialog dropped")
    }

    @Test
    fun drainingResetsTheDropCount() {
        val dialogs = queue(1).apply { add(); add() }
        assertContainsAll(dialogs.drainReport()!!, "1 earlier dialog dropped")
        dialogs.add()
        assertFalse(dialogs.drainReport()!!.contains("dropped"))
    }

    @Test
    fun reportTellsTheModelHowToProceed() {
        val report = queue().apply { add() }.drainReport()!!
        assertContainsAll(report, "execute_js", "NOT shown to the user")
        assertTrue(report.trimEnd().endsWith("[Original tool result below]"))
    }

    @Test
    fun missingPageUrlIsLeftOut() {
        val report = queue().apply { add("no-url", pageURL = null) }.drainReport()!!
        assertContainsAll(report, "no-url")
        assertFalse(report.contains(" on null"))
    }

    @Test
    fun concurrentRecordsAreNotLost() {
        val dialogs = queue(1000)
        val threads = (0 until 8).map { thread ->
            Thread { repeat(50) { n -> dialogs.add("t$thread-$n") } }
        }
        threads.forEach(Thread::start)
        threads.forEach(Thread::join)
        assertEquals(400, dialogs.size)
    }
}
