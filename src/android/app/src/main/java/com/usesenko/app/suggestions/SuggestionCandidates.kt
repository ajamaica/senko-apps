package com.usesenko.app.suggestions

/** Which tasks the planner may offer, from what the scheduler gathered. Pure, so the filters can be tested. */
object SuggestionCandidates {
    /**
     * Tasks to offer as a routine: used in the recent window, able to run unattended, still present
     * ([taskPrompts] maps each existing task id to its prompt), not already a routine with the same prompt,
     * and with their access granted.
     */
    fun routines(
        recentUses: Map<String, List<Long>>,
        taskPrompts: Map<String, String>,
        routinePrompts: Set<String>,
        granted: (TaskAccess) -> Boolean,
    ): Set<String> = recentUses.filterValues { it.isNotEmpty() }.keys.filter { id ->
        val prompt = taskPrompts[id]
        SuggestionTaskFacts.unattended(id) && prompt != null &&
            prompt !in routinePrompts && granted(SuggestionTaskFacts.access(id))
    }.toSet()
}
