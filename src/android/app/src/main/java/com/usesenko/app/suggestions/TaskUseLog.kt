package com.usesenko.app.suggestions

import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * Records which Explore tasks the person starts. Recent uses (14 days) feed the
 * routine suggestion; the ever-used set feeds "try this". Times are epoch milliseconds.
 */
class TaskUseLog(private val prefs: SharedPreferences) {
    fun record(taskId: String, at: Long = System.currentTimeMillis()) {
        val stored = load().toMutableMap()
        stored[taskId] = (stored[taskId].orEmpty()) + at
        val cutoff = at - RETENTION_MS
        val kept = stored.mapValues { (_, times) -> times.filter { it >= cutoff } }.filterValues { it.isNotEmpty() }
        val json = JSONObject()
        kept.forEach { (id, times) -> json.put(id, JSONArray(times)) }
        val ever = everUsed() + taskId
        prefs.edit()
            .putString(USES_KEY, json.toString())
            .putString(EVER_USED_KEY, JSONArray(ever.sorted()).toString())
            .apply()
    }

    /**
     * Records a task inferred from a manual chat turn unless the same task was already logged recently
     * (for example, when the person started the chat from a Home or Explore task chip).
     */
    fun recordFromChat(taskId: String, at: Long = System.currentTimeMillis(), dedupeWindowMs: Long = 5L * 60_000L) {
        val recent = load()[taskId].orEmpty()
        if (recent.any { kotlin.math.abs(at - it) < dedupeWindowMs }) return
        record(taskId, at)
    }

    fun uses(since: Long): Map<String, List<Long>> =
        load().mapValues { (_, times) -> times.filter { it >= since }.sorted() }.filterValues { it.isNotEmpty() }

    fun everUsed(): Set<String> {
        val raw = prefs.getString(EVER_USED_KEY, null) ?: return emptySet()
        return runCatching {
            val array = JSONArray(raw)
            (0 until array.length()).map { array.getString(it) }.toSet()
        }.getOrDefault(emptySet())
    }

    private fun load(): Map<String, List<Long>> {
        val raw = prefs.getString(USES_KEY, null) ?: return emptyMap()
        return runCatching {
            val json = JSONObject(raw)
            val result = mutableMapOf<String, List<Long>>()
            for (id in json.keys()) {
                val array = json.getJSONArray(id)
                result[id] = (0 until array.length()).map { array.getLong(it) }
            }
            result
        }.getOrDefault(emptyMap())
    }

    private companion object {
        const val USES_KEY = "task_uses_v1"
        const val EVER_USED_KEY = "task_ever_used_v1"
        const val RETENTION_MS = 14L * 86_400_000L
    }
}
