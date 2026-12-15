package com.usesenko.app.suggestions

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionSourceTest {
    @Test fun nudgeAutomationAndScheduledAreProactive() {
        assertTrue(SessionSource.isProactive("nudge"))
        assertTrue(SessionSource.isProactive("automation"))
        assertTrue(SessionSource.isProactive("scheduled"))
        assertTrue(SessionSource.isProactive(SessionSource.AUTOMATION))
        assertTrue(SessionSource.isProactive(SessionSource.NUDGE))
        assertTrue(SessionSource.isProactive(SessionSource.SCHEDULED))
    }

    @Test fun otherSourcesAreNot() {
        assertFalse(SessionSource.isProactive("debug"))
        assertFalse(SessionSource.isProactive("shortcut"))
        assertFalse(SessionSource.isProactive(""))
        assertFalse(SessionSource.isProactive(null))
    }
}
