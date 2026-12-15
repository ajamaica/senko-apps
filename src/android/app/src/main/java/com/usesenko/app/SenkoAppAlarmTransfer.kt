package com.usesenko.app

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.provider.AlarmClock
import java.util.Calendar
import org.json.JSONArray
import org.json.JSONObject

/** Transfers the legacy preference queue to Clock, retaining unsuccessful handoffs. */
internal object SenkoAppAlarmTransfer {
    internal data class Request(
        val label: String,
        val timerSeconds: Int? = null,
        val hour: Int = 0,
        val minute: Int = 0,
        val days: List<Int> = emptyList(),
    )

    fun run(context: Context) {
        val preferences = context.getSharedPreferences("senko_alarms_prefs", Context.MODE_PRIVATE)
        transfer(preferences, System.currentTimeMillis()) { request ->
            val intent = Intent(if (request.timerSeconds == null) AlarmClock.ACTION_SET_ALARM else AlarmClock.ACTION_SET_TIMER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                .putExtra(AlarmClock.EXTRA_MESSAGE, request.label)
            if (request.timerSeconds != null) intent.putExtra(AlarmClock.EXTRA_LENGTH, request.timerSeconds)
            else {
                intent.putExtra(AlarmClock.EXTRA_HOUR, request.hour)
                    .putExtra(AlarmClock.EXTRA_MINUTES, request.minute)
                if (request.days.isNotEmpty()) intent.putIntegerArrayListExtra(AlarmClock.EXTRA_DAYS, ArrayList(request.days))
            }
            context.startActivity(intent)
        }
    }

    internal fun transfer(preferences: SharedPreferences, now: Long, send: (Request) -> Unit) {
        val raw = preferences.getString("alarms_json", null) ?: return
        if (raw == "[]") return
        val records = try { JSONArray(raw) } catch (_: Exception) { return }
        val pending = JSONArray()
        for (index in 0 until records.length()) {
            val record = records.optJSONObject(index) ?: continue
            val request = request(record, now) ?: continue
            try { send(request) }
            catch (_: Exception) { pending.put(record) }
        }
        preferences.edit().apply {
            if (pending.length() == 0) remove("alarms_json")
            else putString("alarms_json", pending.toString())
        }.apply()
    }

    private fun request(record: JSONObject, now: Long): Request? {
        val timer = record.optString("type") == "timer"
        val repeat = record.optString("repeatMode", "ONCE")
        val deadline = record.optLong("triggerAtMs", 0)
        if (deadline > 0 && deadline <= now && (timer || repeat == "ONCE")) return null
        if (timer) {
            val seconds = if (deadline > now) ((deadline - now) / 1000).coerceAtLeast(1).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
                else record.optInt("durationSec", 0)
            if (seconds <= 0) return null
            return Request(record.optString("label", "Timer"), timerSeconds = seconds)
        }
        val days = when (repeat) {
            "DAILY" -> (Calendar.SUNDAY..Calendar.SATURDAY).toList()
            "WEEKDAYS" -> (Calendar.MONDAY..Calendar.FRIDAY).toList()
            else -> emptyList()
        }
        return Request(record.optString("label", "Alarm"), hour = record.optInt("hour", 0),
            minute = record.optInt("minute", 0), days = days)
    }
}
