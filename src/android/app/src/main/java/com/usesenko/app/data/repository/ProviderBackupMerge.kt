package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*

/** Restore package order while retaining the first local value for every existing identity. */
internal object ProviderBackupMerge {
    data class Result(val config: ProviderConfig, val before: Int, val after: Int) {
        val notice get() = "[Restore] provider merge: instances $before→$after " +
            "entries=${config.modelEntries.size} groups=${config.modelGroups.size}"
    }

    fun merge(local: ProviderConfig, remote: ProviderConfig): Result {
        val (instances, before) = ordered(local.instances, remote.instances, { it.id }, { it.copy() })
        val (groups, _) = ordered(local.modelGroups, remote.modelGroups, { it.id }) {
            it.copy(memberEntryIds = it.memberEntryIds.toMutableList())
        }
        val entries = ArrayList<ModelEntry>()
        val entryIds = HashSet<String>()
        // Preserve all local entries; remote entries remain additive by UUID, before storage remapping.
        for (entry in local.modelEntries) { entries += entry; entryIds += entry.id }
        for (entry in remote.modelEntries) if (entryIds.add(entry.id)) entries += entry
        val config = local.copy(
            instances = instances, modelGroups = groups, modelEntries = entries,
            agentLoopModelEntryIds = (local.agentLoopModelEntryIds + remote.agentLoopModelEntryIds).distinct().toMutableList(),
            agentLoopGroupIds = (local.agentLoopGroupIds + remote.agentLoopGroupIds).distinct().toMutableList(),
        )
        return Result(config, before, instances.size)
    }

    private fun <T> ordered(local: List<T>, remote: List<T>, id: (T) -> String, own: (T) -> T): Pair<MutableList<T>, Int> {
        val remaining = linkedMapOf<String, T>()
        for (value in local) remaining.putIfAbsent(id(value), value)
        val before = remaining.size
        val placed = linkedMapOf<String, T>()
        for (value in remote) {
            val key = id(value)
            placed.getOrPut(key) { remaining.remove(key) ?: value }
        }
        placed.putAll(remaining)
        return placed.values.mapTo(ArrayList()) { own(it) } to before
    }
}
