package com.usesenko.app.sandbox

import org.junit.Assert.*
import org.junit.Test

class ShellCommandOutputTest {
    @Test fun everyMarkerBoundaryAndUnicodeTextSurvives() {
        val text = "hello 世界 🐈\n__SENKO_DONE_abc_EXIT_17__\n"
        for (boundary in 0..text.length) {
            val emitted = StringBuilder()
            val output = ShellCommandOutput("abc", onText = emitted::append)
            val first = output.append(text.substring(0, boundary))
            val second = output.append(text.substring(boundary))
            assertEquals(17, first ?: second)
            assertEquals("hello 世界 🐈\n", output.output())
            assertEquals(output.output(), emitted.toString())
        }
    }
    @Test fun markerMayArriveOneCharacterAtATime() {
        val output = ShellCommandOutput("abc")
        val text = "before__SENKO_DONE_abc_EXIT_255__"
        var code: Int? = null
        for (character in text) code = output.append(character.toString())
        assertEquals(255, code)
        assertEquals("before", output.output())
    }
    @Test fun outputLimitDoesNotHideCompletionOrFloodCallbacks() {
        val emitted = StringBuilder()
        val output = ShellCommandOutput("abc", maximum = 100, onText = emitted::append)
        repeat(1000) { assertNull(output.append("x".repeat(1024))) }
        assertEquals(0, output.append("__SENKO_DONE_abc_EXIT_0__"))
        assertEquals(100, emitted.length)
        assertEquals("x".repeat(100) + "\n[Output truncated]\n", output.output())
    }
    @Test fun malformedMarkersAndIncompleteEofRemainOutput() {
        val output = ShellCommandOutput("abc")
        val text = "__SENKO_DONE_abc_EXIT_999__ and __SENKO_DONE_abc_EXIT_no__ and __SENKO_DONE_ab"
        assertNull(output.append(text))
        assertEquals(text, output.output(endOfStream = true))
    }
}
