package com.usesenko.app.webhooks

import android.content.Context
import android.content.SharedPreferences
import com.usesenko.app.scheduled.ScheduledRun
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import org.json.JSONArray

class WebhookTaskStore(private val prefs: SharedPreferences) {
    constructor(context: Context) : this(context.getSharedPreferences("senko_webhook_tasks_prefs", Context.MODE_PRIVATE))

    fun all(): List<WebhookTask> = synchronized(lock) {
        val stored = prefs.getString(KEY, null) ?: "[]"
        runCatching {
            val rows = JSONArray(stored)
            (0 until rows.length()).mapNotNull { index -> rows.optJSONObject(index)?.let(WebhookTask::fromJson) }
        }.getOrDefault(emptyList())
    }

    fun get(id: String): WebhookTask? = all().firstOrNull { it.id == id }

    fun byWebhook(webhookId: String): WebhookTask? = all().firstOrNull { it.webhookId == webhookId }

    fun upsert(task: WebhookTask) = synchronized(lock) {
        save(all().filterNot { it.id == task.id } + task)
    }

    fun delete(id: String) = synchronized(lock) { save(all().filterNot { it.id == id }) }

    /** Reads and writes under one lock, so a change made meanwhile is not lost. */
    fun update(id: String, transform: (WebhookTask) -> WebhookTask): WebhookTask? = synchronized(lock) {
        val tasks = all()
        val previous = tasks.firstOrNull { it.id == id } ?: return@synchronized null
        val replacement = transform(previous)
        require(replacement.id == id)
        save(tasks.map { if (it.id == id) replacement else it })
        replacement
    }

    fun recordRun(id: String, sessionId: String) {
        val run = ScheduledRun(firedAt = System.currentTimeMillis(), sessionId = sessionId, preview = null, ok = true)
        update(id) { it.copy(runs = (listOf(run) + it.runs).take(WebhookTask.MAX_RUNS)) }
    }

    fun observe(): Flow<List<WebhookTask>> = callbackFlow {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == KEY) trySend(all())
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        trySend(all())
        awaitClose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    /** The server's last word on whether [account] subscribes; null when it has not said. */
    fun subscriber(account: String): Boolean? =
        if (prefs.contains(SUBSCRIBER + account)) prefs.getBoolean(SUBSCRIBER + account, false) else null

    fun rememberSubscriber(account: String, subscriber: Boolean) {
        prefs.edit().putBoolean(SUBSCRIBER + account, subscriber).apply()
    }

    private fun save(tasks: List<WebhookTask>) { prefs.edit().putString(KEY, JSONArray(tasks.map { it.toJson() }).toString()).apply() }

    companion object {
        private const val KEY = "tasks_json"
        private const val SUBSCRIBER = "subscriber:"
        private val lock = Any()
    }
}
