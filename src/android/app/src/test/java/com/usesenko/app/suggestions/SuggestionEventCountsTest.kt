package com.usesenko.app.suggestions

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset

class SuggestionEventCountsTest {
    private val zone = ZoneId.of("America/Mexico_City")
    private val today = LocalDate.of(2026, 11, 18)

    private fun local(day: Int, hour: Int, minute: Int = 0): Long =
        LocalDateTime.of(2026, 11, day, hour, minute).atZone(zone).toInstant().toEpochMilli()

    private fun utcMidnight(day: Int): Long = LocalDate.of(2026, 11, day).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

    private val december10 = LocalDate.of(2026, 12, 10).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

    private fun timed(day: Int, hour: Int, minute: Int = 0) =
        SuggestionEventCounts.Instance(local(day, hour, minute), local(day, hour, minute) + 3_600_000L, false)

    @Test fun everyOccurrenceOfARecurringEventCounts() {
        // A daily stand-up expands to one instance per day.
        val standUps = (19..25).map { timed(it, 9) }
        val counts = SuggestionEventCounts.perDay(standUps + timed(19, 15), today, 14, zone)
        assertEquals(2, counts[LocalDate.of(2026, 11, 19)])
        for (d in 20..25) assertEquals(1, counts[LocalDate.of(2026, 11, d)])
        assertEquals(0, counts[LocalDate.of(2026, 11, 26)])
    }

    @Test fun timedEventCountsOnItsLocalStartDay() {
        // 23:30 local on the 19th is already the 20th in UTC.
        val counts = SuggestionEventCounts.perDay(listOf(timed(19, 23, 30)), today, 14, zone)
        assertEquals(1, counts[LocalDate.of(2026, 11, 19)])
        assertEquals(0, counts[LocalDate.of(2026, 11, 20)])
    }

    @Test fun allDayEventCountsOnEachDateItCovers() {
        val twoDays = SuggestionEventCounts.Instance(utcMidnight(20), utcMidnight(22), true)
        val counts = SuggestionEventCounts.perDay(listOf(twoDays), today, 14, zone)
        assertEquals(0, counts[LocalDate.of(2026, 11, 19)])
        assertEquals(1, counts[LocalDate.of(2026, 11, 20)])
        assertEquals(1, counts[LocalDate.of(2026, 11, 21)])
        assertEquals(0, counts[LocalDate.of(2026, 11, 22)])
    }

    @Test fun onlyTheDaysAfterTodayWithinTheSpanAreCounted() {
        val counts = SuggestionEventCounts.perDay(
            listOf(timed(18, 12), SuggestionEventCounts.Instance(utcMidnight(1), december10, true)), today, 14, zone)
        assertEquals((1..14).map { today.plusDays(it.toLong()) }.toSet(), counts.keys)
        assertEquals(List(14) { 1 }, (1..14).map { counts[today.plusDays(it.toLong())] })
    }
}
