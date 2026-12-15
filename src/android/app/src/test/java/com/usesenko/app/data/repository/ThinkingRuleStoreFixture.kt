package com.usesenko.app.data.repository

import com.usesenko.app.data.db.*
import com.usesenko.app.provider.thinking.*
import java.util.concurrent.CopyOnWriteArrayList

internal class ThinkingRuleStoreFixture {
    val contextFixture = ProviderRepositoryLoadGuardTest.Fixture(false)
    val rows = linkedMapOf<String, ProviderThinkingRuleEntity>()
    val events = CopyOnWriteArrayList<String>()
    var failureAt: String? = null
    var failure: Throwable = IllegalStateException("database unavailable")
    var onRead: suspend (String) -> Unit = {}
    var onAll: suspend () -> Unit = {}
    var afterReplace: suspend () -> Unit = {}
    private fun step(name: String) { events += name; if(failureAt == name) throw failure }
    val dao = object : ProviderConfigDao by contextFixture.storage.dao {
        override suspend fun loadThinkingRules(instanceId: String): List<ProviderThinkingRuleEntity> {
            step("read:$instanceId")
            val snapshot=rows.values.filter { it.providerInstanceId==instanceId }.sortedBy { it.sortOrder }
            onRead(instanceId);return snapshot
        }
        override suspend fun loadAllThinkingRules(): List<ProviderThinkingRuleEntity> {
            step("all");val snapshot=rows.values.sortedWith(compareBy({it.providerInstanceId},{it.sortOrder}))
            onAll();return snapshot
        }
        override suspend fun replaceThinkingRules(instanceId: String, rows: List<ProviderThinkingRuleEntity>) {
            step("replace:$instanceId")
            this@ThinkingRuleStoreFixture.rows.values.removeAll { it.providerInstanceId==instanceId }
            rows.forEach { this@ThinkingRuleStoreFixture.rows[it.id]=it }
            afterReplace()
        }
        override suspend fun upsertThinkingRule(row: ProviderThinkingRuleEntity) {step("upsert:${row.id}");rows[row.id]=row}
        override suspend fun deleteThinkingRulesForInstance(instanceId: String) {step("drop:$instanceId");rows.values.removeAll {it.providerInstanceId==instanceId}}
    }
    val cache=linkedMapOf<String,List<ThinkingRule>>()
    val store=ProviderThinkingRuleStore(dao,{owner,rules->events+="publish:$owner";cache[owner]=rules},
        {all->events+="publishAll";cache.clear();cache.putAll(all)},{"generated"})
    val repository = ProviderRepository(contextFixture.context,contextFixture.prefs,dao,false) { contextFixture.prefs }
    fun row(id:String, owner:String="p", position:Int=0, label:String=id)=ProviderThinkingRuleEntity(id,owner,label,"allModels",sortOrder=position)
    fun rule(label:String="Edited")=ThinkingRule(ThinkingRule.Kind.CUSTOM,ThinkingRule.Scope.AllModels,null,label=label)
    fun seed() {rows.clear();listOf(row("a",position=0),row("b",position=1),row("c",position=2),row("foreign","q")).forEach {rows[it.id]=it}}
    fun ordered(owner:String="p")=rows.values.filter {it.providerInstanceId==owner}.sortedBy {it.sortOrder}
}
