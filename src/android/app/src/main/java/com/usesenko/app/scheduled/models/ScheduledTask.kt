package com.usesenko.app.scheduled

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.UUID

data class ScheduledRun(val firedAt: Long, val sessionId: String?, val preview: String?, val ok: Boolean) {
    fun toJson(): JSONObject = JSONObject().put("firedAt", firedAt).put("sessionId", sessionId).put("preview", preview).put("ok", ok)
    companion object {
        fun fromJson(o: JSONObject) = ScheduledRun(o.optLong("firedAt"), o.optionalText("sessionId"), o.optionalText("preview"), o.optBoolean("ok", true))
    }
}

enum class ScheduledRepeatMode { ONCE, DAILY, WEEKDAYS, CUSTOM }

sealed class ScheduledTargetMode {
    object NewSession : ScheduledTargetMode()
    data class AppendToSession(val sessionId: String) : ScheduledTargetMode()
    data class RerunMessage(val sessionId: String, val messageId: String) : ScheduledTargetMode()

    fun encode(): String = when (this) {
        NewSession -> "NEW_SESSION"
        is AppendToSession -> "APPEND_TO:$sessionId"
        is RerunMessage -> "RERUN:$sessionId:$messageId"
    }
    val sessionIdOrNull: String? get() = when (this) {
        NewSession -> null
        is AppendToSession -> sessionId
        is RerunMessage -> sessionId
    }
    companion object {
        fun decode(raw: String?): ScheduledTargetMode {
            if (raw == null) return NewSession
            if (raw.startsWith("APPEND_TO:")) return AppendToSession(raw.removePrefix("APPEND_TO:"))
            if (raw.startsWith("RERUN:")) {
                val payload = raw.removePrefix("RERUN:")
                val separator = payload.indexOf(':')
                if (separator > 0) return RerunMessage(payload.substring(0, separator), payload.substring(separator + 1))
            }
            return NewSession
        }
    }
}

data class ScheduledTask(
    val id: String = UUID.randomUUID().toString(),
    val label: String,
    val timeOfDayHour: Int,
    val timeOfDayMinute: Int,
    val repeatMode: ScheduledRepeatMode,
    val customDays: Set<Int> = emptySet(),
    val prompt: String,
    val targetMode: ScheduledTargetMode = ScheduledTargetMode.NewSession,
    val modelId: String? = null,
    val modelBinding: String? = null,
    val enabled: Boolean = true,
    val createdAt: Long = System.currentTimeMillis(),
    val startDateMs: Long? = null,
    val endDateMs: Long? = null,
    val lastFiredAt: Long? = null,
    val lastResultPreview: String? = null,
    val lastResultSessionId: String? = null,
    val runHistory: List<ScheduledRun> = emptyList(),
) {
    fun nextTriggerMs(now: Long = System.currentTimeMillis()): Long? {
        if (!enabled) return null
        val lower = maxOf(now, startDateMs ?: now)
        val candidate = Calendar.getInstance().apply {
            timeInMillis = lower
            set(Calendar.HOUR_OF_DAY, timeOfDayHour)
            set(Calendar.MINUTE, timeOfDayMinute)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (candidate.timeInMillis < now || candidate.timeInMillis < lower) candidate.add(Calendar.DAY_OF_MONTH, 1)
        repeat(8) {
            val day = candidate.get(Calendar.DAY_OF_WEEK)
            val selected = when (repeatMode) {
                ScheduledRepeatMode.ONCE, ScheduledRepeatMode.DAILY -> true
                ScheduledRepeatMode.WEEKDAYS -> day in Calendar.MONDAY..Calendar.FRIDAY
                ScheduledRepeatMode.CUSTOM -> day in customDays
            }
            if (selected) {
                val upper = endDateMs?.let { end -> Calendar.getInstance().apply {
                    timeInMillis = end; set(Calendar.HOUR_OF_DAY, 23); set(Calendar.MINUTE, 59); set(Calendar.SECOND, 59); set(Calendar.MILLISECOND, 999)
                }.timeInMillis }
                return candidate.timeInMillis.takeIf { upper == null || it <= upper }
            }
            candidate.add(Calendar.DAY_OF_MONTH, 1)
        }
        return null
    }

    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("label", label).put("hour", timeOfDayHour).put("minute", timeOfDayMinute)
        .put("repeatMode", repeatMode.name).put("customDays", customDays.joinToString(","))
        .put("prompt", prompt).put("targetMode", targetMode.encode()).put("modelId", modelId).put("modelBinding", modelBinding)
        .put("enabled", enabled).put("createdAt", createdAt).put("startDateMs", startDateMs).put("endDateMs", endDateMs)
        .put("lastFiredAt", lastFiredAt).put("lastResultPreview", lastResultPreview).put("lastResultSessionId", lastResultSessionId)
        .apply { if (runHistory.isNotEmpty()) put("runHistory", JSONArray(runHistory.map { it.toJson() })) }

    companion object {
        const val MAX_RUN_HISTORY = 50
        fun fromJson(o: JSONObject): ScheduledTask = ScheduledTask(
            id = o.getString("id"), label = o.optString("label", ""), timeOfDayHour = o.optInt("hour", 9), timeOfDayMinute = o.optInt("minute", 0),
            repeatMode = runCatching { ScheduledRepeatMode.valueOf(o.optString("repeatMode")) }.getOrDefault(ScheduledRepeatMode.ONCE),
            customDays = o.optString("customDays", "").split(',').mapNotNull { it.trim().toIntOrNull() }.toSet(),
            prompt = o.optString("prompt", ""), targetMode = ScheduledTargetMode.decode(o.optString("targetMode")),
            modelId = o.optionalText("modelId"), modelBinding = o.optionalText("modelBinding"), enabled = o.optBoolean("enabled", true),
            createdAt = o.optLong("createdAt", System.currentTimeMillis()), startDateMs = o.optionalLong("startDateMs"), endDateMs = o.optionalLong("endDateMs"),
            lastFiredAt = o.optionalLong("lastFiredAt"), lastResultPreview = o.optionalText("lastResultPreview"), lastResultSessionId = o.optionalText("lastResultSessionId"),
            runHistory = o.optJSONArray("runHistory")?.let { rows -> (0 until rows.length()).mapNotNull { rows.optJSONObject(it)?.let(ScheduledRun::fromJson) } }.orEmpty(),
        )
    }
}
private fun JSONObject.optionalText(key: String): String? = optString(key, null)
private fun JSONObject.optionalLong(key: String): Long? = if (has(key)) optLong(key) else null
