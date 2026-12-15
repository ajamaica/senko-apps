package com.usesenko.app.sandbox.offload

import com.usesenko.app.ui.chat.blocks.agenda.AgendaBlock
import com.usesenko.app.ui.chat.blocks.agenda.AgendaEvent
import com.usesenko.app.ui.chat.blocks.agenda.CalendarBlockDates
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.Locale
import java.util.TimeZone

/**
 * Pure parts of android-calendar, shared with tests: `create` argument parsing (also used by
 * `--dry-run`) and the ```agenda block. Contract: src/shared/blocks/agenda/README.md.
 */
internal object CalendarCommand {
    val BOOLEAN_FLAGS = setOf("today", "all-day", "dry-run", "block")
    private const val HOUR_MS = 60 * 60 * 1000L

    /** One provider row. All-day rows are UTC midnights with an exclusive end. `color` is `#RRGGBB`. */
    data class EventRow(
        val id: Long?,
        val title: String,
        val startMs: Long,
        val endMs: Long,
        val allDay: Boolean,
        val location: String?,
        val calendar: String?,
        val color: String?,
    )

    /** Validated `create` arguments. All-day: UTC midnights, exclusive end (CalendarContract). */
    data class CreateSpec(
        val title: String,
        val startMs: Long,
        val endMs: Long,
        val allDay: Boolean,
        val notes: String?,
        val location: String?,
        val alarmMinutes: Int?,
    )

    sealed interface CreateParse {
        data class Ok(val spec: CreateSpec) : CreateParse
        data class Invalid(val message: String) : CreateParse
    }

    /**
     * Parses `create` arguments. `--dry-run` and `--all-day` are strict (blank title, unparseable
     * `--end` and `--end` before `--start` are errors); a plain timed create keeps its historical
     * leniency (bad `--end` falls back to start + 1h, a reversed end is passed through).
     */
    fun parseCreate(args: OffloadArgs, zone: ZoneId = ZoneId.systemDefault(), now: Long = System.currentTimeMillis()): CreateParse {
        val allDay = args.hasFlag("all-day")
        val strict = allDay || args.hasFlag("dry-run")
        val title = args.get("title")?.takeIf { !strict || it.isNotBlank() }
            ?: return CreateParse.Invalid("android-calendar create: --title is required")
        val startStr = args.get("start") ?: return CreateParse.Invalid("android-calendar create: --start is required")
        val startMs = parseDate(startStr, zone, now) ?: return CreateParse.Invalid("android-calendar: invalid --start '$startStr'")
        val endStr = args.get("end")
        val endMs = endStr?.let { parseDate(it, zone, now) }
        if (strict && endStr != null && endMs == null) return CreateParse.Invalid("android-calendar: invalid --end '$endStr'")
        // Notes: apple-calendar uses --notes; --description kept as alias.
        val notes = args.get("notes") ?: args.get("description")
        val location = args.get("location")
        val alarm = args.getInt("alarm")
        if (allDay) {
            // --start/--end name the first and last local day (inclusive).
            val first = Instant.ofEpochMilli(startMs).atZone(zone).toLocalDate()
            val last = endMs?.let { Instant.ofEpochMilli(it).atZone(zone).toLocalDate() } ?: first
            if (last.isBefore(first)) return CreateParse.Invalid("android-calendar create: --end must not be before --start")
            return CreateParse.Ok(CreateSpec(title, utcMidnight(first), utcMidnight(last.plusDays(1)), true, notes, location, alarm))
        }
        val end = endMs ?: (startMs + HOUR_MS)
        if (strict && end < startMs) return CreateParse.Invalid("android-calendar create: --end must not be before --start")
        return CreateParse.Ok(CreateSpec(title, startMs, end, false, notes, location, alarm))
    }

    /** UTC midnight of [day], as CalendarContract requires for all-day DTSTART/DTEND. */
    internal fun utcMidnight(day: LocalDate): Long = day.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

    /**
     * Why a draft card cannot be offered for [spec], or null. The card's Add rebuilds the create
     * arguments from its displayed fields only, so notes and an alarm would be silently dropped.
     */
    fun draftBlockOmissionReason(spec: CreateSpec): String? =
        if (spec.notes != null || spec.alarmMinutes != null) {
            "agenda_block omitted: the card can only add simple events (no --alarm or --notes)."
        } else null

    /** Relative offsets (apple-calendar parity: "-7d", "-2h", "+30m") or ISO 8601 / `yyyy-MM-dd` in [zone]. */
    /** A time from [s], or null; a time outside the years 1 to 9999 is no calendar date and is refused as well. */
    fun parseDate(s: String, zone: ZoneId = ZoneId.systemDefault(), now: Long = System.currentTimeMillis()): Long? =
        readTime(s, zone, now)?.takeIf { it in CALENDAR_YEARS }

    /** 0001-01-01T00:00Z to 9999-12-31T23:59:59.999Z, in epoch milliseconds. */
    private val CALENDAR_YEARS = -62_135_596_800_000L..253_402_300_799_999L

    private fun readTime(s: String, zone: ZoneId, now: Long): Long? {
        val relative = Regex("([+-]?)([0-9]+)([dhm])").matchEntire(s.trim())
        if (relative != null) {
            val (sign, count, unit) = relative.destructured
            val unitMs = when (unit) {
                "d" -> 24 * HOUR_MS
                "h" -> HOUR_MS
                else -> HOUR_MS / 60
            }
            // A count or a result outside 64 bits is no date (the command then calls it invalid), never a wrapped one.
            return try {
                val offset = Math.multiplyExact(count.toLongOrNull() ?: return null, unitMs)
                if (sign == "-") Math.subtractExact(now, offset) else Math.addExact(now, offset)
            } catch (_: ArithmeticException) {
                null
            }
        }
        val formats = listOf(
            "yyyy-MM-dd'T'HH:mm:ssXXX",
            "yyyy-MM-dd'T'HH:mm:ss'Z'",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd",
        )
        for (f in formats) {
            try {
                val sdf = SimpleDateFormat(f, Locale.US).apply {
                    timeZone = if (f.endsWith("'Z'")) TimeZone.getTimeZone("UTC") else TimeZone.getTimeZone(zone)
                }
                return sdf.parse(s)?.time
            } catch (_: Throwable) {
            }
        }
        return null
    }

    /**
     * Whether [row] belongs in the local range [[startMs], [endMs]]. Timed rows compare their start
     * instant. All-day rows are UTC-midnight dates, so they match when any of their days (first to
     * last, UTC calendar dates) falls on a local day of the range; the range end counts as
     * exclusive for them (a `--today` range ends at the next local midnight).
     */
    fun inRange(row: EventRow, startMs: Long, endMs: Long, zone: ZoneId = ZoneId.systemDefault()): Boolean {
        if (!row.allDay) return row.startMs in startMs..endMs
        val first = Instant.ofEpochMilli(row.startMs).atZone(ZoneOffset.UTC).toLocalDate()
        val lastMs = if (row.endMs > row.startMs) row.endMs - 1 else row.startMs
        val last = Instant.ofEpochMilli(lastMs).atZone(ZoneOffset.UTC).toLocalDate()
        val rangeFirst = Instant.ofEpochMilli(startMs).atZone(zone).toLocalDate()
        val rangeLast = Instant.ofEpochMilli(if (endMs > startMs) endMs - 1 else endMs).atZone(zone).toLocalDate()
        return !first.isAfter(rangeLast) && !last.isBefore(rangeFirst)
    }

    /** Real-create output times: all-day events report local midnights of the first and last day. */
    fun createdTimes(spec: CreateSpec, zone: ZoneId = ZoneId.systemDefault()): Pair<Long, Long> {
        if (!spec.allDay) return spec.startMs to spec.endMs
        val e = toAgendaEvent(EventRow(null, spec.title, spec.startMs, spec.endMs, true, null, null, null), zone, draft = true)
        return e.startMs to (e.endMs ?: e.startMs)
    }

    fun hexColor(argb: Int): String = String.format(Locale.US, "#%06X", argb and 0xFFFFFF)

    /** Block event for a provider row: all-day rows become local midnights of the first and last day. */
    fun toAgendaEvent(row: EventRow, zone: ZoneId, draft: Boolean): AgendaEvent {
        var start = row.startMs
        var end: Long? = row.endMs.takeIf { it >= row.startMs }
        if (row.allDay) {
            val first = Instant.ofEpochMilli(row.startMs).atZone(ZoneOffset.UTC).toLocalDate()
            val lastMs = if (row.endMs > row.startMs) row.endMs - 1 else row.startMs
            val last = Instant.ofEpochMilli(lastMs).atZone(ZoneOffset.UTC).toLocalDate()
            start = first.atStartOfDay(zone).toInstant().toEpochMilli()
            end = last.atStartOfDay(zone).toInstant().toEpochMilli()
        }
        return AgendaEvent(
            id = if (draft) null else row.id?.toString(),
            title = row.title,
            startMs = start,
            endMs = end,
            allDay = row.allDay,
            location = row.location?.takeIf { it.isNotBlank() },
            calendar = row.calendar?.takeIf { it.isNotBlank() },
            color = row.color,
        )
    }

    /** Fenced ```agenda block for `list --block` / `create --dry-run --block`, or "" for an empty draft. */
    fun agendaBlock(rows: List<EventRow>, draft: Boolean, zone: ZoneId = ZoneId.systemDefault()): String =
        AgendaBlock.fitting(rows.filter { it.title.isNotBlank() }.map { toAgendaEvent(it, zone, draft) }, null, draft, zone)
            ?.fencedMarkdown(zone) ?: ""

    /**
     * `create --dry-run` output: the validated event (all-day as first/last day) and, with `--block`,
     * a draft card, or a `_warning` when the card could not faithfully add the event.
     */
    fun dryRunOutput(
        spec: CreateSpec,
        calendarId: Long,
        calendarName: String?,
        colorHex: String?,
        block: Boolean,
        zone: ZoneId = ZoneId.systemDefault(),
    ): JSONObject {
        val row = EventRow(null, spec.title, spec.startMs, spec.endMs, spec.allDay, spec.location, calendarName, colorHex)
        val event = toAgendaEvent(row, zone, draft = true)
        val fmt: (Long) -> String = if (spec.allDay) { ms -> CalendarBlockDates.day(ms, zone) } else { ms -> CalendarBlockDates.format(ms, zone) }
        val data = JSONObject()
            .put("dry_run", true)
            .put("title", spec.title)
            .put("start", fmt(event.startMs))
            .put("end", fmt(event.endMs ?: event.startMs))
            .put("all_day", spec.allDay)
            .put("calendar_id", calendarId)
            .put("calendar", calendarName ?: "")
        spec.location?.let { data.put("location", it) }
        if (block) {
            val reason = draftBlockOmissionReason(spec)
            if (reason != null) data.put("_warning", reason) else data.put("agenda_block", agendaBlock(listOf(row), draft = true, zone = zone))
        }
        return data
    }
}
