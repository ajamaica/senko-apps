package com.usesenko.app.ui.components

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ProbeSampleSizeTest {
    @Test fun imagesWithinTheCapDecodeInFull() {
        assertEquals(1, probeSampleSize(1024, 1024, 4096))
        assertEquals(1, probeSampleSize(4096, 4096, 4096))
    }

    @Test fun theLongerEdgeDecidesTheSample() {
        assertEquals(2, probeSampleSize(100, 4097, 4096))
        assertEquals(8, probeSampleSize(20000, 100, 4096))
    }

    @Test fun theResultAlwaysFitsTheCap() {
        val sample = probeSampleSize(1, Int.MAX_VALUE, 4096)
        assertTrue(Int.MAX_VALUE / sample <= 4096)
    }

    @Test fun anUnreadableHeaderLeavesDecodingToReportIt() {
        assertEquals(1, probeSampleSize(-1, -1, 4096))
    }
}
