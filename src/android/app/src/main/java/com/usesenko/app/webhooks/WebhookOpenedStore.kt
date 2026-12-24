package com.usesenko.app.webhooks

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/** What this device knows about webhook events: which arrived by push and which chat each one opened. */
class WebhookOpenedStore(private val prefs: SharedPreferences) {
    constructor(context: Context) : this(context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE))

    /** The last push token sent to the server, kept so sign-out can take it off. */
    var pushToken: String?
        get() = prefs.getString(PUSH_TOKEN, null)
        set(value) { prefs.edit().putString(PUSH_TOKEN, value).apply() }

    /** The session that [pushToken] was uploaded for; null until the upload succeeds. */
    var pushAccount: String?
        get() = prefs.getString(PUSH_ACCOUNT, null)
        set(value) { prefs.edit().putString(PUSH_ACCOUNT, value).apply() }

    fun delivered(eventId: String, webhookId: String, atMs: Long) = synchronized(lock) {
        val rows = rows(DELIVERED).filter { atMs - it.optLong(AT) <= CLAIM_WINDOW_MS && it.optString(EVENT) != eventId }
        // Written before returning: the process can die right after a push.
        save(DELIVERED, rows + JSONObject().put(EVENT, eventId).put(HOOK, webhookId).put(AT, atMs), now = true)
    }

    /** True only the first time, shortly after the event's push arrived, and for the webhook the push named. */
    fun claim(eventId: String, webhookId: String, nowMs: Long): Boolean = synchronized(lock) {
        val rows = rows(DELIVERED)
        val row = rows.firstOrNull { it.optString(EVENT) == eventId && it.optString(HOOK) == webhookId }
            ?: return@synchronized false
        // The replay guard, so it is on disk before anything runs.
        save(DELIVERED, rows.filterNot { it === row }, now = true)
        nowMs - row.optLong(AT) <= CLAIM_WINDOW_MS
    }

    fun sessionId(eventId: String): String? = synchronized(lock) {
        rows(OPENED).firstOrNull { it.optString(EVENT) == eventId }?.optString(SESSION)
    }

    fun opened(eventId: String, sessionId: String) = synchronized(lock) {
        val rows = rows(OPENED).filterNot { it.optString(EVENT) == eventId }
        save(OPENED, (rows + JSONObject().put(EVENT, eventId).put(SESSION, sessionId)).takeLast(MAX_OPENED))
        // It has run, so its link has nothing left to claim.
        save(DELIVERED, rows(DELIVERED).filterNot { it.optString(EVENT) == eventId })
    }

    private fun rows(key: String): List<JSONObject> = runCatching {
        val rows = JSONArray(prefs.getString(key, null) ?: "[]")
        (0 until rows.length()).mapNotNull { rows.optJSONObject(it) }
    }.getOrDefault(emptyList())

    @SuppressLint("ApplySharedPref")
    private fun save(key: String, rows: List<JSONObject>, now: Boolean = false) {
        val edit = prefs.edit().putString(key, JSONArray(rows).toString())
        if (now) edit.commit() else edit.apply()
    }

    companion object {
        const val PREFS_NAME = "senko_webhook_events_prefs"
        private const val PUSH_TOKEN = "push_token"
        private const val PUSH_ACCOUNT = "push_account"
        private const val DELIVERED = "delivered_json"
        private const val OPENED = "opened_json"
        private const val EVENT = "event"
        private const val HOOK = "hook"
        private const val AT = "at"
        private const val SESSION = "session"
        private const val CLAIM_WINDOW_MS = 48 * 60 * 60 * 1000L
        private const val MAX_OPENED = 500
        private val lock = Any()
    }
}
