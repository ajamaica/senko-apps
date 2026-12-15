package com.usesenko.app.data.db

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey

@Entity(tableName = "provider_agent_loop_ids", primaryKeys = ["kind", "target_id"])
data class ProviderAgentLoopIdEntity(
    val kind: String,
    @ColumnInfo(name = "target_id") val targetId: String,
    @ColumnInfo(name = "sort_order") val sortOrder: Int,
)

@Entity(tableName = "provider_config_meta")
data class ProviderConfigMetaEntity(
    @PrimaryKey val key: String,
    val value: String?,
)

@Entity(tableName = "provider_instances")
data class ProviderInstanceEntity(
    @PrimaryKey val id: String,
    val label: String,
    @ColumnInfo(name = "provider_type") val providerType: String,
    @ColumnInfo(name = "credential_type") val credentialType: String,
    @ColumnInfo(name = "custom_base_url") val customBaseURL: String?,
    @ColumnInfo(name = "append_v1_suffix") val appendV1Suffix: Int,
    @ColumnInfo(name = "use_responses_api") val useResponsesAPI: Int,
    @ColumnInfo(name = "azure_mode") val azureMode: Int,
    @ColumnInfo(name = "image_endpoint_mode") val imageEndpointMode: String?,
    @ColumnInfo(name = "image_endpoint_resolved") val imageEndpointResolved: String?,
    @ColumnInfo(name = "custom_user_agent") val customUserAgent: String?,
    @ColumnInfo(name = "is_enabled") val isEnabled: Int,
    @ColumnInfo(name = "sort_order") val sortOrder: Int,
    @ColumnInfo(name = "created_at") val createdAt: Long,
)

@Entity(tableName = "provider_model_entries", indices = [Index(value = ["provider_instance_id"])], foreignKeys = [ForeignKey(entity = ProviderInstanceEntity::class, parentColumns = ["id"], childColumns = ["provider_instance_id"], onDelete = ForeignKey.CASCADE)])
data class ProviderModelEntryEntity(
    @PrimaryKey val id: String,
    @ColumnInfo(name = "provider_instance_id") val providerInstanceId: String,
    @ColumnInfo(name = "base_model_json") val baseModelJson: String,
    @ColumnInfo(name = "overrides_json") val overridesJson: String?,
    @ColumnInfo(name = "is_custom") val isCustom: Int,
    @ColumnInfo(name = "is_hidden") val isHidden: Int,
    @ColumnInfo(name = "sort_order") val sortOrder: Int,
    @ColumnInfo(name = "user_modified_at") val userModifiedAt: Long?,
)

@Entity(tableName = "provider_model_groups")
data class ProviderModelGroupEntity(
    @PrimaryKey val id: String,
    val name: String,
    val strategy: String,
    @ColumnInfo(name = "fallback_strategy") val fallbackStrategy: String,
    @ColumnInfo(name = "default_thinking_level") val defaultThinkingLevel: String?,
    @ColumnInfo(name = "context_limit_tokens") val contextLimitTokens: Int?,
    @ColumnInfo(name = "last_context_limit_tokens") val lastContextLimitTokens: Int?,
    @ColumnInfo(name = "member_entry_ids_json") val memberEntryIdsJson: String,
    @ColumnInfo(name = "sort_order") val sortOrder: Int,
)

@Entity(tableName = "provider_thinking_rules", indices = [Index(value = ["provider_instance_id"])])
data class ProviderThinkingRuleEntity(
    @PrimaryKey val id: String,
    @ColumnInfo(name = "provider_instance_id") val providerInstanceId: String,
    val label: String,
    @ColumnInfo(name = "scope_kind") val scopeKind: String,
    @ColumnInfo(name = "scope_pattern") val scopePattern: String? = null,
    @ColumnInfo(name = "wire_format_json") val wireFormatJson: String? = null,
    @ColumnInfo(name = "reasoning_echo_json") val reasoningEchoJson: String? = null,
    @ColumnInfo(name = "sort_order") val sortOrder: Int = 0,
)
