package com.usesenko.app.sandbox.offload

import android.content.ContentResolver
import android.provider.CalendarContract
import org.json.JSONObject

internal class CalendarStore(val resolver: ContentResolver) {
    data class CalendarInfo(val id: Long, val name: String, val account: String, val type: String, val access: Int, val primary: Boolean, val color: Int?) {
        fun json() = JSONObject().put("id", id).put("display_name", name).put("account_name", account)
            .put("account_type", type).put("access_level", access).put("is_primary", primary)
    }

    fun calendars(): List<CalendarInfo> = runCatching {
        val found = mutableListOf<CalendarInfo>()
        resolver.query(CalendarContract.Calendars.CONTENT_URI,
            arrayOf("_id", "calendar_displayName", "account_name", "account_type", "calendar_access_level", "isPrimary", "calendar_color"),
            "calendar_access_level >= ?", arrayOf("500"), null)?.use { cursor ->
            while (cursor.moveToNext()) found += CalendarInfo(cursor.getLong(0), cursor.getString(1).orEmpty(), cursor.getString(2).orEmpty(),
                cursor.getString(3).orEmpty(), cursor.getInt(4), cursor.getInt(5) == 1, if (cursor.isNull(6)) null else cursor.getInt(6))
        }
        found
    }.getOrDefault(emptyList())

    fun select(args: OffloadArgs): Long? {
        args.getLong("calendar-id")?.let { return it }
        args.get("calendar")?.let { requested ->
            calendars().firstOrNull { it.name.contains(requested, ignoreCase = true) }?.let { return it.id.takeIf { id -> id > 0 } }
        }
        val options = calendars()
        // A Google calendar first, then the primary one, then one the user owns.
        return options.maxByOrNull {
            (if (it.type == "com.google") 100 else 0) + (if (it.primary) 50 else 0) +
                (if (it.access >= CalendarContract.Calendars.CAL_ACCESS_OWNER) 10 else 0)
        }?.id?.takeIf { it > 0 }
    }

    data class Event(val row: CalendarCommand.EventRow, val notes: String, val calendarId: Long) {
        fun json(includeColor: Boolean) = JSONObject().put("id", row.id).put("title", row.title).put("start", calendarTime(row.startMs))
            .put("end", calendarTime(row.endMs)).put("start_ms", row.startMs).put("end_ms", row.endMs)
            .put("location", row.location.orEmpty()).put("notes", notes).put("description", notes)
            .put("all_day", row.allDay).put("calendar_id", calendarId).put("calendar", row.calendar.orEmpty())
            .apply { if (includeColor && row.color != null) put("calendar_color", row.color) }
    }

    fun events(start: Long, end: Long): List<Event> {
        val events = mutableListOf<Event>()
        val columns = arrayOf("_id", "title", "dtstart", "dtend", "eventLocation", "description", "allDay", "calendar_id", "calendar_displayName", "calendar_color")
        val cursor = resolver.query(CalendarContract.Events.CONTENT_URI, columns, "dtstart >= ? AND dtstart <= ?",
            arrayOf((start - DAY_MS).toString(), (end + DAY_MS).toString()), "dtstart ASC") ?: error(NO_CALENDAR_PROVIDER)
        cursor.use {
            while (it.moveToNext()) {
                val row = CalendarCommand.EventRow(it.getLong(0), it.getString(1).orEmpty(), it.getLong(2), it.getLong(3), it.getInt(6) == 1,
                    it.getString(4).orEmpty(), it.getString(8).orEmpty(), if (it.isNull(9)) null else CalendarCommand.hexColor(it.getInt(9)))
                events += Event(row, it.getString(5).orEmpty(), it.getLong(7))
            }
        }
        return events
    }
}
internal const val DAY_MS = 86_400_000L
