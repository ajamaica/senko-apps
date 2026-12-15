package com.usesenko.app.ui.chat.blocks.agenda

import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.parseLenientTime
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Date values for the agenda and checklist blocks. Contract: src/shared/blocks/agenda/README.md ("Date value"). */
object CalendarBlockDates {
    private val ISO = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US)
    private val DAY = DateTimeFormatter.ofPattern("yyyy-MM-dd", Locale.US)

    /** `yyyy-MM-dd` (local midnight in [zone]) or a date-time with optional offset; null when invalid. */
    fun parse(s: String, zone: ZoneId = ZoneId.systemDefault()): Long? = parseLenientTime(s, zone, allowDateOnly = true)

    /** `2026-10-01T15:00:00-06:00` (`Z` for offset 0), in [zone]. */
    fun format(ms: Long, zone: ZoneId = ZoneId.systemDefault()): String = ISO.format(Instant.ofEpochMilli(ms).atZone(zone))

    /** `2026-10-01`, in [zone]. */
    fun day(ms: Long, zone: ZoneId = ZoneId.systemDefault()): String = DAY.format(Instant.ofEpochMilli(ms).atZone(zone))
}

/** `v` absent or a JSON number equal to 1 (`1` and `1.0`; booleans, strings and null are invalid). */
internal fun blockVersionIsV1(o: JSONObject): Boolean {
    if (!o.has("v")) return true
    val v = o.opt("v")
    return v is Number && v.toDouble() == 1.0
}

data class AgendaEvent(
    val id: String?,
    val title: String,
    val startMs: Long,
    val endMs: Long?,
    val allDay: Boolean,
    val location: String?,
    val calendar: String?,
    /** `#RRGGBB`, upper-case. */
    val color: String?,
) {
    /** Copy with text fields trimmed and cut to the contract limits and empty strings dropped. */
    fun truncated(): AgendaEvent = copy(
        id = id?.takeIf { it.isNotEmpty() },
        title = title.trimmedTruncated(AgendaBlock.MAX_TITLE) ?: "",
        location = location?.trimmedTruncated(AgendaBlock.MAX_LOCATION),
        calendar = calendar?.trimmedTruncated(AgendaBlock.MAX_CALENDAR),
        color = color?.let(AgendaBlock::normalizedColor),
    )
}

/** Parsed ```agenda fenced block. Contract and limits: src/shared/blocks/agenda/README.md. */
data class AgendaBlock(val title: String?, val events: List<AgendaEvent>, val draft: Boolean) {

    /** The JSON between the fences; this is what [MAX_BYTES] measures. */
    internal fun body(zone: ZoneId = ZoneId.systemDefault()): String {
        val o = JSONObject().put("v", 1).put("draft", draft).put("events", JSONArray(events.map { e ->
            JSONObject().put("title", e.title).put("start", CalendarBlockDates.format(e.startMs, zone)).put("all_day", e.allDay).also { j ->
                e.endMs?.let { j.put("end", CalendarBlockDates.format(it, zone)) }
                e.id?.let { j.put("id", it) }
                e.location?.let { j.put("location", it) }
                e.calendar?.let { j.put("calendar", it) }
                e.color?.let { j.put("color", it) }
            }
        }))
        title?.let { o.put("title", it) }
        return o.toString().replace("\\/", "/")
    }

    fun fencedMarkdown(zone: ZoneId = ZoneId.systemDefault()): String = "```agenda\n${body(zone)}\n```"

    companion object {
        const val LANGUAGE = "agenda"
        const val MAX_BYTES = 16384
        const val MAX_EVENTS = 50
        const val INLINE_EVENTS = 8
        const val MAX_TITLE = 120
        const val MAX_BLOCK_TITLE = 80
        const val MAX_LOCATION = 200
        const val MAX_CALENDAR = 60
        private const val HOUR_MS = 3_600_000L

        /** `#` + 6 ASCII hex digits (either case), upper-cased; null otherwise. No trimming. */
        fun normalizedColor(s: String): String? {
            if (s.length != 7 || s[0] != '#') return null
            val hex = s.substring(1).all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }
            return if (hex) s.uppercase(Locale.ROOT) else null
        }

        fun parse(text: String, zone: ZoneId = ZoneId.systemDefault()): AgendaBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val raw = o.opt("events") as? JSONArray ?: return null
            // Order matters: drop non-objects and invalid events first, then cap.
            val events = raw.lenientList(MAX_EVENTS) { (it as? JSONObject)?.let { e -> eventFrom(e, zone) } }
            val title = (o.opt("title") as? String)?.trimmedTruncated(MAX_BLOCK_TITLE)
            if (o.opt("draft") == true) {
                if (raw.length() != 1 || events.size != 1) return null
                return AgendaBlock(title, listOf(events[0].copy(id = null)), true)
            }
            if (raw.length() > 0 && events.isEmpty()) return null
            return AgendaBlock(title, events, false)
        }

        private fun eventFrom(e: JSONObject, zone: ZoneId): AgendaEvent? {
            val title = (e.opt("title") as? String)?.trimmedTruncated(MAX_TITLE) ?: return null
            val start = (e.opt("start") as? String)?.let { CalendarBlockDates.parse(it, zone) } ?: return null
            val end = (e.opt("end") as? String)?.let { CalendarBlockDates.parse(it, zone) }?.coerceAtLeast(start)
            return AgendaEvent(
                id = (e.opt("id") as? String)?.takeIf { it.isNotEmpty() },
                title = title,
                startMs = start,
                endMs = end,
                allDay = e.opt("all_day") as? Boolean ?: false,
                location = (e.opt("location") as? String)?.trimmedTruncated(MAX_LOCATION),
                calendar = (e.opt("calendar") as? String)?.trimmedTruncated(MAX_CALENDAR),
                color = (e.opt("color") as? String)?.let(::normalizedColor),
            )
        }

        /** Block for command output: caps events and text, drops trailing events until it fits. Null for an empty draft. */
        fun fitting(events: List<AgendaEvent>, title: String?, draft: Boolean, zone: ZoneId = ZoneId.systemDefault()): AgendaBlock? {
            var list = events
                .map { e -> e.truncated().let { if (draft) it.copy(id = null) else it } }
                .filter { it.title.isNotEmpty() }
                .take(if (draft) 1 else MAX_EVENTS)
            if (draft && list.isEmpty()) return null
            val capped = title?.trimmedTruncated(MAX_BLOCK_TITLE)
            fun make() = AgendaBlock(capped, list, draft)
            while (list.isNotEmpty() && make().body(zone).toByteArray(Charsets.UTF_8).size > MAX_BYTES) list = list.dropLast(1)
            if (list.isEmpty() && events.isNotEmpty()) return null
            return make()
        }

        /** `android-calendar create` argv built from the displayed event (`--key=value`, contract table). */
        fun createArgs(e: AgendaEvent, zone: ZoneId = ZoneId.systemDefault()): List<String> {
            val args = mutableListOf("create", "--title=${e.title}")
            if (e.allDay) {
                args += "--start=${CalendarBlockDates.day(e.startMs, zone)}"
                args += "--end=${CalendarBlockDates.day(maxOf(e.endMs ?: e.startMs, e.startMs), zone)}"
            } else {
                args += "--start=${CalendarBlockDates.format(e.startMs, zone)}"
                args += "--end=${CalendarBlockDates.format(e.endMs ?: (e.startMs + HOUR_MS), zone)}"
            }
            e.location?.let { args += "--location=$it" }
            e.calendar?.let { args += "--calendar=$it" }
            if (e.allDay) args += "--all-day"
            return args
        }

        /** New event id from `create` output: `id` (Android) or `data.id` (envelope); non-empty string or positive number. */
        fun createdEventId(output: String): String? {
            val o = try { JSONObject(output.trim()) } catch (_: Exception) { return null }
            val payload = o.optJSONObject("data") ?: o
            return when (val id = payload.opt("id")) {
                is String -> id.takeIf { it.isNotEmpty() }
                is Number -> id.toLong().takeIf { it > 0 }?.toString()
                else -> null
            }
        }
    }
}

data class AgendaLabels(val today: String, val tomorrow: String, val calendar: String, val newEvent: String, val allDay: String)

/** Display strings for agenda cards. Contract: src/shared/blocks/agenda/README.md ("Card"). */
object AgendaFormat {
    private fun localDay(ms: Long, zone: ZoneId): LocalDate = Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()

    fun heading(block: AgendaBlock, today: LocalDate, zone: ZoneId, labels: AgendaLabels, formatDay: (LocalDate) -> String): String {
        block.title?.let { return it }
        if (block.draft) return labels.newEvent
        if (block.events.isEmpty()) return labels.calendar
        val days = block.events.map { localDay(it.startMs, zone) }
        fun label(d: LocalDate) = when (d) {
            today -> labels.today
            today.plusDays(1) -> labels.tomorrow
            else -> formatDay(d)
        }
        val first = days.min()
        val last = days.max()
        return if (first == last) label(first) else "${label(first)} – ${label(last)}"
    }

    fun spansDays(block: AgendaBlock, zone: ZoneId): Boolean = block.events.map { localDay(it.startMs, zone) }.distinct().size > 1

    fun timeText(e: AgendaEvent, labels: AgendaLabels, formatTime: (Long) -> String, dayPrefix: String?): String {
        val end = e.endMs
        val core = when {
            e.allDay -> labels.allDay
            end != null && end > e.startMs -> "${formatTime(e.startMs)} – ${formatTime(end)}"
            else -> formatTime(e.startMs)
        }
        return if (dayPrefix != null) "$dayPrefix $core" else core
    }
}

/** Fixed card heights (dp), computed once from the parsed block. */
object AgendaLayout {
    const val HEADER_DP = 40
    const val ROW_DP = 48
    const val MORE_DP = 32
    const val BOTTOM_DP = 8
    const val DRAFT_INFO_DP = 72
    const val DRAFT_BUTTON_DP = 48
    const val STATUS_DP = 24
    const val DRAFT_DP = HEADER_DP + DRAFT_INFO_DP + DRAFT_BUTTON_DP + STATUS_DP + BOTTOM_DP

    fun cardHeightDp(block: AgendaBlock): Int {
        if (block.draft) return DRAFT_DP
        val rows = block.events.size.coerceIn(1, AgendaBlock.INLINE_EVENTS)
        val more = if (block.events.size > AgendaBlock.INLINE_EVENTS) MORE_DP else 0
        return HEADER_DP + ROW_DP * rows + more + BOTTOM_DP
    }
}
