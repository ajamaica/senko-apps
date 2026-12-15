package com.usesenko.app.ui.chat

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import java.util.Locale
import java.util.TimeZone

class ChatToolFormattingTest {
    private lateinit var zone: TimeZone
    private lateinit var locale: Locale

    @Before fun remember() {
        zone = TimeZone.getDefault()
        locale = Locale.getDefault()
        Locale.setDefault(Locale.US)
    }

    @After fun restore() {
        TimeZone.setDefault(zone)
        Locale.setDefault(locale)
    }

    @Test fun `duration boundaries`() {
        assertEquals("0.0s", formatToolDuration(0))
        assertEquals("0.4s", formatToolDuration(400))
        assertEquals("1.0s", formatToolDuration(999))
        assertEquals("1s", formatToolDuration(1_000))
        assertEquals("59s", formatToolDuration(59_499))
        assertEquals("1m 0s", formatToolDuration(60_000))
        assertEquals("2m 5s", formatToolDuration(125_000))
    }

    @Test fun `59_6 seconds rounds into the minutes form`() {
        assertEquals("1m 0s", formatToolDuration(59_600))
    }

    @Test fun `seconds round up inside the minutes form too`() {
        assertEquals("2m 0s", formatToolDuration(119_500))
    }

    @Test fun `a negative duration reads as zero and a huge one does not overflow`() {
        assertEquals("0.0s", formatToolDuration(-5))
        assertEquals("153722867280912m 55s", formatToolDuration(Long.MAX_VALUE - 1_000))
    }

    @Test fun `durations use the format locale`() {
        Locale.setDefault(Locale.Category.FORMAT, Locale.GERMANY)
        assertEquals("0,4s", formatToolDuration(400))
    }

    @Test fun `the step time follows a default time zone change`() {
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
        assertEquals("01:02:03", formatStepTimestamp(3_723_000))
        TimeZone.setDefault(TimeZone.getTimeZone("GMT+05:30"))
        assertEquals("06:32:03", formatStepTimestamp(3_723_000))
    }

    @Test fun `the step time keeps ASCII digits`() {
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
        Locale.setDefault(Locale.forLanguageTag("ar-EG-u-nu-arab"))
        assertEquals("13:45:09", formatStepTimestamp(49_509_000))
    }
}
