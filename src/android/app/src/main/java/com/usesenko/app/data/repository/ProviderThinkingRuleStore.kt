package com.usesenko.app.data.repository

import com.usesenko.app.backup.BackupThinkingRuleRecord
import com.usesenko.app.data.db.ProviderConfigDao
import com.usesenko.app.data.db.ProviderThinkingRuleEntity
import com.usesenko.app.provider.thinking.ThinkingRule
import com.usesenko.app.provider.thinking.ThinkingRuleCoding
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.UUID

/** Serializes this repository's rule operations through database completion and cache publication. */
internal class ProviderThinkingRuleStore(
    private val dao: ProviderConfigDao,
    private val publish: (String, List<ThinkingRule>) -> Unit,
    private val publishAll: (Map<String, List<ThinkingRule>>) -> Unit,
    private val newId: () -> String = { UUID.randomUUID().toString() },
) {
    private val mutex = Mutex()

    suspend fun rules(instance: String): List<ThinkingRule> = optional(emptyList()) {
        mutex.withLock { dao.loadThinkingRules(instance).map(ThinkingRuleCoding::toRule) }
    }

    suspend fun settings(instance: String): List<ThinkingRule> = mutex.withLock {
        dao.loadThinkingRules(instance).map { ThinkingRuleCoding.toRule(it).copy(id = it.id) }
    }

    suspend fun ids(instance: String): List<String> = optional(emptyList()) {
        mutex.withLock { dao.loadThinkingRules(instance).map { it.id } }
    }

    suspend fun warm() = optional(Unit) { mutex.withLock { warmLocked() } }

    private suspend fun warmLocked() {
        val grouped = dao.loadAllThinkingRules().groupBy { it.providerInstanceId }
        publishAll(grouped.mapValues { (_, rows) -> decode(rows.sortedBy { it.sortOrder }) })
    }

    suspend fun save(instance: String, rule: ThinkingRule, id: String?): String = mutex.withLock {
        val key = id ?: newId()
        val current = dao.loadThinkingRules(instance)
        val position = current.indexOfFirst { it.id == key }
        if (position < 0) {
            require(dao.loadAllThinkingRules().none { it.id == key && it.providerInstanceId != instance }) {
                "Thinking rule belongs to another provider"
            }
        }
        val row = ThinkingRuleCoding.toEntity(rule, key, instance, 0)
        val updated = if (position < 0) listOf(row) + current
            else current.mapIndexed { index, old -> if (index == position) row else old }
        replace(instance, updated)
        key
    }

    suspend fun delete(instance: String, id: String) = mutex.withLock {
        // Read before writing, and delete only within the requested provider's transaction.
        replace(instance, dao.loadThinkingRules(instance).filterNot { it.id == id })
    }

    suspend fun reorder(instance: String, requested: List<String>) = mutex.withLock {
        val remaining = dao.loadThinkingRules(instance).associateByTo(LinkedHashMap()) { it.id }
        val ordered = buildList {
            for (id in requested) remaining.remove(id)?.let(::add)
            addAll(remaining.values)
        }
        replace(instance, ordered)
    }

    private suspend fun replace(instance: String, rows: List<ProviderThinkingRuleEntity>) {
        val dense = rows.mapIndexed { index, row -> row.copy(sortOrder = index) }
        val rules = decode(dense)
        dao.replaceThinkingRules(instance, dense)
        // The transaction succeeded. A second database read must not erase these rules on failure.
        publish(instance, rules)
    }

    suspend fun removeProvider(instance: String) = optional(Unit) {
        mutex.withLock {
            dao.deleteThinkingRulesForInstance(instance)
            publish(instance, emptyList())
        }
    }

    /** Preserve Android restore's existing-ID-wins policy and sequential write/count behavior. */
    suspend fun restore(records: List<BackupThinkingRuleRecord>): Pair<Int, Int> = mutex.withLock {
        if (records.isEmpty()) return@withLock 0 to 0
        val existing = dao.loadAllThinkingRules().map { it.id }.toHashSet()
        var written = 0
        for (record in records) {
            if (record.id in existing) continue
            dao.upsertThinkingRule(ProviderThinkingRuleEntity(
                id = record.id, providerInstanceId = record.instanceId, label = record.label,
                scopeKind = record.scopeKind, scopePattern = record.scopePattern,
                wireFormatJson = record.wireFormatJson.takeIf { it.isNotBlank() && it != "{}" },
                reasoningEchoJson = null, sortOrder = record.sortOrder,
            ))
            written++
        }
        optional(Unit) { warmLocked() }
        written to (records.size - written)
    }

    private fun decode(rows: List<ProviderThinkingRuleEntity>) = rows.map(ThinkingRuleCoding::toRule)

    private suspend fun <T> optional(fallback: T, action: suspend () -> T): T = try {
        action()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        fallback
    }
}
