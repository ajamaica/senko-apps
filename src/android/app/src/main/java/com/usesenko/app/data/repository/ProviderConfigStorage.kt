package com.usesenko.app.data.repository

import com.usesenko.app.data.db.*
import com.usesenko.app.data.model.ProviderConfig
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.security.MessageDigest

/** Reconcile Room with the JSON mirror, retaining evidence of an interrupted mirror write. */
internal class ProviderConfigStorage(
    private val db: ProviderConfigDao,
    private val json: Json,
    private val readMirror: () -> String?,
    private val writeMirror: (String) -> Boolean,
    private val readLastUsed: () -> String?,
    private val writeLastUsed: (String) -> Unit,
    private val info: (String) -> Unit = {},
    private val warn: (String) -> Unit = {},
    private val error: (String) -> Unit = {},
) {
    private val access = Mutex()

    suspend fun load(): ProviderConfig = access.withLock { loadUnlocked() }

    suspend fun save(config: ProviderConfig): ProviderConfig = access.withLock { persist(config) }

    private suspend fun loadUnlocked(): ProviderConfig {
        val raw = readMirror()
        var readFailed = false
        val count = recover("[ProviderStore] DAO instanceCount failed", { readFailed = true; 0 }) { db.instanceCount() }
        info("[ProviderStore] load: dbInstances=$count daoFailed=$readFailed mirrorBytes=${raw?.length ?: -1}")
        val stored = recover("[ProviderStore] DB load failed, falling back to JSON", { readFailed = true; null }) {
            if (count > 0) readSnapshot() else if (readFailed) null else {
                val meta = db.loadMeta()
                // A committed empty configuration is distinct from a fresh database.
                if (meta.any { it.key == ProviderConfigMetaKeys.JSON_SYNC_HASH && it.value != null }) readSnapshot(meta) else null
            }
        }
        val database = stored?.first
        val meta = stored?.second.orEmpty()
        val expected = meta.firstOrNull { it.key == ProviderConfigMetaKeys.JSON_SYNC_HASH }?.value
        val pending = pendingHashes(meta)
        if (database != null) {
            val actual = raw?.let(::hash)
            if (actual == expected) {
                if (pending.isNotEmpty()) recover("[ProviderStore] mirror repair failed", { Unit }) {
                    if (raw == null) persist(database) else finishMirror(raw)
                    Unit
                }
                return database
            }
            if ((actual ?: MISSING_MIRROR) in pending) {
                warn("[ProviderStore] interrupted mirror write; keeping DB and repairing unchanged JSON mirror")
                return recover("[ProviderStore] mirror repair failed", { database }) { persist(database) }
            }
            info("[ProviderStore] hash mismatch (stored=${expected?.take(8)} live=${actual?.take(8)}) — re-importing JSON mirror")
        }
        val parsed = raw?.let {
            recover("[ProviderStore] JSON decode failed", { null }) { json.decodeFromString<ProviderConfig>(it) }
        }
        if (parsed != null) {
            val imported = recover("[ProviderStore] JSON→DB import failed", { parsed }) { persist(parsed) }
            migrateLastUsed(parsed)
            info("[ProviderStore] migrated/synced ${imported.instances.size} instances ${imported.modelEntries.size} entries from JSON → Room")
            return imported
        }
        if (database != null) {
            warn("[ProviderStore] mirror unreadable + re-import failed; keeping ${database.instances.size} DB instances as authoritative")
            return database
        }
        if (readFailed) {
            error("[ProviderStore] REFUSING empty config — DB read failed and JSON mirror unusable; not overwriting a possibly-populated store")
            throw IllegalStateException("Provider store unreadable (DB read failed, JSON mirror unusable) — refusing to load an empty config that would overwrite existing providers")
        }
        return ProviderConfig()
    }

    private suspend fun persist(config: ProviderConfig): ProviderConfig {
        val text = json.encodeToString(ProviderConfig.serializer(), config)
        val previous = pendingHashes(db.loadMeta()) + (readMirror()?.let(::hash) ?: MISSING_MIRROR)
        val rows = config.toSnapshot(json, jsonSyncHash = hash(text)).let {
            it.copy(meta = it.meta + ProviderConfigMetaEntity(PENDING_MIRROR, json.encodeToString(previous.distinct())))
        }
        // Keep every possible prior disk value until a synchronous mirror write succeeds.
        // A failed SharedPreferences commit can still change its in-memory value.
        db.replaceAll(rows.instances, rows.entries, rows.groups, rows.loopIds, rows.meta)
        finishMirror(text)
        return rows.toProviderConfig(json)
    }

    private suspend fun readSnapshot(knownMeta: List<ProviderConfigMetaEntity>? = null): Pair<ProviderConfig, List<ProviderConfigMetaEntity>> {
        val rows = ProviderConfigSnapshot(db.loadInstances(), db.loadEntries(), db.loadGroups(), db.loadAgentLoopIds(), knownMeta ?: db.loadMeta())
        return rows.toProviderConfig(json) to rows.meta
    }

    private fun pendingHashes(meta: List<ProviderConfigMetaEntity>): List<String> =
        meta.firstOrNull { it.key == PENDING_MIRROR }?.value?.let { json.decodeFromString<List<String>>(it) }.orEmpty()

    private suspend fun finishMirror(text: String) {
        if (writeMirror(text)) clearPending() else {
            warn("[ProviderStore] mirror commit() returned false — DB updated but JSON write rejected (disk full? prefs corruption?); DB remains authoritative")
        }
    }

    private suspend fun clearPending() {
        recover("[ProviderStore] mirror completion marker update failed", { Unit }) {
            db.upsertMeta(listOf(ProviderConfigMetaEntity(PENDING_MIRROR, null)))
        }
    }

    private fun migrateLastUsed(parsed: ProviderConfig) {
        val previous = readLastUsed()?.takeUnless { '/' in it } ?: return
        val entry = parsed.modelEntries.firstOrNull { it.uuid == previous } ?: return
        val rewritten = compositeEntryKey(entry.providerInstanceId, entry.baseModel.id)
        writeLastUsed(rewritten)
        info("[ProviderStore] lastUsedEntryId rewritten ${previous.take(8)} → $rewritten")
    }

    private suspend inline fun <T> recover(prefix: String, fallback: () -> T, operation: () -> T): T = try {
        operation()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (failure: Exception) {
        warn("$prefix: ${failure.message}")
        fallback()
    }

    companion object {
        internal const val PENDING_MIRROR = "json_mirror_previous_hashes"
        private const val MISSING_MIRROR = "<missing>"
        internal fun hash(value: String): String = buildString {
            for (byte in MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))) {
                val number = byte.toInt() and 255
                append("0123456789abcdef"[number ushr 4])
                append("0123456789abcdef"[number and 15])
            }
        }
    }
}
