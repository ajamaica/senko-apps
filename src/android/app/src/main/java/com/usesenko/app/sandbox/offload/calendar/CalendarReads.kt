package com.usesenko.app.sandbox.offload

import android.provider.CalendarContract
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

internal class CalendarReads(private val store: CalendarStore) {
    fun list(args: OffloadArgs): NativeOffloadResult {
        val now = System.currentTimeMillis()
        fun midnight() = Calendar.getInstance().apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }
        val days = args.getInt("days")
        val range = when {
            args.hasFlag("today") -> midnight().let { it.timeInMillis to it.apply { add(Calendar.DAY_OF_MONTH, 1) }.timeInMillis }
            days != null -> midnight().apply { add(Calendar.DAY_OF_MONTH, -(days.takeIf { it > 0 } ?: 7)) }.timeInMillis to now
            else -> {
                val start = args.get("start")?.let { CalendarCommand.parseDate(it) } ?: (now - DAY_MS).takeIf { args.get("start") == null }
                val end = args.get("end")?.let { CalendarCommand.parseDate(it) } ?: now.takeIf { args.get("end") == null }
                if (start == null || end == null) return calendarUsage("android-calendar list: invalid or missing date range. Use --today, --days N, or --start/--end (ISO 8601 or YYYY-MM-DD).")
                minOf(start, end) to maxOf(start, end)
            }
        }
        val records = try { store.events(range.first, range.second) } catch (failure: Throwable) { return providerFailure(failure) }
        val filter = args.get("calendar")
        val matching = records.filter { CalendarCommand.inRange(it.row, range.first, range.second) &&
            (filter == null || it.row.calendar.orEmpty().contains(filter, ignoreCase = true)) }
        val limit = args.getInt("limit", "max") ?: 50
        val selected = matching.take(limit.coerceAtLeast(0))
        if (selected.isEmpty() && store.calendars().isEmpty()) return NativeOffloadResult(0, JSONObject()
            .put("warning", "calendar_no_account")
            .put("message", "No calendar account is configured on this device. Ask the user to add a Google or Exchange account in system Settings → Accounts.")
            .put("events", JSONArray()).toString() + "\n")
        val output = JSONObject().put("count", selected.size).put("events", JSONArray(selected.map { it.json(args.hasFlag("block")) }))
            .put("range", JSONObject().put("start", calendarTime(range.first)).put("end", calendarTime(range.second)))
        if (matching.size > limit) output.put("total_available", matching.size)
            .put("_warning", "Results truncated by --limit. Returned $limit of ${matching.size} total records. Use a larger --limit to retrieve more data.")
        if (args.hasFlag("block")) output.put("agenda_block", CalendarCommand.agendaBlock(matching.take(limit).map { it.row }, false))
        return calendarJson(output)
    }

    fun freebusy(args: OffloadArgs): NativeOffloadResult {
        val startText = args.get("start") ?: return calendarUsage("android-calendar freebusy: --start is required")
        val endText = args.get("end") ?: return calendarUsage("android-calendar freebusy: --end is required")
        val start = CalendarCommand.parseDate(startText) ?: return calendarUsage("android-calendar: invalid --start '$startText'")
        val end = CalendarCommand.parseDate(endText) ?: return calendarUsage("android-calendar: invalid --end '$endText'")
        if (end <= start) return calendarUsage("android-calendar freebusy: --end must be after --start")
        val busy = JSONArray(); val free = JSONArray(); var availableFrom = start
        fun interval(from: Long, to: Long) = JSONObject().put("start", calendarTime(from)).put("end", calendarTime(to))
        try {
            val cursor = store.resolver.query(CalendarContract.Events.CONTENT_URI, arrayOf("title", "dtstart", "dtend", "allDay"),
                "dtstart < ? AND dtend > ?", arrayOf(end.toString(), start.toString()), "dtstart ASC") ?: error(NO_CALENDAR_PROVIDER)
            cursor.use {
                while (it.moveToNext()) {
                    if (it.getInt(3) == 1) continue
                    val from = it.getLong(1); val to = it.getLong(2)
                    busy.put(interval(from, to).put("title", it.getString(0).orEmpty()))
                    if (from > availableFrom) free.put(interval(availableFrom, from))
                    availableFrom = maxOf(availableFrom, to)
                }
            }
        } catch (failure: Throwable) { return providerFailure(failure) }
        if (availableFrom < end) free.put(interval(availableFrom, end))
        return calendarJson(JSONObject().put("busy", busy).put("free", free))
    }

    private fun providerFailure(failure: Throwable): NativeOffloadResult = if (failure is SecurityException)
        calendarError("provider_blocked", "READ_CALENDAR is granted but the calendar provider refused the query (likely an OEM privacy layer like MIUI 'Other Permissions'). Ask the user to open app info and allow calendar access there. Underlying: ${failure.message}", 77)
    else calendarError("provider_error", failure.message ?: failure.toString())
}
