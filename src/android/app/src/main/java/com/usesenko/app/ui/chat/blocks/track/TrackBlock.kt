package com.usesenko.app.ui.chat.blocks.track

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.parseLenientDate
import com.usesenko.app.ui.chat.blocks.parseLenientTime
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.util.Locale

enum class TrackKind(val wire: String) { PARCEL("parcel"), FLIGHT("flight") }

enum class TrackStatus(val wire: String) {
    SCHEDULED("scheduled"), IN_TRANSIT("in_transit"), OUT_FOR_DELIVERY("out_for_delivery"), DELIVERED("delivered"),
    DEPARTED("departed"), LANDED("landed"), DELAYED("delayed"), CANCELLED("cancelled"), EXCEPTION("exception"),
    UNKNOWN("unknown");

    companion object {
        fun from(s: String?): TrackStatus = entries.firstOrNull { it.wire == s } ?: UNKNOWN
    }
}

/** `eta`: a calendar day (`yyyy-MM-dd`, no zone) or an instant. */
sealed interface TrackTime {
    data class Day(val date: LocalDate) : TrackTime
    data class At(val instant: Instant) : TrackTime
}

data class TrackEvent(val time: Instant, val text: String, val place: String?)

/** Parsed ```track block (model-authored, untrusted). Contract and limits: src/shared/blocks/track/README.md. */
data class TrackBlock(
    val kind: TrackKind,
    val carrier: String?,
    val id: String,
    val status: TrackStatus,
    val eta: TrackTime?,
    val from: String?,
    val to: String?,
    /** Newest first. */
    val events: List<TrackEvent>,
    val sourceUrl: String?,
    val checkedAt: Instant,
) {
    /** What "Refresh" sends (same text on iOS). */
    val refreshPrompt: String
        get() = "Check the latest status of ${listOfNotNull(carrier, id).joinToString(" ")} and show it as a track card."

    /** `from → to`, or whichever side is known. */
    val route: String?
        get() = when {
            from != null && to != null -> "$from → $to"
            from != null -> from
            to != null -> "→ $to"
            else -> null
        }

    companion object {
        const val MAX_BYTES = 16384
        const val MAX_EVENTS = 30
        const val MAX_ID = 64
        const val MAX_CARRIER = 40
        const val MAX_PLACE = 80
        const val MAX_TEXT = 200
        const val MAX_URL = 2048

        private val INSTANT_SHAPE = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})")
        private val DAY_SHAPE = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}")

        fun parse(text: String): TrackBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val id = (o.opt("id") as? String)?.trimmedTruncated(MAX_ID) ?: return null
            val checkedAt = parseInstant(o.opt("checked_at") as? String) ?: return null
            // Order matters: drop non-objects, validate, sort newest first (stable), then cap.
            val events = o.optJSONArray("events").lenientList(Int.MAX_VALUE) { (it as? JSONObject)?.let(::event) }
                .sortedByDescending { it.time }
                .take(MAX_EVENTS)
            return TrackBlock(
                kind = TrackKind.entries.firstOrNull { it.wire == o.opt("kind") } ?: TrackKind.PARCEL,
                carrier = (o.opt("carrier") as? String)?.trimmedTruncated(MAX_CARRIER),
                id = id,
                status = TrackStatus.from(o.opt("status") as? String),
                eta = parseTime(o.opt("eta") as? String),
                from = (o.opt("from") as? String)?.trimmedTruncated(MAX_PLACE),
                to = (o.opt("to") as? String)?.trimmedTruncated(MAX_PLACE),
                events = events,
                sourceUrl = safeUrl(o.opt("source_url") as? String),
                checkedAt = checkedAt,
            )
        }

        private fun event(o: JSONObject): TrackEvent? {
            val time = parseInstant(o.opt("time") as? String) ?: return null
            val text = (o.opt("text") as? String)?.trimmedTruncated(MAX_TEXT) ?: return null
            return TrackEvent(time, text, (o.opt("place") as? String)?.trimmedTruncated(MAX_PLACE))
        }

        /** `yyyy-MM-ddTHH:mm:ss[.fraction](Z|±HH:MM)`: seconds and offset required, so no local-time resolution applies. */
        fun parseInstant(s: String?): Instant? {
            if (s == null || !INSTANT_SHAPE.matches(s)) return null
            return parseLenientTime(s, allowDateOnly = false)?.let(Instant::ofEpochMilli)
        }

        /** A real calendar day (`yyyy-MM-dd`, years 1000-9999) or an instant. */
        fun parseTime(s: String?): TrackTime? {
            if (s == null) return null
            if (DAY_SHAPE.matches(s)) return parseLenientDate(s)?.let { TrackTime.Day(it) }
            return parseInstant(s)?.let { TrackTime.At(it) }
        }

        private const val URL_PATH_CHARS = "-._~:/?#!$&'()*+,;=@%"

        private fun isAsciiAlnum(c: Char) = c in 'A'..'Z' || c in 'a'..'z' || c in '0'..'9'
        private fun isHex(c: Char) = c in '0'..'9' || c in 'a'..'f' || c in 'A'..'F'

        /**
         * The http/https URL rules of the track contract ("Source URL"), hand-written so both platforms agree;
         * returns the trimmed string as written, or null when any rule fails. Never uses java.net.URI/Uri.
         */
        fun safeUrl(s: String?): String? {
            val t = s?.trimmedTruncated(Int.MAX_VALUE) ?: return null
            if (t.length > MAX_URL || t.any { it.code !in 0x21..0x7E }) return null
            val lower = t.take(8).lowercase(Locale.ROOT)
            val rest = when {
                lower.startsWith("https://") -> t.substring(8)
                lower.startsWith("http://") -> t.substring(7)
                else -> return null
            }
            val authorityEnd = rest.indexOfFirst { it == '/' || it == '?' || it == '#' }.let { if (it < 0) rest.length else it }
            val authority = rest.substring(0, authorityEnd)
            val tail = rest.substring(authorityEnd)
            if ('@' in authority) return null
            var host = authority
            val colon = authority.indexOf(':')
            if (colon >= 0) {
                host = authority.substring(0, colon)
                val port = authority.substring(colon + 1)
                if (port.length !in 1..5 || port.any { it !in '0'..'9' } || port.toInt() > 65535) return null
            }
            if (host.isEmpty() || host.split('.').any { label -> label.isEmpty() || label.any { it != '-' && !isAsciiAlnum(it) } }) return null
            if (tail.any { !isAsciiAlnum(it) && it !in URL_PATH_CHARS } || tail.count { it == '#' } > 1) return null
            for ((i, c) in tail.withIndex()) {
                if (c == '%' && (i + 2 >= tail.length || !isHex(tail[i + 1]) || !isHex(tail[i + 2]))) return null
            }
            return t
        }

        /** Fixed card body height in dp, from the parsed block (never re-measured). The card adds its footer. */
        fun bodyHeightDp(block: TrackBlock): Int {
            var h = 12 + 40
            if (block.route != null) h += 20
            if (block.eta != null) h += 20
            if (block.events.isNotEmpty()) h += 38
            return h + 16
        }
    }
}
