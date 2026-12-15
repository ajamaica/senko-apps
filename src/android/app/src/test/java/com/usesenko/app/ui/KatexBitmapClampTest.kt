package com.usesenko.app.ui

import com.usesenko.app.ui.chat.text.KatexRenderPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** Formula snapshots are clamped so a very wide or tall formula cannot allocate a huge bitmap. */
class KatexBitmapClampTest {

    /** At density 1 the CSS size is the raw pixel size. */
    private fun clamp(width: Int, height: Int) = KatexRenderPolicy.snapshot(width, height, 1f)

    private fun bytes(width: Int, height: Int) = width.toLong() * height * 4

    @Test
    fun `the ceilings are 2048 pixels per edge and four million pixels`() {
        assertEquals(2048, KatexRenderPolicy.MAX_BITMAP_EDGE_PX)
        assertEquals(4_000_000, KatexRenderPolicy.MAX_BITMAP_PIXELS)
    }

    @Test
    fun `an ordinary formula keeps its size`() {
        val s = clamp(550, 165)
        assertEquals(550 to 165, s.width to s.height)
    }

    @Test
    fun `a very wide formula shrinks with its aspect ratio kept`() {
        val s = clamp(8000, 165)
        assertTrue(s.width <= 2048)
        val ratio = s.width.toDouble() / s.height
        val original = 8000.0 / 165
        assertTrue("ratio $ratio vs $original", abs(ratio - original) / original <= 0.02)
        assertTrue(bytes(s.width, s.height) < bytes(8000, 165))
    }

    @Test
    fun `edges under the limit still shrink when the area is too large`() {
        val s = clamp(2047, 2047)
        assertTrue(s.width.toLong() * s.height <= 4_000_000)
    }

    @Test
    fun `oversized formulas of every shape stay inside both ceilings`() {
        for ((w, h) in listOf(8192 to 8192, 8192 to 100, 100 to 8192, 3000 to 3000, 5000 to 1200)) {
            val s = clamp(w, h)
            assertTrue("$w x $h -> ${s.width} x ${s.height}", s.width <= 2048 && s.height <= 2048)
            assertTrue("$w x $h bytes", bytes(s.width, s.height) <= 16_000_000)
        }
    }

    @Test
    fun `a one-pixel edge never shrinks to zero`() {
        val s = clamp(8192, 1)
        assertTrue(s.width >= 1 && s.height >= 1)
    }
}
