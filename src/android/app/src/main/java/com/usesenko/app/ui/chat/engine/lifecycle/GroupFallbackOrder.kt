package com.usesenko.app.ui.chat.engine.lifecycle

/**
 * The order in which a model group's other members are tried when the
 * active one fails. Managed (Senko account) groups and members never take
 * part in fallback.
 */
internal object GroupFallbackOrder {

    const val MANAGED_GROUP_PREFIX = "senko-managed-"

    /**
     * Member ids to try, in order: every member after [start], wrapping
     * round, the start itself excluded. With no start (-1) the positions are
     * taken as plain indices 1 until the end, so the first member is never
     * offered. Kept on purpose (spec M13).
     */
    fun after(members: List<String>, start: Int): List<String> {
        val size = members.size
        return (1 until size).map { offset ->
            if (start >= 0) members[(start + offset) % size] else members[offset]
        }
    }

    /**
     * Where the walk starts: the active entry's position, else the first
     * member serving [primaryModelId] (by [modelIdOf]), else -1.
     */
    fun start(members: List<String>, activeEntryId: String?, primaryModelId: String, modelIdOf: (String) -> String?): Int {
        val active = activeEntryId?.let(members::indexOf) ?: -1
        if (active >= 0) return active
        return members.indexOfFirst { modelIdOf(it) == primaryModelId }
    }
}
