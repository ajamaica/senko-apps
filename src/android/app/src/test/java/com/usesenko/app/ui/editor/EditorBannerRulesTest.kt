package com.usesenko.app.ui.editor

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The notice card's bar rule (V4 final review M5). iOS twin: EditorBannerTests. */
class EditorBannerRulesTest {
    @Test fun barHidesUnder260() {
        assertFalse(EditorBannerRules.showsProgress(228f))
        assertFalse(EditorBannerRules.showsProgress(259.5f))
        assertTrue(EditorBannerRules.showsProgress(260f))
        assertTrue(EditorBannerRules.showsProgress(336f))
    }
}
