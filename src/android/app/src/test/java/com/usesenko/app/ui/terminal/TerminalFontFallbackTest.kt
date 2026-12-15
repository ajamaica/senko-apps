package com.usesenko.app.ui.terminal

import org.junit.Assert.assertEquals
import org.junit.Test

class TerminalFontFallbackTest {
    @Test fun loadedFontIsUsedWithoutTouchingTheFallback() {
        assertEquals("mono", fontOrFallback<String>({ error("unused") }, { "mono" }))
    }

    @Test fun missingResourceFallsBackInsteadOfThrowing() {
        assertEquals("platform", fontOrFallback<String>({ "platform" }, { throw IllegalStateException("missing") }))
    }

    @Test fun nullFontFallsBack() {
        assertEquals("platform", fontOrFallback<String>({ "platform" }, { null }))
    }
}
