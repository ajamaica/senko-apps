package com.usesenko.app.ui.chat.blocks.countdown

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** Display logic of the countdown card, kept free of Compose so it is JVM-testable (iOS: CountdownCardModel). */
object CountdownCardModel {
    /** 12 vertical padding + 24 header + 44 remaining + 18 target line, plus 18 for a note. */
    fun cardHeightDp(block: CountdownBlock): Int = 12 + 24 + 44 + 18 + (if (block.note != null) 18 else 0)

    /** Contract "Remaining time": null once finished (`ceil(ms / 1000) ≤ 0`). */
    fun remainingText(ms: Long): String? {
        if (ms <= 0) return null
        val s = (ms + 999) / 1000
        val d = s / 86_400
        val h = s % 86_400 / 3600
        val m = s % 3600 / 60
        val sec = s % 60
        fun pad(v: Long) = v.toString().padStart(2, '0')
        return when {
            s >= 86_400 -> "${d}d ${h}h ${m}m"
            s >= 3600 -> "${h}h ${pad(m)}m ${pad(sec)}s"
            s >= 60 -> "${m}m ${pad(sec)}s"
            else -> "${s}s"
        }
    }

    fun remainingText(block: CountdownBlock, now: Instant): String? = remainingText(block.target.toEpochMilli() - now.toEpochMilli())

    /** The target as a date (day targets) or a date and time. */
    fun targetText(block: CountdownBlock, locale: Locale = Locale.getDefault(), zone: ZoneId = ZoneId.systemDefault()): String =
        if (block.targetIsDay) {
            DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).withZone(zone).format(block.target)
        } else {
            DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).withLocale(locale).withZone(zone).format(block.target)
        }
}
