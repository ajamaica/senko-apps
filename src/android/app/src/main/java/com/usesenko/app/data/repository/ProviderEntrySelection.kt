package com.usesenko.app.data.repository

import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderInstance

/** One selection operation's configuration. Do not cache across repository publications. */
internal class ProviderEntrySelection(private val config: ProviderConfig) {
    // Imported configurations can contain duplicate IDs. Routing uses the first
    // record, while settings visibility accepts any enabled provider with that ID.
    private val entries by lazy { firstById(config.modelEntries) { it.id } }
    private val providers by lazy { firstById(config.instances) { it.id } }
    private val enabledIds by lazy {
        config.instances.asSequence().filter { it.isEnabled }.map { it.id }.toHashSet()
    }

    fun forProvider(id: String, visibleOnly: Boolean, order: Comparator<ModelEntry>): List<ModelEntry> =
        ranked(order) { it.providerInstanceId == id && (!visibleOnly || !it.isHidden) }

    fun visible(order: Comparator<ModelEntry>): List<ModelEntry> =
        ranked(order) { !it.isHidden && it.providerInstanceId in enabledIds }

    fun lastUsed(id: String, order: Comparator<ModelEntry>): ModelEntry? =
        ranked(order) { it.id == id && !it.isHidden && it.providerInstanceId in enabledIds }.firstOrNull()

    private fun ranked(order: Comparator<ModelEntry>, accepts: (ModelEntry) -> Boolean): List<ModelEntry> =
        config.modelEntries.filter(accepts).sortedWith(order)

    /** Last added text model of the newest eligible provider; ties favor provider order. */
    fun newestText(): ModelEntry? {
        val lastText = HashMap<String, ModelEntry>()
        for (entry in config.modelEntries) {
            if (entry.providerInstanceId in enabledIds && !entry.isHidden && entry.model.isTextOutput) {
                lastText[entry.providerInstanceId] = entry
            }
        }
        val owner = config.instances.asSequence()
            .filter { it.isEnabled && it.id in lastText }
            .maxByOrNull { it.createdAt }
        return owner?.let { lastText[it.id] }
    }

    /** Settings keeps hidden members and does not probe credentials. */
    fun enabledMembers(group: ModelGroup): List<ModelEntry> =
        members(group) { it.providerInstanceId in enabledIds }

    /** Probe each eligible occurrence, in group order, including repeated members. */
    fun availableMembers(group: ModelGroup, hasCredential: (ProviderInstance) -> Boolean): List<ModelEntry> =
        members(group) { entry ->
            if (entry.isHidden) false else {
                val owner = providers[entry.providerInstanceId]
                owner != null && owner.isEnabled && hasCredential(owner)
            }
        }

    /** Direct pins precede group members. Eligibility here only requires an enabled owner. */
    fun pinned(): List<ModelEntry> {
        val groups by lazy { firstById(config.modelGroups) { it.id } }
        val ids = sequence {
            yieldAll(config.agentLoopModelEntryIds)
            for (id in config.agentLoopGroupIds) groups[id]?.let { yieldAll(it.memberEntryIds) }
        }
        return ids.mapNotNull { entries[it] }
            .filter { it.providerInstanceId in enabledIds }
            .distinctBy { it.id }
            .toList()
    }

    private fun members(group: ModelGroup, accepts: (ModelEntry) -> Boolean): List<ModelEntry> {
        val managed = group.id.startsWith("senko-managed-")
        return buildList {
            for (id in group.memberEntryIds) {
                val entry = entries[id] ?: continue
                if (managed == (entry.providerInstanceId == "senko-managed") && accepts(entry)) add(entry)
            }
        }
    }

    private fun <T> firstById(values: List<T>, id: (T) -> String): Map<String, T> =
        HashMap<String, T>().apply { for (value in values) putIfAbsent(id(value), value) }
}
