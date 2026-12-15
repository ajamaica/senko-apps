package com.usesenko.app.offload

import java.util.Calendar

internal fun nextAlarmTime(now: Long, hour: Int, minute: Int, weekdays: Boolean): Long {
    val date = Calendar.getInstance().apply {
        timeInMillis = now
        set(Calendar.HOUR_OF_DAY, hour); set(Calendar.MINUTE, minute)
        set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        if (timeInMillis <= now) add(Calendar.DAY_OF_YEAR, 1)
        while (weekdays && get(Calendar.DAY_OF_WEEK) in setOf(Calendar.SATURDAY, Calendar.SUNDAY)) add(Calendar.DAY_OF_YEAR, 1)
    }
    return date.timeInMillis
}
