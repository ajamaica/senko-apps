package com.usesenko.app.offload

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

enum class RepeatMode { ONCE, DAILY, WEEKDAYS }

class AlarmOffloadManager internal constructor(
    context: Context,
    private val backend: AlarmBackend,
    private val clock: () -> Long,
) {
    constructor(context: Context) : this(context, AndroidAlarmBackend(context), System::currentTimeMillis)

    companion object {
        const val CHANNEL_ID = "senko_alarms"
        const val EXTRA_ALARM_ID = "alarm_id"
        const val EXTRA_ALARM_LABEL = "alarm_label"
        // Different manager instances share a preference file, so a per-instance lock is insufficient.
        private val lock = Any()
    }
    private val preferences = context.getSharedPreferences("senko_alarms_prefs", Context.MODE_PRIVATE)
    private fun load(): JSONArray = runCatching { JSONArray(preferences.getString("alarms_json", "[]")) }.getOrElse { JSONArray() }
    private fun save(rows: JSONArray) { preferences.edit().putString("alarms_json", rows.toString()).apply() }
    private fun filter(rows: JSONArray, keep: (JSONObject) -> Boolean): JSONArray = JSONArray().apply {
        for (i in 0 until rows.length()) rows.getJSONObject(i).let { if (keep(it)) put(it) }
    }
    private fun register(row: JSONObject) {
        val id = row.getString("id"); val code = row.getInt("requestCode"); val label = row.getString("label")
        if (row.optString("repeatMode") == "DAILY") backend.daily(id, code, label, row.getLong("triggerAtMs"))
        else backend.exact(id, code, label, row.getLong("triggerAtMs"))
    }
    private fun cancel(row: JSONObject) { backend.cancel(row.getString("id"), row.getInt("requestCode"), row.getString("label")) }
    private fun create(row: JSONObject) {
        val rows = load()
        register(row)
        try { save(rows.put(row)) } catch (failure: Exception) {
            // A failed write must not leave an alarm that no manager can subsequently find.
            runCatching { cancel(row) }.exceptionOrNull()?.let { failure.addSuppressed(it) }
            throw failure
        }
    }

    fun scheduleAlarm(label: String, hour: Int, minute: Int, repeatMode: RepeatMode): String = synchronized(lock) {
        val id = UUID.randomUUID().toString()
        create(JSONObject().put("id", id).put("requestCode", id.hashCode()).put("label", label).put("type", "alarm")
            .put("hour", hour).put("minute", minute).put("repeatMode", repeatMode.name)
            .put("triggerAtMs", nextAlarmTime(clock(), hour, minute, repeatMode == RepeatMode.WEEKDAYS)))
        "Alarm scheduled: \"$label\" at ${"%02d:%02d".format(hour, minute)} ($repeatMode) [id=$id]"
    }
    fun scheduleTimer(label: String, durationSec: Int): String = synchronized(lock) {
        val id = UUID.randomUUID().toString()
        create(JSONObject().put("id", id).put("requestCode", id.hashCode()).put("label", label).put("type", "timer")
            .put("durationSec", durationSec).put("triggerAtMs", clock() + durationSec.toLong() * 1000))
        "Timer scheduled: \"$label\" in ${durationSec}s [id=$id]"
    }
    fun sweepExpiredOnce(): Int = synchronized(lock) {
        val rows = load(); val now = clock()
        val kept = filter(rows) { row ->
            val deadline = row.optLong("triggerAtMs", 0)
            !(deadline > 0 && deadline <= now && (row.optString("type") == "timer" || row.optString("repeatMode", "ONCE") == "ONCE"))
        }
        val removed = rows.length() - kept.length()
        if (removed > 0) save(kept)
        removed
    }
    fun listAlarms(): String = synchronized(lock) {
        sweepExpiredOnce()
        val rows = load()
        if (rows.length() == 0) return@synchronized "No active alarms or timers."
        buildString {
            append("Active alarms/timers (${rows.length()}):")
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                append("\n  - [${row.getString("type")}] \"${row.getString("label")}\" id=${row.getString("id")}")
                if (row.has("hour")) append(" at ${"%02d:%02d".format(row.getInt("hour"), row.getInt("minute"))} (${row.optString("repeatMode", "ONCE")})")
                else if (row.has("durationSec")) append(" duration=${row.getInt("durationSec")}s")
            }
        }
    }
    fun cancelAlarm(alarmId: String): String = synchronized(lock) {
        val rows = load(); var found = false
        val kept = filter(rows) { row ->
            if (row.getString("id") != alarmId) true else { cancel(row); found = true; false }
        }
        if (!found) return@synchronized "Error: no alarm found with id=$alarmId"
        save(kept)
        "Alarm cancelled: id=$alarmId"
    }
    fun onAlarmFired(alarmId: String): Unit = synchronized(lock) {
        val rows = load(); var changed = false
        val kept = filter(rows) { row ->
            if (row.optString("id") != alarmId) return@filter true
            when {
                row.optString("type") == "timer" || row.optString("repeatMode", "ONCE") == "ONCE" -> { changed = true; false }
                row.optString("repeatMode") == "WEEKDAYS" -> {
                    row.put("triggerAtMs", nextAlarmTime(clock(), row.getInt("hour"), row.getInt("minute"), true))
                    register(row); changed = true; true
                }
                else -> true
            }
        }
        if (changed) save(kept)
    }
    fun rescheduleAll(): Unit = synchronized(lock) {
        val rows = load()
        if (rows.length() == 0) return@synchronized
        val now = clock()
        val kept = filter(rows) { row ->
            val repeat = row.optString("repeatMode", "ONCE")
            if (repeat in setOf("DAILY", "WEEKDAYS")) row.put("triggerAtMs", nextAlarmTime(now, row.getInt("hour"), row.getInt("minute"), repeat == "WEEKDAYS"))
            if (row.optLong("triggerAtMs", 0) <= now) false else { register(row); true }
        }
        save(kept)
    }
}
