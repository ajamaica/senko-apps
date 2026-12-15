package com.usesenko.app.suggestions

import org.junit.Assert.assertEquals
import org.junit.Test

class SuggestionBootPlanTest {
    private fun at(t: Long) = PlannedSuggestion(SuggestionKind.TRY_THIS, t, taskId = "agenda")

    @Test fun keepsOnlyFutureSuggestions() {
        val now = 10_000L
        val future = at(now + 1)
        assertEquals(listOf(future), SuggestionBootPlan.upcoming(listOf(at(now - 1), at(now), future, at(now - 3_600_000L)), now))
    }

    @Test fun nothingPlannedStaysEmpty() {
        assertEquals(emptyList<PlannedSuggestion>(), SuggestionBootPlan.upcoming(emptyList(), 1L))
    }
}
