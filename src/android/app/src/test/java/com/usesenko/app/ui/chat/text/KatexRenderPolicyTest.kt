package com.usesenko.app.ui.chat.text

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class KatexRenderPolicyTest {

    @Test
    fun `ordinary formulas are snapshotted at full resolution`() {
        val s = KatexRenderPolicy.snapshot(200, 60, 2.75f)
        assertEquals(550, s.width)
        assertEquals(165, s.height)
        assertEquals(1f, s.scale)
    }

    @Test
    fun `wide and huge formulas are scaled down whole`() {
        val wide = KatexRenderPolicy.snapshot(3000, 60, 2.75f)
        assertTrue(wide.width <= KatexRenderPolicy.MAX_BITMAP_EDGE_PX)
        assertEquals(wide.rawHeight * wide.scale, wide.height.toFloat(), 1f)
        val huge = KatexRenderPolicy.snapshot(740, 740, 2.75f)
        assertTrue(huge.width.toLong() * huge.height <= KatexRenderPolicy.MAX_BITMAP_PIXELS)
        assertEquals(1, KatexRenderPolicy.snapshot(0, 0, 1f).width)
    }

    @Test
    fun `cache budget is an eighth of the heap within 8 to 32 MB`() {
        val mb = 1024L * 1024
        assertEquals((8 * mb).toInt(), KatexRenderPolicy.cacheBudgetBytes(16 * mb))
        assertEquals((16 * mb).toInt(), KatexRenderPolicy.cacheBudgetBytes(128 * mb))
        assertEquals((32 * mb).toInt(), KatexRenderPolicy.cacheBudgetBytes(1024 * mb))
    }

    @Test
    fun `requests are keyed and quoted`() {
        assertEquals("D:k:17:x", KatexRenderPolicy.cacheKey("x", displayMode = true, isDark = true, fontSizePx = 17))
        assertEquals("renderMath('a\\\\b\\'c\\n', false, 12, true)", KatexRenderPolicy.renderCall("a\\b'c\n\r", false, 12, true))
        assertTrue(KatexRenderPolicy.isUsable(1, 1, ""))
        assertFalse(KatexRenderPolicy.isUsable(0, 1, ""))
        assertFalse(KatexRenderPolicy.isUsable(1, 1, "timeout"))
    }

    @Test
    fun `css size follows the system font scale with a floor`() {
        assertEquals(16, KatexRenderPolicy.cssFontPx(16f, 1f))
        assertEquals(20, KatexRenderPolicy.cssFontPx(16f, 1.3f))
        assertEquals(12, KatexRenderPolicy.cssFontPx(10f, 0.85f))
        assertEquals(0.5f, KatexRenderPolicy.fitScale(200f, 10f, 100f, 50f))
        assertEquals(1f, KatexRenderPolicy.fitScale(20f, 10f, 100f, 50f))
    }
}
