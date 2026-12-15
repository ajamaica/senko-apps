package com.usesenko.app.data.repository

import com.usesenko.app.data.db.*
import com.usesenko.app.data.model.*
import kotlinx.serialization.json.Json

internal class ProviderConfigStorageFixture {
    val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; coerceInputValues = true }
    val events = mutableListOf<String>()
    val logs = mutableListOf<String>()
    var memory: String? = null
    var disk: String? = null
    var lastUsed: String? = null
    var commit = true
    var failureAt: String? = null
    var failure: Throwable = IllegalStateException("failure")
    var afterReplace: (suspend () -> Unit)? = null
    fun step(name: String) { events += name; if(name == failureAt) throw failure }
    var rows = ProviderConfigSnapshot(emptyList(), emptyList(), emptyList(), emptyList(), emptyList())
    val dao = object : ProviderConfigDao {
        override suspend fun instanceCount(): Int { step("count"); return rows.instances.size }
        override suspend fun loadInstances(): List<ProviderInstanceEntity> { step("instances"); return rows.instances }
        override suspend fun loadEntries(): List<ProviderModelEntryEntity> { step("entries"); return rows.entries }
        override suspend fun loadGroups(): List<ProviderModelGroupEntity> { step("groups"); return rows.groups }
        override suspend fun loadAgentLoopIds(): List<ProviderAgentLoopIdEntity> { step("loops"); return rows.loopIds }
        override suspend fun loadMeta(): List<ProviderConfigMetaEntity> { step("meta"); return rows.meta }
        override suspend fun replaceAll(instances: List<ProviderInstanceEntity>, entries: List<ProviderModelEntryEntity>,
            groups: List<ProviderModelGroupEntity>, loopIds: List<ProviderAgentLoopIdEntity>, meta: List<ProviderConfigMetaEntity>) {
            step("replace"); rows = ProviderConfigSnapshot(instances, entries, groups, loopIds, meta); afterReplace?.invoke()
        }
        override suspend fun upsertMeta(rows: List<ProviderConfigMetaEntity>) {
            step("complete"); this@ProviderConfigStorageFixture.rows = this@ProviderConfigStorageFixture.rows.copy(
                meta = this@ProviderConfigStorageFixture.rows.meta.filterNot { old -> rows.any { it.key == old.key } } + rows)
        }
        override suspend fun upsertInstances(rows: List<ProviderInstanceEntity>): Unit = error("unused")
        override suspend fun upsertEntries(rows: List<ProviderModelEntryEntity>): Unit = error("unused")
        override suspend fun upsertGroups(rows: List<ProviderModelGroupEntity>): Unit = error("unused")
        override suspend fun upsertAgentLoopIds(rows: List<ProviderAgentLoopIdEntity>): Unit = error("unused")
        override suspend fun clearInstances(): Unit = error("unused")
        override suspend fun clearEntries(): Unit = error("unused")
        override suspend fun clearGroups(): Unit = error("unused")
        override suspend fun clearAgentLoopIds(): Unit = error("unused")
        override suspend fun clearMeta(): Unit = error("unused")
        override suspend fun loadThinkingRules(instanceId: String): List<ProviderThinkingRuleEntity> = error("unused")
        override suspend fun loadAllThinkingRules(): List<ProviderThinkingRuleEntity> = error("unused")
        override suspend fun upsertThinkingRule(row: ProviderThinkingRuleEntity): Unit = error("unused")
        override suspend fun deleteThinkingRulesForInstance(instanceId: String): Unit = error("unused")
    }
    fun encode(config: ProviderConfig) = json.encodeToString(ProviderConfig.serializer(), config)
    fun config(label: String = "Original", empty: Boolean = false) = ProviderConfig(
        instances = if(empty) mutableListOf() else mutableListOf(ProviderInstance("p", label, ProviderType.openAI, ProviderCredential.apiKey, createdAt = 0)),
        modelEntries = if(empty) mutableListOf() else mutableListOf(ModelEntry("p", LLMModel("model", "Model", "Vendor"), uuid = "legacy")),
        modelGroups = if(empty) mutableListOf() else mutableListOf(ModelGroup(id = "g", name = "Group", memberEntryIds = mutableListOf("legacy"))),
        agentLoopModelEntryIds = if(empty) mutableListOf() else mutableListOf("legacy"), defaultPrimaryGroupId = if(empty) null else "g")
    fun seed(config: ProviderConfig = config(), mirror: String? = encode(config)) {
        rows = config.toSnapshot(json, mirror?.let(ProviderConfigStorage::hash)); memory = mirror; disk = mirror
    }
    val readMirror: () -> String? = { step("readMirror"); memory }
    val writeMirror: (String) -> Boolean = { value -> memory = value; step("commit"); if(commit) disk = value; commit }
    val readLastUsed: () -> String? = { step("lastUsed"); lastUsed }
    val writeLastUsed: (String) -> Unit = { step("migrate"); lastUsed = it }
    fun storage() = ProviderConfigStorage(dao, json, readMirror, writeMirror, readLastUsed, writeLastUsed,
        info = { logs += "info:$it" }, warn = { logs += "warn:$it" }, error = { logs += "error:$it" })
    fun restart() { memory = disk; events.clear(); failureAt = null; afterReplace = null }
    fun pending() = rows.meta.firstOrNull { it.key == ProviderConfigStorage.PENDING_MIRROR }?.value
}
