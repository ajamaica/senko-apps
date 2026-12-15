package com.usesenko.app.ui.chat.blocks.clock

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.abs

/** Display logic of the clock card, kept free of Compose so it is JVM-testable (iOS: ClockCardModel). */
object ClockCardModel {
    const val TITLE_DP = 28
    const val ROW_DP = 44

    fun cardHeightDp(block: ClockBlock): Int = (if (block.title != null) TITLE_DP else 0) + ROW_DP * block.places.size + 12

    /** Contract "Offset text": null for the same offset. */
    fun offsetText(minutes: Int): String? {
        if (minutes == 0) return null
        val a = abs(minutes)
        val parts = listOfNotNull(if (a >= 60) "${a / 60}h" else null, if (a % 60 != 0) "${a % 60}m" else null)
        return (if (minutes > 0) "+" else "-") + parts.joinToString(" ")
    }

    fun offsetMinutes(zone: ZoneId, device: ZoneId, now: Instant): Int =
        (zone.rules.getOffset(now).totalSeconds - device.rules.getOffset(now).totalSeconds) / 60

    /** Calendar date in [zone] minus the date in [device], at [now] (−1, 0 or +1). */
    fun dayDelta(zone: ZoneId, device: ZoneId, now: Instant): Int =
        ChronoUnit.DAYS.between(now.atZone(device).toLocalDate(), now.atZone(zone).toLocalDate()).toInt()

    fun timeText(zone: ZoneId, now: Instant, locale: Locale = Locale.getDefault()): String =
        DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).withZone(zone).format(now)
}
