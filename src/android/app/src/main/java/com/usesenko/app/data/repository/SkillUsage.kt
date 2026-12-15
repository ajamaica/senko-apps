package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.Skill

/** Usage policy with explicit persistence and publication boundaries. */
internal class SkillUsage(
    private val snapshot: () -> List<Skill>,
    private val publish: (List<Skill>) -> Unit,
    private val store: Store,
) {
    interface Store {
        fun increment(id: String)
        fun replaceCounts(counts: List<Pair<String, Double>>)
    }

    fun record(id: String) {
        val previous = snapshot().firstOrNull { it.id == id } ?: return
        val used = previous.copy(useCount = previous.useCount + 1.0)
        store.increment(id)
        // Storage may trigger other updates; retain the second snapshot used by the repository.
        val latest = snapshot().map { if (it.id == id) used else it }
        val crossedThreshold = used.useCount > 1000.0
        val peak = if (crossedThreshold) latest.maxOfOrNull { it.useCount } ?: 0.0 else 0.0
        // Keep the historical IEEE behavior: a NaN peak does not pass the nonpositive guard.
        val rescale = crossedThreshold && !(peak <= 0.0)
        val next = if (rescale) latest.map { it.copy(useCount = it.useCount / peak * 100.0) } else latest
        if (rescale) store.replaceCounts(next.map { it.id to it.useCount })
        publish(next)
    }

    companion object {
        private val rootDocument = Regex("/var/senko/skills/([^/]+)/SKILL\\.md")

        fun idFromPath(path: String, isKnown: (String) -> Boolean): String? =
            rootDocument.matchEntire(path)?.groupValues?.get(1)?.takeIf(isKnown)
    }
}
