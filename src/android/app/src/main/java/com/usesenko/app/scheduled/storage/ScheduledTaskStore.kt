package com.usesenko.app.scheduled

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import org.json.JSONArray

class ScheduledTaskStore(private val prefs: SharedPreferences) {
    constructor(context: Context) : this(context.getSharedPreferences("senko_scheduled_tasks_prefs", Context.MODE_PRIVATE))

    fun all(): List<ScheduledTask> = synchronized(lock) {
        val stored = prefs.getString(KEY, null) ?: "[]"
        runCatching {
            val rows = JSONArray(stored)
            (0 until rows.length()).mapNotNull { index ->
                runCatching { ScheduledTask.fromJson(rows.getJSONObject(index)) }.getOrNull()
            }
        }.getOrDefault(emptyList())
    }

    fun get(taskId: String): ScheduledTask? = all().firstOrNull { it.id == taskId }

    fun upsert(task: ScheduledTask) = synchronized(lock) {
        save(all().filterNot { it.id == task.id } + task)
    }

    fun update(taskId: String, transform: (ScheduledTask) -> ScheduledTask): ScheduledTask? = synchronized(lock) {
        val tasks = all()
        val previous = tasks.firstOrNull { it.id == taskId } ?: return@synchronized null
        val replacement = transform(previous)
        require(replacement.id == taskId)
        save(tasks.map { if (it.id == taskId) replacement else it })
        replacement
    }

    fun delete(taskId: String) = synchronized(lock) { save(all().filterNot { it.id == taskId }) }
    fun clear() = synchronized(lock) { prefs.edit().remove(KEY).apply() }

    fun observe(): Flow<List<ScheduledTask>> = callbackFlow {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == KEY) trySend(all())
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        trySend(all())
        awaitClose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    private fun save(tasks: List<ScheduledTask>) { prefs.edit().putString(KEY, JSONArray(tasks.map { it.toJson() }).toString()).apply() }

    companion object {
        private const val KEY = "tasks_json"
        private val lock = Any()
    }
}
