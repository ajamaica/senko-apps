package com.usesenko.app.ui.chat.core

import org.junit.Assert.assertEquals
import org.junit.Test

class StreamFlushPolicyTest {

    @Test
    fun `each tier boundary switches at its limit`() {
        val expected = mapOf(
            0 to 200L, 499 to 200L, 500 to 300L, 1_999 to 300L, 2_000 to 500L, 31_999 to 500L,
            32_000 to 1_000L, 63_999 to 1_000L, 64_000 to 1_500L, 127_999 to 1_500L, 128_000 to 2_000L,
            Int.MAX_VALUE to 2_000L,
        )
        expected.forEach { (len, ms) -> assertEquals("len=$len", ms, StreamFlushPolicy.intervalMs(len)) }
    }

    @Test
    fun `newline fast path thresholds`() {
        assertEquals(50, StreamFlushPolicy.NEWLINE_MIN_CHARS)
        assertEquals(5_000, StreamFlushPolicy.NEWLINE_MAX_LEN)
    }
}
