package com.usesenko.app.suggestions

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

class SuggestionAlarmTimingTest {
    private val nine = LocalDateTime.of(2026, 11, 18, 21, 0).atZone(ZoneId.of("America/Mexico_City")).toInstant().toEpochMilli()
    private val minute = 60_000L

    @Test fun onTimeOrEarlyPosts() {
        assertFalse(SuggestionAlarmTiming.tooLate(nine, nine))
        assertFalse(SuggestionAlarmTiming.tooLate(nine, nine - minute))
    }

    @Test fun aFewMinutesPastNinePmStillPosts() {
        assertFalse(SuggestionAlarmTiming.tooLate(nine, nine + 7 * minute))
        assertFalse("exactly an hour", SuggestionAlarmTiming.tooLate(nine, nine + 60 * minute))
    }

    @Test fun moreThanAnHourLateIsSkipped() {
        assertTrue(SuggestionAlarmTiming.tooLate(nine, nine + 60 * minute + 1))
        assertTrue(SuggestionAlarmTiming.tooLate(nine, nine + 10 * 60 * minute))
    }

    @Test fun deliveryWindowFitsInsideTheLateLimit() {
        assertTrue(SuggestionAlarmTiming.WINDOW_MS < SuggestionAlarmTiming.LATE_LIMIT_MS)
        assertFalse(SuggestionAlarmTiming.tooLate(nine, nine + SuggestionAlarmTiming.WINDOW_MS))
    }
}
