package com.usesenko.app.suggestions

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

/** Buckets calendar instances (one row per occurrence, so recurring events count every time) into local days. */
object SuggestionEventCounts {
    /** One occurrence. All-day rows are UTC midnights with an exclusive end, as the calendar provider stores them. */
    data class Instance(val begin: Long, val end: Long, val allDay: Boolean)

    /**
     * Occurrences on each of the [days] local days after [today]. A timed one counts on the day it starts; an
     * all-day one on each date it covers. Same rule as the calendar tool's range check.
     */
    fun perDay(instances: List<Instance>, today: LocalDate, days: Int, zone: ZoneId): Map<LocalDate, Int> {
        val first = today.plusDays(1)
        val last = today.plusDays(days.toLong())
        val counts = (1..days).associateTo(mutableMapOf()) { today.plusDays(it.toLong()) to 0 }
        for (instance in instances) {
            if (instance.allDay) {
                val from = Instant.ofEpochMilli(instance.begin).atZone(ZoneOffset.UTC).toLocalDate()
                val lastMs = if (instance.end > instance.begin) instance.end - 1 else instance.begin
                val to = Instant.ofEpochMilli(lastMs).atZone(ZoneOffset.UTC).toLocalDate()
                var day = maxOf(from, first)
                val end = minOf(to, last)
                while (!day.isAfter(end)) {
                    counts[day] = (counts[day] ?: 0) + 1
                    day = day.plusDays(1)
                }
            } else {
                val day = Instant.ofEpochMilli(instance.begin).atZone(zone).toLocalDate()
                if (day in counts) counts[day] = counts.getValue(day) + 1
            }
        }
        return counts
    }
}
