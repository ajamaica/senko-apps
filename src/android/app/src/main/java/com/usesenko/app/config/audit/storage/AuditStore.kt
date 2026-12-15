package com.usesenko.app.config.audit

import android.content.Context
import android.database.Cursor
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Bounded, persistent audit history shared by settings and native commands. */
class ConfigAuditLog private constructor(context: Context) {
    private val database = AuditDatabase(context.applicationContext)
    private val changes = MutableStateFlow(0)
    val revision: StateFlow<Int> = changes.asStateFlow()

    // Serialize writes and notifications together: a committed change advances revision once.
    @Synchronized
    fun append(entry: ConfigAuditEntry) {
        val db = database.writableDatabase
        db.beginTransactionNonExclusive()
        try {
            db.execSQL("""
                INSERT OR REPLACE INTO config_audit
                (id, at, actor, session_id, scope, key, old_value, new_value,
                 confirmed_at, status, revert_of, caption)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """.trimIndent(), arrayOf(
                entry.id, entry.at, entry.actor.raw, entry.sessionId, entry.scope, entry.key,
                entry.oldValueJSON, entry.newValueJSON, entry.confirmedAt, entry.status.raw,
                entry.revertOf, entry.caption,
            ))
            db.execSQL("DELETE FROM config_audit WHERE id NOT IN (SELECT id FROM config_audit ORDER BY at DESC LIMIT $CAPACITY)")
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        changes.value += 1
    }

    @Synchronized
    fun markReverted(id: String) {
        database.writableDatabase.execSQL("UPDATE config_audit SET status = ? WHERE id = ?", arrayOf(ConfigAuditStatus.REVERTED.raw, id))
        changes.value += 1
    }

    @Synchronized
    fun clearAll() {
        database.writableDatabase.execSQL("DELETE FROM config_audit")
        changes.value += 1
    }

    @Synchronized
    fun recent(limit: Int = 200, scope: String? = null): List<ConfigAuditEntry> {
        val selection = if (scope == null) "" else " WHERE scope = ?"
        val sql = "SELECT * FROM config_audit$selection ORDER BY at DESC LIMIT ${limit.coerceIn(1, CAPACITY)}"
        return database.readableDatabase.rawQuery(sql, scope?.let { arrayOf(it) }).use { cursor ->
            buildList {
                while (cursor.moveToNext()) readEntry(cursor)?.let { add(it) }
            }
        }
    }

    @Synchronized
    fun get(id: String): ConfigAuditEntry? = database.readableDatabase
        .rawQuery("SELECT * FROM config_audit WHERE id = ?", arrayOf(id)).use { cursor ->
            if (cursor.moveToFirst()) readEntry(cursor) else null
        }

    data class Usage(val count: Int, val capacity: Int)

    @Synchronized
    fun usage(): Usage = database.readableDatabase.rawQuery("SELECT COUNT(*) FROM config_audit", null).use { cursor ->
        cursor.moveToFirst()
        Usage(cursor.getInt(0), CAPACITY)
    }

    private fun readEntry(cursor: Cursor): ConfigAuditEntry? {
        fun text(column: String) = cursor.getString(cursor.getColumnIndexOrThrow(column))
        fun optional(column: String): String? {
            val index = cursor.getColumnIndexOrThrow(column)
            return if (cursor.isNull(index)) null else cursor.getString(index)
        }
        val status = ConfigAuditStatus.fromRaw(text("status")) ?: return null
        val confirmed = cursor.getColumnIndexOrThrow("confirmed_at")
        return ConfigAuditEntry(
            id = text("id"), at = cursor.getLong(cursor.getColumnIndexOrThrow("at")),
            actor = ConfigAuditActor.fromRaw(text("actor")), sessionId = optional("session_id"),
            scope = text("scope"), key = text("key"), oldValueJSON = text("old_value"), newValueJSON = text("new_value"),
            confirmedAt = if (cursor.isNull(confirmed)) null else cursor.getLong(confirmed),
            status = status, revertOf = optional("revert_of"), caption = optional("caption"),
        )
    }

    companion object {
        private const val CAPACITY = 1000
        @Volatile private var instance: ConfigAuditLog? = null

        @Synchronized
        fun init(context: Context): ConfigAuditLog = instance ?: ConfigAuditLog(context).also { instance = it }

        fun get(): ConfigAuditLog = checkNotNull(instance) {
            "ConfigAuditLog not initialized; call init() from Application.onCreate"
        }
    }
}
