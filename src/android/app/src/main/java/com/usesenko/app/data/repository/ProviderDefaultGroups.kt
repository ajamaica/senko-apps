package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import java.util.UUID

/** Resolve selections against the current catalog and publish a group together with its binding. */
internal class ProviderDefaultGroups(private val newId: () -> String = { UUID.randomUUID().toString() }) {
    fun choose(source: ProviderConfig, supplied: ModelEntry): ProviderConfig? {
        val current = source.modelEntries.firstOrNull { it.id == supplied.id } ?: return null
        if (supplied.isHidden || current.isHidden || current.providerInstanceId != supplied.providerInstanceId ||
            current.baseModel.id != supplied.baseModel.id ||
            source.instances.none { it.id == current.providerInstanceId && it.isEnabled }) return null
        val managedDefault = source.modelGroups.firstOrNull { it.id == "senko-managed-default" }
        val useManagedDefault = current.providerInstanceId == com.usesenko.app.managed.SenkoApiClient.INSTANCE_ID &&
            (managedDefault == null || managedDefault.memberEntryIds.firstOrNull() == current.id)
        if (useManagedDefault) {
            return source.copy(defaultPrimaryGroupId = "senko-managed-default")
        }
        val id = "senko-choice-${current.id}"
        val groups = if (source.modelGroups.any { it.id == id }) source.modelGroups else
            (source.modelGroups + ModelGroup(id = id, name = current.model.displayName,
                memberEntryIds = mutableListOf(current.id))).toMutableList()
        return source.copy(modelGroups = groups, defaultPrimaryGroupId = id)
    }

    data class VoiceResult(val config: ProviderConfig?, val id: String, val notice: String? = null)

    fun voice(source: ProviderConfig, output: Boolean): VoiceResult {
        val bound = if (output) source.voiceOutputGroupId else source.voiceInputGroupId
        if (bound != null && source.modelGroups.any { it.id == bound }) return VoiceResult(null, bound)
        val name = if (output) "Voice Output" else "Voice Input"
        val models = if (output) listOf(SystemVoiceIds.SYSTEM_TTS) else
            listOf(SystemVoiceIds.SYSTEM_ASR_ONLINE, SystemVoiceIds.SYSTEM_ASR_OFFLINE)
        val group = ModelGroup(id = newId(), name = name,
            memberEntryIds = models.map { "${SystemVoiceIds.BUILTIN_PROVIDER_ID}/$it" }.toMutableList())
        val added = source.copy(modelGroups = (source.modelGroups + group).toMutableList())
        val config = if (output) added.copy(voiceOutputGroupId = group.id) else added.copy(voiceInputGroupId = group.id)
        val engines = if (output) "System Voice (Auto)" else "System ASR online+offline"
        return VoiceResult(config, group.id, "[Voice] auto-created default $name group ${group.id.take(8)} [$engines]")
    }
}
