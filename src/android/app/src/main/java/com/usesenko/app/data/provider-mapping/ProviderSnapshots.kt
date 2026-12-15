package com.usesenko.app.data.db

import com.usesenko.app.data.model.*
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

data class ProviderConfigSnapshot(
    val instances: List<ProviderInstanceEntity>,
    val entries: List<ProviderModelEntryEntity>,
    val groups: List<ProviderModelGroupEntity>,
    val loopIds: List<ProviderAgentLoopIdEntity>,
    val meta: List<ProviderConfigMetaEntity>,
)

object ProviderConfigMetaKeys {
    const val PRIMARY_GROUP = "default_primary_group_id"
    const val SUB_GROUP = "default_sub_group_id"
    const val VOICE_INPUT_GROUP = "voice_input_group_id"
    const val VOICE_OUTPUT_GROUP = "voice_output_group_id"
    const val VISION_GROUP = "vision_group_id"
    const val JSON_SYNC_HASH = "json_sync_hash"
}
fun compositeEntryKey(instanceId: String, modelId: String): String = "$instanceId/$modelId"
private fun Boolean.stored(): Int = if (this) 1 else 0

fun ProviderConfig.toSnapshot(jsonForBlobs: Json, jsonSyncHash: String? = null): ProviderConfigSnapshot {
    val stableIds = modelEntries.associate { it.id to compositeEntryKey(it.providerInstanceId, it.baseModel.id) }
    fun mapIds(ids: List<String>) = ids.map { stableIds[it] ?: it }
    val providerRows = instances.mapIndexed { index, provider ->
        ProviderInstanceEntity(
            id = provider.id, label = provider.label, providerType = provider.providerType.name,
            credentialType = provider.credentialType.name, customBaseURL = provider.customBaseURL,
            appendV1Suffix = provider.appendV1Suffix.stored(), useResponsesAPI = provider.useResponsesAPI.stored(),
            azureMode = provider.azureMode.stored(), imageEndpointMode = provider.imageEndpointMode.name,
            imageEndpointResolved = provider.imageEndpointResolved?.name, customUserAgent = provider.customUserAgent,
            isEnabled = provider.isEnabled.stored(), sortOrder = index, createdAt = provider.createdAt,
        )
    }
    val modelRows = modelEntries.groupBy { it.providerInstanceId }.values.flatMap { entries -> entries.mapIndexed { index, entry ->
        ProviderModelEntryEntity(
            id = stableIds.getValue(entry.id), providerInstanceId = entry.providerInstanceId,
            baseModelJson = jsonForBlobs.encodeToString(entry.baseModel),
            overridesJson = if (entry.overrides.isEmpty) null else jsonForBlobs.encodeToString(entry.overrides),
            isCustom = entry.isCustom.stored(), isHidden = entry.isHidden.stored(), sortOrder = index, userModifiedAt = entry.userModifiedAt,
        )
    }
    }
    val groupRows = modelGroups.mapIndexed { index, group ->
        ProviderModelGroupEntity(
            id = group.id, name = group.name, strategy = group.strategy.name, fallbackStrategy = group.fallbackStrategy.name,
            defaultThinkingLevel = group.defaultThinkingLevel?.name, contextLimitTokens = group.contextLimitTokens,
            lastContextLimitTokens = group.lastContextLimitTokens, memberEntryIdsJson = jsonForBlobs.encodeToString(mapIds(group.memberEntryIds)), sortOrder = index,
        )
    }
    val references = mapIds(agentLoopModelEntryIds).mapIndexed { index, id -> ProviderAgentLoopIdEntity("entry", id, index) } +
        agentLoopGroupIds.mapIndexed { index, id -> ProviderAgentLoopIdEntity("group", id, index) }
    val metadata = listOf(
        ProviderConfigMetaKeys.PRIMARY_GROUP to defaultPrimaryGroupId,
        ProviderConfigMetaKeys.SUB_GROUP to defaultSubGroupId,
        ProviderConfigMetaKeys.VOICE_INPUT_GROUP to voiceInputGroupId,
        ProviderConfigMetaKeys.VOICE_OUTPUT_GROUP to voiceOutputGroupId,
        ProviderConfigMetaKeys.VISION_GROUP to visionGroupId,
        ProviderConfigMetaKeys.JSON_SYNC_HASH to jsonSyncHash,
    ).mapNotNull { (key, value) -> value?.let { ProviderConfigMetaEntity(key, it) } }
    return ProviderConfigSnapshot(providerRows, modelRows, groupRows, references, metadata)
}

fun ProviderConfigSnapshot.toProviderConfig(jsonForBlobs: Json): ProviderConfig {
    val metadata = meta.associate { it.key to it.value }
    val providers = instances.map { row ->
        ProviderInstance(
            id = row.id, label = row.label, providerType = ProviderType.valueOf(row.providerType),
            credentialType = ProviderCredential.valueOf(row.credentialType), isEnabled = row.isEnabled != 0,
            createdAt = row.createdAt, customBaseURL = row.customBaseURL, appendV1Suffix = row.appendV1Suffix != 0,
            customUserAgent = row.customUserAgent, useResponsesAPI = row.useResponsesAPI != 0,
            imageEndpointMode = ImageEndpointMode.entries.firstOrNull { it.name == row.imageEndpointMode } ?: ImageEndpointMode.auto,
            imageEndpointResolved = ImageEndpointMode.entries.firstOrNull { it.name == row.imageEndpointResolved }, azureMode = row.azureMode != 0,
        )
    }.toMutableList()
    val models = entries.map { row ->
        ModelEntry(
            providerInstanceId = row.providerInstanceId, baseModel = jsonForBlobs.decodeFromString<LLMModel>(row.baseModelJson),
            overrides = row.overridesJson?.let { jsonForBlobs.decodeFromString<ModelOverrides>(it) } ?: ModelOverrides(),
            isCustom = row.isCustom != 0, isHidden = row.isHidden != 0, uuid = row.id, userModifiedAt = row.userModifiedAt,
        )
    }.toMutableList()
    val modelGroups = groups.map { row ->
        ModelGroup(
            id = row.id, name = row.name, memberEntryIds = jsonForBlobs.decodeFromString<List<String>>(row.memberEntryIdsJson).toMutableList(),
            strategy = RoutingStrategy.valueOf(row.strategy), fallbackStrategy = FallbackStrategy.valueOf(row.fallbackStrategy),
            defaultThinkingLevel = row.defaultThinkingLevel?.let(ThinkingLevel::decoded),
            contextLimitTokens = row.contextLimitTokens, lastContextLimitTokens = row.lastContextLimitTokens,
        )
    }.toMutableList()
    return ProviderConfig(
        instances = providers, modelEntries = models, modelGroups = modelGroups,
        defaultPrimaryGroupId = metadata[ProviderConfigMetaKeys.PRIMARY_GROUP],
        defaultSubGroupId = metadata[ProviderConfigMetaKeys.SUB_GROUP],
        voiceInputGroupId = metadata[ProviderConfigMetaKeys.VOICE_INPUT_GROUP],
        voiceOutputGroupId = metadata[ProviderConfigMetaKeys.VOICE_OUTPUT_GROUP],
        visionGroupId = metadata[ProviderConfigMetaKeys.VISION_GROUP],
        agentLoopModelEntryIds = loopIds.filter { it.kind == "entry" }.sortedBy { it.sortOrder }.map { it.targetId }.toMutableList(),
        agentLoopGroupIds = loopIds.filter { it.kind == "group" }.sortedBy { it.sortOrder }.map { it.targetId }.toMutableList(),
    )
}
