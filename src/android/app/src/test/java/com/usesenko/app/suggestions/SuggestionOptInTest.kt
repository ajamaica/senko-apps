package com.usesenko.app.suggestions

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SuggestionOptInTest {
    @Test fun showsWithThreeSessionsWhenOffAndNotDismissed() {
        assertTrue(SuggestionOptIn.showsCard(sessionCount = 3, enabled = false, dismissed = false))
        assertTrue(SuggestionOptIn.showsCard(sessionCount = 40, enabled = false, dismissed = false))
    }

    @Test fun hiddenBelowThreeSessions() {
        assertFalse(SuggestionOptIn.showsCard(sessionCount = 0, enabled = false, dismissed = false))
        assertFalse(SuggestionOptIn.showsCard(sessionCount = 2, enabled = false, dismissed = false))
    }

    @Test fun hiddenOnceEnabled() {
        assertFalse(SuggestionOptIn.showsCard(sessionCount = 10, enabled = true, dismissed = false))
    }

    @Test fun hiddenOnceDismissed() {
        assertFalse(SuggestionOptIn.showsCard(sessionCount = 10, enabled = false, dismissed = true))
    }

    @Test fun fullTruthTable() {
        for (count in listOf(0, 2, 3, 9)) for (enabled in listOf(false, true)) for (dismissed in listOf(false, true)) {
            assertEquals(
                "count=$count enabled=$enabled dismissed=$dismissed",
                count >= 3 && !enabled && !dismissed,
                SuggestionOptIn.showsCard(count, enabled, dismissed),
            )
        }
    }

    @Test fun notificationsOnNeedNoStep() {
        assertEquals(SuggestionOptIn.PermissionStep.NONE, SuggestionOptIn.permissionStep(true, canAsk = false, askedBefore = true, rationale = false))
    }

    @Test fun neverAskedAsksAndDoesNotOpenSettings() {
        assertEquals(SuggestionOptIn.PermissionStep.ASK, SuggestionOptIn.permissionStep(false, canAsk = true, askedBefore = false, rationale = false))
    }

    @Test fun alreadyDeniedOpensSettings() {
        // Declined once: the system would explain it again.
        assertEquals(SuggestionOptIn.PermissionStep.OPEN_SETTINGS, SuggestionOptIn.permissionStep(false, canAsk = true, askedBefore = true, rationale = true))
        assertEquals(SuggestionOptIn.PermissionStep.OPEN_SETTINGS, SuggestionOptIn.permissionStep(false, canAsk = true, askedBefore = false, rationale = true))
        // Declined for good: asked before, no rationale.
        assertEquals(SuggestionOptIn.PermissionStep.OPEN_SETTINGS, SuggestionOptIn.permissionStep(false, canAsk = true, askedBefore = true, rationale = false))
        // Permission granted (or below API 33) but notifications switched off in settings.
        assertEquals(SuggestionOptIn.PermissionStep.OPEN_SETTINGS, SuggestionOptIn.permissionStep(false, canAsk = false, askedBefore = false, rationale = false))
    }
}
