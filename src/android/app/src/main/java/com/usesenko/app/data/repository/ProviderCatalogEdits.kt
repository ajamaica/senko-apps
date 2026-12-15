package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*

/** Catalog edits return a new configuration, or null when the operation must not publish. */
internal class ProviderCatalogEdits(private val now: () -> Long = System::currentTimeMillis) {
    fun updateProvider(source: ProviderConfig, incoming: ProviderInstance): ProviderConfig? {
        val providers = replace(source.instances, { it.id == incoming.id }) { prior ->
            val endpointChanged = prior.customBaseURL != incoming.customBaseURL || prior.appendV1Suffix != incoming.appendV1Suffix
            incoming.copy(imageEndpointResolved = if (endpointChanged) null else incoming.imageEndpointResolved)
        } ?: return null
        return source.copy(instances = providers)
    }

    fun imageEndpoint(source: ProviderConfig, id: String, endpoint: ImageEndpointMode): ProviderConfig? {
        val prior = source.instances.firstOrNull { it.id == id } ?: return null
        if (prior.imageEndpointResolved == endpoint) return null
        return source.copy(instances = replace(source.instances, { it.id == id }) { it.copy(imageEndpointResolved = endpoint) }!!)
    }

    fun removeProvider(source: ProviderConfig, id: String): ProviderConfig {
        val removed = source.modelEntries.filter { it.providerInstanceId == id }.mapTo(HashSet()) { it.id }
        val remaining = source.copy(
            instances = source.instances.filterNot { it.id == id }.toMutableList(),
            modelEntries = source.modelEntries.filterNot { it.providerInstanceId == id }.toMutableList(),
        )
        val pruned = pruneEntryReferences(remaining, removed)
        // Preserve provider deletion's existing policy of removing all empty groups.
        val emptyGroups = pruned.modelGroups.filter { it.memberEntryIds.isEmpty() }.mapTo(HashSet()) { it.id }
        return removeGroups(pruned, emptyGroups)
    }

    fun addEntry(source: ProviderConfig, incoming: ModelEntry): ProviderConfig? {
        if (!incoming.isCustom && source.modelEntries.any {
                it.providerInstanceId == incoming.providerInstanceId && it.baseModel.id == incoming.baseModel.id
            }) return null
        return source.copy(modelEntries = (source.modelEntries + incoming).toMutableList())
    }

    fun updateEntry(source: ProviderConfig, incoming: ModelEntry): ProviderConfig? =
        replace(source.modelEntries, { it.id == incoming.id }) { incoming.copy(userModifiedAt = now()) }
            ?.let { source.copy(modelEntries = it) }

    fun removeEntry(source: ProviderConfig, id: String): ProviderConfig = pruneEntryReferences(
        source.copy(modelEntries = source.modelEntries.filterNot { it.id == id }.toMutableList()), setOf(id),
    )

    fun addGroup(source: ProviderConfig, incoming: ModelGroup): ProviderConfig =
        source.copy(modelGroups = (source.modelGroups + own(incoming)).toMutableList())

    fun updateGroup(source: ProviderConfig, incoming: ModelGroup): ProviderConfig? =
        replace(source.modelGroups, { it.id == incoming.id }) { own(incoming) }
            ?.let { source.copy(modelGroups = it) }

    fun removeGroup(source: ProviderConfig, id: String): ProviderConfig = removeGroups(source, setOf(id))

    private fun pruneEntryReferences(source: ProviderConfig, ids: Set<String>): ProviderConfig = source.copy(
        modelGroups = source.modelGroups.map { group ->
            group.copy(memberEntryIds = group.memberEntryIds.filterNot { it in ids }.toMutableList())
        }.toMutableList(),
        agentLoopModelEntryIds = source.agentLoopModelEntryIds.filterNot { it in ids }.toMutableList(),
    )

    /** Explicit group deletion and provider cascades clear the same bindings and pins. */
    private fun removeGroups(source: ProviderConfig, ids: Set<String>): ProviderConfig = source.copy(
        modelGroups = source.modelGroups.filterNot { it.id in ids }.toMutableList(),
        defaultPrimaryGroupId = source.defaultPrimaryGroupId.takeUnless { it in ids },
        defaultSubGroupId = source.defaultSubGroupId.takeUnless { it in ids },
        voiceInputGroupId = source.voiceInputGroupId.takeUnless { it in ids },
        voiceOutputGroupId = source.voiceOutputGroupId.takeUnless { it in ids },
        visionGroupId = source.visionGroupId.takeUnless { it in ids },
        agentLoopGroupIds = source.agentLoopGroupIds.filterNot { it in ids }.toMutableList(),
    )

    private fun own(group: ModelGroup) = group.copy(memberEntryIds = group.memberEntryIds.toMutableList())

    private inline fun <T> replace(values: List<T>, matches: (T) -> Boolean, update: (T) -> T): MutableList<T>? {
        val index = values.indexOfFirst(matches)
        if (index < 0) return null
        return values.toMutableList().also { it[index] = update(values[index]) }
    }
}
