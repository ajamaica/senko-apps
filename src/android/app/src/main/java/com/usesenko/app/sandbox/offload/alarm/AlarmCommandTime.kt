package com.usesenko.app.sandbox.offload

import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

internal object AlarmCommandTime {
    fun duration(raw: String): Int? {
        val value = raw.trim().lowercase(Locale.ROOT)
        value.toIntOrNull()?.let { return it }
        val factor = when (value.lastOrNull()) { 's' -> 1; 'm' -> 60; 'h' -> 3600; 'd' -> 86400; else -> return null }
        val seconds = value.dropLast(1).toIntOrNull()?.toLong()?.times(factor) ?: return null
        return seconds.takeIf { it in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong() }?.toInt()
    }

    fun parse(raw: String): Pair<Int, Int>? {
        val parts = raw.split(':')
        if (parts.size == 2) {
            val hour = parts[0].toIntOrNull(); val minute = parts[1].toIntOrNull()
            if (hour != null && minute != null && hour in 0..23 && minute in 0..59) return hour to minute
        }
        for (pattern in listOf("yyyy-MM-dd'T'HH:mm:ssXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm")) {
            val date = runCatching { SimpleDateFormat(pattern, Locale.US).parse(raw) }.getOrNull() ?: continue
            val calendar = Calendar.getInstance().apply { time = date }
            return calendar.get(Calendar.HOUR_OF_DAY) to calendar.get(Calendar.MINUTE)
        }
        return null
    }

    fun iso(millis: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).format(Date(millis))
    fun next(hour: Int, minute: Int): String {
        val now = System.currentTimeMillis()
        val date = Calendar.getInstance().apply {
            timeInMillis = now; set(Calendar.HOUR_OF_DAY, hour); set(Calendar.MINUTE, minute)
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            if (timeInMillis < now) add(Calendar.DAY_OF_YEAR, 1)
        }
        return iso(date.timeInMillis)
    }
}
