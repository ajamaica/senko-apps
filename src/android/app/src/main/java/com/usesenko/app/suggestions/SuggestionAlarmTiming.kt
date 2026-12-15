package com.usesenko.app.suggestions

/** Whether a suggestion alarm that went off still posts. */
object SuggestionAlarmTiming {
    /**
     * Delivery window handed to `AlarmManager.setWindow`: the system must deliver the alarm within this long after
     * [SuggestionScheduler] asked for it. An inexact `setAndAllowWhileIdle` alarm got a one-hour window on API 34 and
     * was delivered at 21:00:00 for a 20:00 suggestion, which the late check below then dropped.
     */
    const val WINDOW_MS = 15 * 60_000L

    /**
     * How late an alarm may go off and still post. Delivery is normally within [WINDOW_MS] (15 minutes); this
     * 60-minute limit is deliberately larger so it only catches what the window cannot promise: doze holding the alarm
     * for hours, or a clock jump.
     */
    const val LATE_LIMIT_MS = 60 * 60_000L

    /**
     * True when the alarm went off more than an hour after the suggestion's [fireAt]: it posts nothing and records
     * nothing. A few minutes late is fine, even past 21:00 for a 21:00 suggestion.
     */
    fun tooLate(fireAt: Long, now: Long): Boolean = now - fireAt > LATE_LIMIT_MS
}
