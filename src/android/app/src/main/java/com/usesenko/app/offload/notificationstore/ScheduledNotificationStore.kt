package com.usesenko.app.offload

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

internal class ScheduledNotificationStore(context: Context) {
    private val preferences = context.getSharedPreferences("senko_scheduled_notifications", Context.MODE_PRIVATE)

    fun loadAll(): JSONArray = synchronized(lock) {
        runCatching { JSONArray(preferences.getString(KEY, null) ?: "[]") }.getOrElse { JSONArray() }
    }

    fun add(entry: JSONObject) = synchronized(lock) {
        save(loadAll().put(entry))
    }

    fun get(id: String): JSONObject? = synchronized(lock) {
        val entries = loadAll()
        (0 until entries.length()).asSequence().map { entries.getJSONObject(it) }.firstOrNull { it.optString("id") == id }
    }

    fun remove(id: String): Boolean = synchronized(lock) {
        val entries = loadAll()
        val index = (0 until entries.length()).firstOrNull { entries.getJSONObject(it).optString("id") == id }
        if (index == null) false else {
            entries.remove(index)
            save(entries)
            true
        }
    }

    fun clear() = synchronized(lock) { preferences.edit().remove(KEY).apply() }

    fun sweepExpired() = synchronized(lock) {
        val now = System.currentTimeMillis()
        val entries = loadAll()
        val retained = JSONArray()
        for (i in 0 until entries.length()) {
            val entry = entries.getJSONObject(i)
            val at = entry.optLong("trigger_at_ms")
            if (at <= 0 || at > now) retained.put(entry)
        }
        if (retained.length() != entries.length()) save(retained)
    }

    private fun save(entries: JSONArray) { preferences.edit().putString(KEY, entries.toString()).apply() }

    companion object {
        private const val KEY = "scheduled"
        private val lock = Any()
    }
}
