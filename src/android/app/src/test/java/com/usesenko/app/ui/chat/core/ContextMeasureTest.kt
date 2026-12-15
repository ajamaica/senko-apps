package com.usesenko.app.ui.chat.core

import com.usesenko.app.ui.chat.core.ContextMeasure.Reading
import org.junit.Assert.assertEquals
import org.junit.Test

/** The estimate corrected by what the provider counted for the last request; the same cases as iOS. */
class ContextMeasureTest {

    @Test
    fun `without a reading the estimate stands`() {
        assertEquals(50_000, ContextMeasure.measured(50_000, null))
        assertEquals(500, ContextMeasure.measured(500, Reading(reported = 900, estimated = 0)))
    }

    @Test
    fun `the provider's shortfall is added while the request has only grown`() {
        // The provider counted 30K more than the estimate did; the request has grown by 10K since.
        assertEquals(90_000, ContextMeasure.measured(60_000, Reading(reported = 80_000, estimated = 50_000)))
        // The same request: exactly the provider's count.
        assertEquals(80_000, ContextMeasure.measured(50_000, Reading(reported = 80_000, estimated = 50_000)))
    }

    @Test
    fun `the shortfall shrinks with a request that a compaction shrank`() {
        assertEquals(16_000, ContextMeasure.measured(10_000, Reading(reported = 80_000, estimated = 50_000)))
    }

    @Test
    fun `an estimate that ran high is left alone`() {
        assertEquals(60_000, ContextMeasure.measured(60_000, Reading(reported = 40_000, estimated = 50_000)))
    }

    @Test
    fun `a nonsense report counts for three times its estimate at most`() {
        assertEquals(4_000, ContextMeasure.measured(1_000, Reading(reported = 9_000_000, estimated = 1_000)))
        assertEquals(Int.MAX_VALUE, ContextMeasure.measured(Int.MAX_VALUE - 5, Reading(reported = Int.MAX_VALUE, estimated = 1_000)))
    }
}
