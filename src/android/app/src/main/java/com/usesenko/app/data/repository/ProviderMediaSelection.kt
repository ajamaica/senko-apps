package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*

/** A single selection's indexes. Keep these scoped to the captured configuration. */
internal class ProviderMediaSelection(private val config: ProviderConfig) {
    data class VoiceChoice(val memberId: String? = null, val entry: Pair<ProviderInstance, ModelEntry>? = null)
    private enum class Capability { INPUT, OUTPUT, VISION }
    private val entries by lazy { firstById(config.modelEntries) { it.id } }
    private val providers by lazy { firstById(config.instances) { it.id } }

    /** Overrides lead, then the bound group's first usable member, then the system default. */
    fun voice(output: Boolean, overrideId: String? = null): VoiceChoice {
        val capability = if (output) Capability.OUTPUT else Capability.INPUT
        val ids = sequence {
            overrideId?.let { yield(it) }
            group(if (output) config.voiceOutputGroupId else config.voiceInputGroupId)?.let { yieldAll(it.memberEntryIds) }
        }
        for (id in ids) {
            if (isSystem(id)) return VoiceChoice(memberId = id)
            provider(id, capability)?.let { return VoiceChoice(id, it) }
        }
        return VoiceChoice()
    }

    fun inputCandidates(overrideId: String?, seed: Int): List<Pair<ProviderInstance, ModelEntry>> {
        if (overrideId != null && isSystem(overrideId)) return emptyList()
        return candidates(config.voiceInputGroupId, Capability.INPUT, overrideId, seed)
    }

    fun visionCandidates(seed: Int): List<Pair<ProviderInstance, ModelEntry>> =
        candidates(config.visionGroupId, Capability.VISION, null, seed)

    private fun candidates(groupId: String?, capability: Capability, overrideId: String?, seed: Int): List<Pair<ProviderInstance, ModelEntry>> {
        val result = LinkedHashMap<String, Pair<ProviderInstance, ModelEntry>>()
        overrideId?.let { provider(it, capability) }?.let { result[it.second.id] = it }
        val group = group(groupId) ?: return result.values.toList()
        val members = group.memberEntryIds.mapNotNull { id ->
            if (capability == Capability.INPUT && isSystem(id)) null else provider(id, capability)
        }
        // Rotate before deduplicating, preserving the weight/order of repeated group members.
        // Widen first: abs(Int.MIN_VALUE) is negative and used to crash drop/take.
        val offset = if (group.strategy == RoutingStrategy.loadBalance && members.size > 1)
            (kotlin.math.abs(seed.toLong()) % members.size).toInt() else 0
        for (index in members.indices) {
            val member = members[(index + offset) % members.size]
            result.putIfAbsent(member.second.id, member)
        }
        return result.values.toList()
    }

    private fun provider(id: String, capability: Capability): Pair<ProviderInstance, ModelEntry>? {
        val entry = entries[id] ?: return null
        val owner = providers[entry.providerInstanceId]?.takeIf { it.isEnabled } ?: return null
        val model = entry.model
        val eligible = when (capability) {
            Capability.INPUT -> model.hasAudioInput
            Capability.OUTPUT -> owner.id != "senko-managed" && model.hasAudioOutput
            Capability.VISION -> model.hasImageInput
        }
        return if (eligible) owner to entry else null
    }

    private fun group(id: String?): ModelGroup? = id?.let { key -> config.modelGroups.firstOrNull { it.id == key } }
    private fun isSystem(id: String) = id.startsWith(SystemVoiceIds.BUILTIN_PROVIDER_ID)
    private fun <T> firstById(values: List<T>, id: (T) -> String): Map<String, T> =
        HashMap<String, T>().apply { for (value in values) putIfAbsent(id(value), value) }
}
