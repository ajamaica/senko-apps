package com.usesenko.app.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The display cap keeps any decoded image under the hardware canvas ceiling. The real decode and draw
 * are proven on device by DisplayBitmapLimitsInstrumentedTest; this checks the numbers behind the cap.
 */
class DisplayBitmapLimitsTest {

    private val bytesPerPixel = 4L
    private val canvasCeilingBytes = 100L * 1024 * 1024
    private val cap = DisplayBitmapLimits.MAX_DISPLAY_EDGE_PX

    @Test
    fun `the cap is at most 4096 pixels`() {
        assertTrue(cap <= 4096)
    }

    @Test
    fun `the cap is pinned at 4096 pixels`() {
        assertEquals(4096, cap)
    }

    @Test
    fun `a square bitmap at the cap fits under the canvas ceiling`() {
        assertTrue(cap.toLong() * cap * bytesPerPixel < canvasCeilingBytes)
    }

    @Test
    fun `the tall image from the crash report is capped to a size the canvas accepts`() {
        val width = 3000
        val height = 17_920
        assertTrue(maxOf(width, height) > cap)

        val scaledWidth = maxOf(1, (width.toLong() * cap / height).toInt())
        assertEquals(685, scaledWidth)
        assertTrue(scaledWidth.toLong() * cap * bytesPerPixel < canvasCeilingBytes)
    }
}
