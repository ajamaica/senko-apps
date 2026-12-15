package com.usesenko.app.agent

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ToolLoopDetectorTest {
    private val noArgs = emptyMap<String, Any?>()

    private fun ToolLoopDetector.repeatRecord(times: Int, tool: String, params: Map<String, Any?>, result: String?, error: String? = null) =
        (1..times).map { record(tool, params, result, error) }

    private fun List<LoopCheckResult>.warnings() = count { it.level == Level.WARNING }

    private fun assertMessage(result: LoopCheckResult, vararg parts: String) =
        parts.forEach { assertTrue("missing <$it> in ${result.message}", result.message.orEmpty().contains(it)) }

    // Post-execution warnings and throttling

    @Test
    fun pollWarningIsThrottledButPreChecksAreNot() {
        val detector = ToolLoopDetector()
        repeat(30) { index ->
            val result = detector.record("command_status", noArgs, "waiting")
            val call = index + 1
            assertEquals("call $call", if (call == 10) Level.WARNING else Level.NONE, result.level)
            if (call == 10) repeat(2) { assertEquals(Level.WARNING, detector.check("command_status", noArgs).level) }
        }
        assertMessage(detector.check("command_status", noArgs), "global circuit breaker")
    }

    @Test
    fun fewRepeatsStayQuiet() {
        val detector = ToolLoopDetector()
        val params = mapOf("path" to "/foo")
        for (index in 0 until 9) {
            assertEquals(Level.NONE, detector.check("file_read", params).level)
            assertEquals(Level.NONE, detector.record("file_read", params, "ok-$index").level)
        }
    }

    @Test
    fun repeatWarningsComeOncePerThresholdStep() {
        val detector = ToolLoopDetector()
        val params = mapOf("path" to "/foo")
        val warnings = (1..20).count {
            detector.check("file_read", params)
            detector.record("file_read", params, "ok").level == Level.WARNING
        }
        assertEquals(2, warnings)
    }

    @Test
    fun pollWarningsUsePollingWording() {
        val warnings = ToolLoopDetector().repeatRecord(15, "command_status", mapOf("id" to "job-1"), "running")
            .filter { it.level == Level.WARNING }
        assertTrue("no warning in 15 identical polls", warnings.isNotEmpty())
        warnings.forEach { assertMessage(it, "Stop polling") }
    }

    @Test
    fun argumentOrderDoesNotMatter() {
        val detector = ToolLoopDetector()
        val forward = linkedMapOf<String, Any?>("a" to 1, "b" to 2)
        val backward = linkedMapOf<String, Any?>("b" to 2, "a" to 1)
        val results = detector.repeatRecord(5, "custom_tool", forward, "ok") + detector.repeatRecord(5, "custom_tool", backward, "ok")
        assertEquals(1, results.warnings())
    }

    @Test
    fun toolTitleIsIgnoredWhenComparingArguments() {
        val detector = ToolLoopDetector()
        for (n in 1..10) detector.record("file_read", mapOf("path" to "/etc/hostname", "tool_title" to "Read /etc/hostname #$n"), "localhost")
        val next = detector.check("file_read", mapOf("path" to "/etc/hostname", "tool_title" to "Read /etc/hostname #11"))
        assertNotEquals(Level.NONE, next.level)
    }

    @Test
    fun resetClearsHistoryAndWarningSteps() {
        val detector = ToolLoopDetector()
        val params = mapOf("path" to "/foo")
        detector.repeatRecord(10, "file_read", params, "ok")
        detector.reset()
        assertTrue(detector.historySnapshot().isEmpty())
        assertEquals(1, detector.repeatRecord(10, "file_read", params, "ok").warnings())
    }

    // Unknown tool repeats

    @Test
    fun missingToolIsCountedByTheNameInTheError() {
        val detector = ToolLoopDetector()
        detector.repeatRecord(9, "wrapper", noArgs, null, "unknown tool: ghost")
        assertEquals(Level.NONE, detector.check("ghost", noArgs).level)
        detector.record("wrapper", noArgs, null, "unknown tool: ghost")
        val blocked = detector.check("ghost", noArgs)
        assertEquals(Level.CRITICAL, blocked.level)
        assertMessage(blocked, "10 times")
    }

    @Test
    fun blockedMissingToolMessageNamesTheTool() {
        val detector = ToolLoopDetector()
        detector.repeatRecord(10, "foobar", noArgs, null, "Error: unknown tool: foobar")
        val blocked = detector.check("foobar", noArgs)
        assertEquals(Level.CRITICAL, blocked.level)
        assertMessage(blocked, "foobar", "LOOP BLOCKED")
    }

    @Test
    fun differentMissingToolBreaksTheStreak() {
        val detector = ToolLoopDetector()
        detector.repeatRecord(10, "foobar", noArgs, null, "unknown tool: foobar")
        detector.record("bazquux", noArgs, null, "unknown tool: bazquux")
        assertNotEquals(Level.CRITICAL, detector.check("foobar", noArgs).level)
    }

    @Test
    fun notFoundInRegistryWordingIsRecognised() {
        val detector = ToolLoopDetector()
        detector.repeatRecord(10, "ghost", noArgs, null, "tool 'ghost' not found in registry")
        assertEquals(Level.CRITICAL, detector.check("ghost", noArgs).level)
    }

    @Test
    fun ordinaryErrorIsNotAMissingTool() {
        val detector = ToolLoopDetector()
        val params = mapOf("path" to "/x")
        detector.repeatRecord(10, "file_read", params, null, "Error: file not found: /x")
        assertFalse(detector.check("file_read", params).message.orEmpty().contains("unavailable tool"))
    }

    // Polling without progress

    @Test
    fun tenIdenticalPollsWarn() {
        val detector = ToolLoopDetector()
        val params = mapOf("id" to "job-1")
        detector.repeatRecord(9, "command_status", params, "running")
        assertEquals(Level.NONE, detector.check("command_status", params).level)
        val tenth = detector.record("command_status", params, "running")
        assertEquals(Level.WARNING, tenth.level)
        assertMessage(tenth, "Stop polling")
    }

    @Test
    fun twentyIdenticalPollsBlock() {
        val detector = ToolLoopDetector()
        val params = mapOf("id" to "job-1")
        detector.repeatRecord(20, "command_status", params, "running")
        val blocked = detector.check("command_status", params)
        assertEquals(Level.CRITICAL, blocked.level)
        assertMessage(blocked, "Session execution blocked")
    }

    @Test
    fun changedResultResetsThePollStreak() {
        val detector = ToolLoopDetector()
        val params = mapOf("id" to "job-1")
        detector.repeatRecord(9, "command_status", params, "running")
        detector.record("command_status", params, "completed")
        assertEquals(Level.NONE, detector.check("command_status", params).level)
    }

    @Test
    fun processPollActionCountsAsPolling() {
        val detector = ToolLoopDetector()
        val params = mapOf("action" to "poll", "id" to "p1")
        detector.repeatRecord(10, "process", params, "still_running")
        assertEquals(Level.WARNING, detector.check("process", params).level)
    }

    @Test
    fun unrelatedToolsInBetweenDoNotBreakThePollStreak() {
        val detector = ToolLoopDetector(ToolLoopConfig(historySize = 60))
        val params = mapOf<String, Any?>("id" to 1)
        repeat(20) {
            detector.record("command_status", params, "same")
            detector.record("file_read", noArgs, "anything")
        }
        assertEquals(Level.CRITICAL, detector.check("command_status", params).level)
        detector.record("command_status", params, "changed")
        assertEquals(Level.NONE, detector.check("command_status", params).level)
    }

    @Test
    fun upperCasePollActionStillCounts() {
        val detector = ToolLoopDetector()
        detector.reset()
        val params = mapOf("action" to "POLL")
        detector.repeatRecord(20, "process", params, "same")
        assertEquals(Level.CRITICAL, detector.check("process", params).level)
    }

    // Global circuit breaker

    @Test
    fun thirtyIdenticalOutcomesTripTheBreaker() {
        val detector = ToolLoopDetector()
        val params = mapOf("k" to "v")
        detector.repeatRecord(30, "custom_widget", params, "no-progress")
        val blocked = detector.check("custom_widget", params)
        assertEquals(Level.CRITICAL, blocked.level)
        assertMessage(blocked, "global circuit breaker")
    }

    @Test
    fun changingOutcomesDoNotTripTheBreaker() {
        val detector = ToolLoopDetector()
        val params = mapOf("k" to "v")
        for (n in 0 until 30) detector.record("custom_widget", params, "result-$n")
        val result = detector.check("custom_widget", params)
        assertFalse(result.level == Level.CRITICAL && result.message.orEmpty().contains("global circuit breaker"))
    }

    // History eviction

    @Test
    fun oldRecordsAreEvicted() {
        val detector = ToolLoopDetector()
        detector.repeatRecord(10, "file_read", noArgs, "same")
        for (id in 0 until 30) detector.record("other", mapOf("id" to id), "different")
        assertEquals(Level.NONE, detector.check("file_read", noArgs).level)
    }

    // Config validation

    @Test(expected = IllegalArgumentException::class)
    fun warningMustBeBelowCritical() {
        ToolLoopConfig(warningThreshold = 10, criticalThreshold = 10)
    }

    @Test(expected = IllegalArgumentException::class)
    fun criticalMustBeBelowTheBreaker() {
        ToolLoopConfig(criticalThreshold = 30, globalCircuitBreakerThreshold = 30)
    }
}
