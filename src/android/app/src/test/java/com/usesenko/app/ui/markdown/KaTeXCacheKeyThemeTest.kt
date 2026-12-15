package com.usesenko.app.ui.markdown

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/** Rendered formulas are cached per theme and mode, so a theme switch never shows the old colours. */
class KaTeXCacheKeyThemeTest {

    private fun key(latex: String, display: Boolean, dark: Boolean) = KaTeXRendererCache.cacheKey(latex, display, dark)

    @Test
    fun `light and dark renders are cached apart`() {
        assertNotEquals(key("E = mc^2", display = true, dark = false), key("E = mc^2", display = true, dark = true))
    }

    @Test
    fun `display and inline renders are cached apart`() {
        assertNotEquals(key("x^2", display = true, dark = true), key("x^2", display = false, dark = true))
    }

    @Test
    fun `the same request gives the same key`() {
        val latex = "\\sum_{i=1}^{n} i"
        assertEquals(key(latex, display = true, dark = false), key(latex, display = true, dark = false))
    }

    @Test
    fun `formula text cannot impersonate the other theme`() {
        assertNotEquals(key("k:x", display = true, dark = false), key("x", display = true, dark = true))
    }
}
