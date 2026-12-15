package com.usesenko.app.data.db

import androidx.room.*

@Dao
interface ProviderConfigDao {

    @Query("SELECT * FROM provider_instances ORDER BY sort_order ASC")
    suspend fun loadInstances(): List<ProviderInstanceEntity>

    @Query("SELECT * FROM provider_model_entries ORDER BY provider_instance_id ASC,sort_order ASC")
    suspend fun loadEntries(): List<ProviderModelEntryEntity>

    @Query("SELECT * FROM provider_model_groups ORDER BY sort_order ASC")
    suspend fun loadGroups(): List<ProviderModelGroupEntity>

    @Query("SELECT * FROM provider_agent_loop_ids ORDER BY kind ASC,sort_order ASC")
    suspend fun loadAgentLoopIds(): List<ProviderAgentLoopIdEntity>

    @Query("SELECT * FROM provider_config_meta")
    suspend fun loadMeta(): List<ProviderConfigMetaEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertInstances(rows: List<ProviderInstanceEntity>): Unit

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertEntries(rows: List<ProviderModelEntryEntity>): Unit

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertGroups(rows: List<ProviderModelGroupEntity>): Unit

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertAgentLoopIds(rows: List<ProviderAgentLoopIdEntity>): Unit

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertMeta(rows: List<ProviderConfigMetaEntity>): Unit

    @Query("DELETE FROM provider_instances")
    suspend fun clearInstances(): Unit

    @Query("DELETE FROM provider_model_entries")
    suspend fun clearEntries(): Unit

    @Query("DELETE FROM provider_model_groups")
    suspend fun clearGroups(): Unit

    @Query("DELETE FROM provider_agent_loop_ids")
    suspend fun clearAgentLoopIds(): Unit

    @Query("DELETE FROM provider_config_meta")
    suspend fun clearMeta(): Unit

    @Transaction
    suspend fun replaceAll(instances: List<ProviderInstanceEntity>, entries: List<ProviderModelEntryEntity>, groups: List<ProviderModelGroupEntity>, loopIds: List<ProviderAgentLoopIdEntity>, meta: List<ProviderConfigMetaEntity>): Unit {
        clearAgentLoopIds(); clearGroups(); clearEntries(); clearInstances(); clearMeta()
        upsertInstances(instances); upsertEntries(entries); upsertGroups(groups); upsertAgentLoopIds(loopIds); upsertMeta(meta)
    }

    @Query("SELECT COUNT(*) FROM provider_instances")
    suspend fun instanceCount(): Int

    @Query("SELECT * FROM provider_thinking_rules WHERE provider_instance_id=:instanceId ORDER BY sort_order ASC")
    suspend fun loadThinkingRules(instanceId: String): List<ProviderThinkingRuleEntity>

    @Query("SELECT * FROM provider_thinking_rules ORDER BY provider_instance_id ASC,sort_order ASC")
    suspend fun loadAllThinkingRules(): List<ProviderThinkingRuleEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertThinkingRule(row: ProviderThinkingRuleEntity): Unit

    @Query("DELETE FROM provider_thinking_rules WHERE provider_instance_id=:instanceId")
    suspend fun deleteThinkingRulesForInstance(instanceId: String): Unit

    @Transaction
    suspend fun replaceThinkingRules(instanceId: String, rows: List<ProviderThinkingRuleEntity>): Unit {
        deleteThinkingRulesForInstance(instanceId)
        rows.forEach { upsertThinkingRule(it) }
    }

}
