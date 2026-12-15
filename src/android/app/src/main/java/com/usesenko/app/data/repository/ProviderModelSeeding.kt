package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.util.UUID

/** Assemble initial catalogs and retire untouched template seeds without mutating published lists. */
internal class ProviderModelSeeding(
    private val builtIns: (ProviderInstance) -> List<LLMModel> = { it.providerType.builtInModels },
    private val voiceModels: (ProviderInstance) -> List<LLMModel>? = { VoiceProviderTemplate.template(it.customBaseURL)?.mockModels },
    private val newId: () -> String = { UUID.randomUUID().toString() },
) {
    data class Result(val config: ProviderConfig, val changed: Boolean, val notices: List<String>)

    fun add(source: ProviderConfig, instance: ProviderInstance): Result {
        val entries = source.modelEntries.toMutableList()
        val notices = mutableListOf<String>()
        if (usesBuiltIns(instance)) entries += builtIns(instance).map { entry(instance, it) }
        else notices += "[ModelList] addInstance: skip built-in seed for third-party OpenAI-compat base " +
            "(label=${instance.label} base=${instance.effectiveBaseURL}) — models will populate from upstream /v1/models on refresh"
        val existing = entries.asSequence().filter { it.providerInstanceId == instance.id }.map { it.baseModel.id }.toHashSet()
        // Allocate in template order, including discarded duplicates, as the original seed factory did.
        val voice = voiceModels(instance).orEmpty().map { entry(instance, it) }.filter { it.baseModel.id !in existing }
        if (voice.isNotEmpty()) {
            entries += voice
            notices += "[Voice] addInstance seeded ${voice.size} voice-template models for ${instance.label}"
        }
        return Result(source.copy(instances = (source.instances + instance).toMutableList(), modelEntries = entries), true, notices)
    }

    fun reconcile(source: ProviderConfig): Result {
        val slots = source.modelEntries.mapTo(ArrayList<ModelEntry?>()) { it }
        val byOwner = mutableMapOf<String, MutableList<Int>>()
        source.modelEntries.forEachIndexed { index, entry -> byOwner.getOrPut(entry.providerInstanceId) { mutableListOf() } += index }
        val notices = mutableListOf<String>()
        for (instance in source.instances) {
            val models = voiceModels(instance) ?: continue
            val template = models.associateBy { it.id }
            val positions = byOwner.getOrPut(instance.id) { mutableListOf() }
            val existing = positions.mapNotNull { slots[it]?.baseModel?.id }.toHashSet()
            val retired = mutableListOf<String>()
            for (index in positions) {
                val value = slots[index] ?: continue
                if (value.baseModel.id !in template && value.baseModel.isVoiceTemplateSeedShape &&
                    !value.isUserModified && value.userModifiedAt == null) {
                    retired += value.baseModel.id
                    slots[index] = null
                }
            }
            if (retired.isNotEmpty()) notices += "[VoiceTemplateMigrate] ${instance.label}: removed stale voice entries: ${retired.sorted()}"
            val missing = template.keys - existing
            val additions = models.filter { it.id in missing }
            for (model in additions) {
                positions += slots.size
                slots += entry(instance, model)
            }
            if (additions.isNotEmpty()) notices += "[VoiceTemplateMigrate] ${instance.label}: added ${additions.size} new entries: ${missing.sorted()}"
            for (index in positions) {
                val value = slots[index] ?: continue
                val model = template[value.baseModel.id] ?: continue
                if (value.baseModel.inputModalities != model.inputModalities || value.baseModel.outputModalities != model.outputModalities) {
                    slots[index] = value.copy(baseModel = model)
                    notices += "[VoiceTemplateMigrate] ${instance.label}: healing modality for ${value.baseModel.id}"
                }
            }
        }
        val changed = notices.isNotEmpty()
        return Result(if (changed) source.copy(modelEntries = slots.filterNotNull().toMutableList()) else source, changed, notices)
    }

    private fun entry(owner: ProviderInstance, model: LLMModel) =
        ModelEntry(providerInstanceId = owner.id, baseModel = model, uuid = newId())

    private fun usesBuiltIns(instance: ProviderInstance): Boolean {
        if (instance.credentialType == ProviderCredential.oauth || instance.providerType != ProviderType.openAI) return true
        val custom = instance.customBaseURL ?: return true
        val address = custom.trim().let { value ->
            when {
                value.startsWith("//") -> "https:$value"
                "://" in value -> value
                else -> "https://$value"
            }
        }
        val host = address.toHttpUrlOrNull()?.host?.removeSuffix(".")
        return host == "api.openai.com" || host == "chatgpt.com"
    }
}
