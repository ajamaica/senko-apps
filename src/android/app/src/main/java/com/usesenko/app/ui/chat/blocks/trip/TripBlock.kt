package com.usesenko.app.ui.chat.blocks.trip

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.contact.ContactBlock
import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.parseLenientDate
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate

enum class TripKind(val wire: String) {
    FLIGHT("flight"), TRAIN("train"), BUS("bus"), CAR("car"), HOTEL("hotel"), FOOD("food"), ACTIVITY("activity"), EVENT("event"), NOTE("note")
}

data class TripItem(
    val kind: TripKind,
    val time: String?,
    val end: String?,
    val title: String,
    val detail: String?,
    val address: String?,
    val url: String?,
) {
    /** Directions (contact contract, Android column), or null without an address. */
    val mapsUrl: String? get() = address?.let { "geo:0,0?q=${ContactBlock.percentEncode(it)}" }

    /** `time–end`, `time`, or null. */
    val timeRange: String? get() = when {
        time != null && end != null -> "$time–$end"
        else -> time
    }
}

data class TripDay(val date: LocalDate, val label: String?, val items: List<TripItem>)

/** Parsed ```trip block (model-authored, untrusted). Contract and limits: src/shared/blocks/trip/README.md. */
data class TripBlock(val title: String?, val days: List<TripDay>) {
    val itemCount: Int get() = days.sumOf { it.items.size }

    companion object {
        const val LANGUAGE = "trip"
        const val MAX_BYTES = 16384
        const val MAX_DAYS = 14
        const val MAX_ITEMS = 15
        private val HHMM = Regex("([01][0-9]|2[0-3]):[0-5][0-9]")

        fun parse(text: String): TripBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val raw = o.opt("days") as? JSONArray ?: return null
            // Order matters: drop invalid days (bad date, no valid item), then cap.
            val days = raw.lenientList(Int.MAX_VALUE) { (it as? JSONObject)?.let(::day) }.take(MAX_DAYS)
            if (days.isEmpty()) return null
            return TripBlock((o.opt("title") as? String)?.trimmedTruncated(80), days)
        }

        private fun day(o: JSONObject): TripDay? {
            val date = (o.opt("date") as? String)?.let(::parseLenientDate) ?: return null
            val items = o.optJSONArray("items").lenientList(MAX_ITEMS) { (it as? JSONObject)?.let(::item) }
            if (items.isEmpty()) return null
            return TripDay(date, (o.opt("label") as? String)?.trimmedTruncated(40), items)
        }

        private fun item(o: JSONObject): TripItem? {
            val title = (o.opt("title") as? String)?.trimmedTruncated(80) ?: return null
            return TripItem(
                kind = TripKind.entries.firstOrNull { it != TripKind.NOTE && it.wire == o.opt("kind") } ?: TripKind.NOTE,
                time = (o.opt("time") as? String)?.takeIf { HHMM.matches(it) },
                end = (o.opt("end") as? String)?.takeIf { HHMM.matches(it) },
                title = title,
                detail = (o.opt("detail") as? String)?.trimmedTruncated(120),
                address = (o.opt("address") as? String)?.trimmedTruncated(200),
                url = TrackBlock.safeUrl(o.opt("url") as? String),
            )
        }
    }
}
