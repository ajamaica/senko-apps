package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import java.util.UUID

/** Build a refreshed catalog without changing the snapshot readers are using. */
internal class ProviderModelReconciliation(private val newId: () -> String = { UUID.randomUUID().toString() }) {
    data class Notice(val message: String, val warning: Boolean = false)
    data class Result(val config: ProviderConfig, val notices: List<Notice>)

    fun reconcile(source: ProviderConfig, instanceId: String, models: List<LLMModel>): Result {
        val (previous, unrelated) = source.modelEntries.partition { it.providerInstanceId == instanceId }
        val preferred = previous.groupBy { it.baseModel.id }.mapValues { (_, entries) ->
            entries.firstOrNull { !it.isCustom } ?: entries.last()
        }
        val voiceModels = VoiceProviderTemplate.template(
            source.instances.firstOrNull { it.id == instanceId }?.customBaseURL,
        )?.mockModels.orEmpty().filter { it.hasVoiceModality }.associateBy { it.id }
        val received = models.mapTo(hashSetOf()) { it.id }
        val custom = previous.filter { it.isCustom && it.baseModel.id !in received }
        val seeds = previous.filter { !it.isCustom && it.baseModel.id !in received && it.baseModel.id in voiceModels }
        val entries = unrelated.toMutableList()
        for (model in models) {
            val prior = preferred[model.id]
            val inferred = model.withInferredVoiceModality()
            val voice = voiceModels[model.id]
            val resolved = if (voice == null) inferred else inferred.copy(
                inputModalities = voice.inputModalities, outputModalities = voice.outputModalities,
            )
            entries += prior?.copy(baseModel = resolved, isCustom = false)
                ?: ModelEntry(providerInstanceId = instanceId, baseModel = resolved, uuid = newId())
        }
        entries.addAll(custom)
        entries.addAll(seeds)

        val surviving = entries.mapTo(hashSetOf()) { it.id }
        val removed = previous.mapTo(hashSetOf()) { it.id }.apply { removeAll(surviving) }
        val notices = mutableListOf<Notice>()
        if (seeds.isNotEmpty()) notices += Notice(
            "[ModelList] replaceEntries preserved ${seeds.size} voice-template seed entries: ${seeds.map { it.baseModel.id }.take(10)}",
        )
        val suspicious = removed.isNotEmpty() && previous.size >= 4 && models.size * 2 < previous.size
        if (suspicious) notices += Notice(
            "[ModelList] replaceEntries SUSPICIOUS SHRINK before=${previous.size} after=${models.size} — group references PRESERVED as stale",
            warning = true,
        )
        val prune = if (suspicious) emptySet() else removed
        val groups = source.modelGroups.map { group ->
            val members = group.memberEntryIds.filterNot { it in prune }.toMutableList()
            val count = group.memberEntryIds.size - members.size
            if (count > 0) notices += Notice(
                "[ModelList] replaceEntries pruned $count stale refs from group '${group.name}'",
            )
            group.copy(memberEntryIds = members)
        }.toMutableList()
        val pins = source.agentLoopModelEntryIds.filterNot { it in prune }.toMutableList()
        val prunedPins = source.agentLoopModelEntryIds.size - pins.size
        if (prunedPins > 0) notices += Notice("[ModelList] replaceEntries pruned $prunedPins stale agent-loop entry pins")
        return Result(source.copy(modelEntries = entries, modelGroups = groups, agentLoopModelEntryIds = pins), notices)
    }
}
