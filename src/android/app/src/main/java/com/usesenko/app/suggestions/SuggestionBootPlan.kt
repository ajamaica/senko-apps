package com.usesenko.app.suggestions

/** Which stored suggestions are re-armed after a reboot. */
object SuggestionBootPlan {
    /** Only suggestions still in the future; one whose time has passed is dropped, never fired late. */
    fun upcoming(planned: List<PlannedSuggestion>, now: Long): List<PlannedSuggestion> =
        planned.filter { it.fireAt > now }
}
