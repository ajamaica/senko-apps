package com.usesenko.app.ui.chat.blocks.track

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** Colour role of the status chip (mapped to a concrete colour by the view). */
enum class TrackStatusRole { ACTIVE, POSITIVE, WARNING, NEGATIVE, NEUTRAL }

/** Display logic of the track card, kept free of Compose so it is JVM-testable (iOS: TrackCardModel). */
object TrackCardModel {
    fun role(status: TrackStatus): TrackStatusRole = when (status) {
        TrackStatus.DELIVERED, TrackStatus.LANDED -> TrackStatusRole.POSITIVE
        TrackStatus.DELAYED, TrackStatus.EXCEPTION -> TrackStatusRole.WARNING
        TrackStatus.CANCELLED -> TrackStatusRole.NEGATIVE
        TrackStatus.UNKNOWN -> TrackStatusRole.NEUTRAL
        TrackStatus.SCHEDULED, TrackStatus.IN_TRANSIT, TrackStatus.OUT_FOR_DELIVERY, TrackStatus.DEPARTED -> TrackStatusRole.ACTIVE
    }

    /** Date and time of an instant in [zone]. */
    fun instantText(instant: Instant, locale: Locale = Locale.getDefault(), zone: ZoneId = ZoneId.systemDefault()): String =
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).withLocale(locale).withZone(zone).format(instant)

    /** A day shows the date only, exactly the calendar day as written (no zone is ever applied); an instant shows date and time. */
    fun timeText(time: TrackTime, locale: Locale = Locale.getDefault(), zone: ZoneId = ZoneId.systemDefault()): String = when (time) {
        is TrackTime.Day -> DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).format(time.date)
        is TrackTime.At -> instantText(time.instant, locale, zone)
    }

    /** `place · date time`, or just the date and time. */
    fun eventSubtitle(event: TrackEvent, locale: Locale = Locale.getDefault(), zone: ZoneId = ZoneId.systemDefault()): String =
        listOfNotNull(event.place, instantText(event.time, locale, zone)).joinToString(" · ")

    /** Full-screen timeline: newest first (the parser's order), the first row marked latest. */
    fun timeline(block: TrackBlock): List<Pair<TrackEvent, Boolean>> = block.events.mapIndexed { i, e -> e to (i == 0) }
}
