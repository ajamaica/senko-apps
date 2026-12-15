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

    /**
     * Tasks to offer in "try this", in [SuggestionTaskFacts.tryThisOrder]: present, access granted, never used,
     * and never offered before (a past try-this delivery's key is its task).
     */
    fun tryThis(
        known: Set<String>,
        everUsed: Set<String>,
        history: SuggestionHistory,
        granted: (TaskAccess) -> Boolean,
    ): List<String> {
        val offered = history.deliveries.filter { it.kind == SuggestionKind.TRY_THIS }.mapNotNull { it.key }.toSet()
        return SuggestionTaskFacts.tryThisOrder.filter {
            it in known && granted(SuggestionTaskFacts.access(it)) && it !in everUsed && it !in offered
        }
    }
}
