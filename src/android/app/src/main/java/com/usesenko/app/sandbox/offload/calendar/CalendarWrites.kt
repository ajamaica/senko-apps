package com.usesenko.app.sandbox.offload

import android.content.ContentUris
import android.content.ContentValues
import android.provider.CalendarContract
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject
import java.util.TimeZone

internal class CalendarWrites(private val store: CalendarStore) {
    fun create(args: OffloadArgs): NativeOffloadResult {
        val parsed = CalendarCommand.parseCreate(args)
        if (parsed is CalendarCommand.CreateParse.Invalid) return calendarUsage(parsed.message)
        val spec = (parsed as CalendarCommand.CreateParse.Ok).spec
        val calendar = store.select(args) ?: return calendarError("calendar_no_account", NO_WRITABLE_CALENDAR)
        if (args.hasFlag("dry-run")) {
            val info = store.calendars().firstOrNull { it.id == calendar }
            return calendarJson(CalendarCommand.dryRunOutput(spec, calendar, info?.name, info?.color?.let(CalendarCommand::hexColor), args.hasFlag("block")))
        }
        val values = ContentValues().apply {
            put("calendar_id", calendar); put("title", spec.title); put("dtstart", spec.startMs); put("dtend", spec.endMs)
            put("eventTimezone", if (spec.allDay) "UTC" else TimeZone.getDefault().id)
            if (spec.allDay) put("allDay", 1)
            spec.notes?.let { put("description", it) }; spec.location?.let { put("eventLocation", it) }
        }
        return try {
            val uri = store.resolver.insert(CalendarContract.Events.CONTENT_URI, values)
                ?: return calendarError("insert_failed", "ContentResolver.insert returned null")
            val id = ContentUris.parseId(uri)
            val alarm = spec.alarmMinutes?.takeIf { it >= 0 }
            if (alarm != null) reminder(id, alarm)
            val (start, end) = CalendarCommand.createdTimes(spec)
            val result = JSONObject().put("id", id).put("title", spec.title).put("start", calendarTime(start))
                .put("end", calendarTime(end)).put("calendar_id", calendar)
            if (spec.allDay) result.put("all_day", true)
            spec.notes?.let { result.put("notes", it) }; alarm?.let { result.put("alarm_minutes_before", it) }
            calendarJson(result)
        } catch (failure: Throwable) { providerFailure(failure) }
    }

    fun update(args: OffloadArgs): NativeOffloadResult {
        val id = args.getLong("id") ?: return calendarUsage("android-calendar update: --id <event_id> is required")
        val values = ContentValues()
        args.get("title")?.let { values.put("title", it) }
        for ((argument, column) in listOf("start" to "dtstart", "end" to "dtend")) {
            args.get(argument)?.let { text ->
                val date = CalendarCommand.parseDate(text) ?: return calendarUsage("android-calendar update: invalid --$argument '$text'")
                values.put(column, date)
            }
        }
        args.get("notes", "description")?.let { values.put("description", it) }
        args.get("location")?.let { values.put("eventLocation", it) }
        if (args.get("calendar", "calendar-id") != null) {
            val calendar = store.select(args) ?: return calendarError("calendar_no_account", NO_WRITABLE_CALENDAR)
            values.put("calendar_id", calendar)
        }
        val alarm = args.getInt("alarm")
        if (values.size() == 0 && alarm == null) return calendarUsage("android-calendar update: nothing to update — supply at least one field flag")
        return try {
            val rows = if (values.size() > 0) store.resolver.update(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), values, null, null) else 0
            if (alarm != null && alarm >= 0) {
                runCatching { store.resolver.delete(CalendarContract.Reminders.CONTENT_URI, "event_id = ?", arrayOf(id.toString())) }
                reminder(id, alarm)
            }
            calendarJson(JSONObject().put("updated", rows > 0 || alarm != null).put("id", id).put("rows", rows).apply {
                if (alarm != null && alarm >= 0) put("alarm_minutes_before", alarm)
            })
        } catch (failure: Throwable) { providerFailure(failure) }
    }

    fun delete(args: OffloadArgs): NativeOffloadResult {
        val id = args.getLong("id") ?: return calendarUsage("android-calendar delete: --id <event_id> is required")
        return try {
            val rows = store.resolver.delete(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), null, null)
            if (rows == 0) NativeOffloadResult(1, JSONObject().put("error", "not_found").put("id", id)
                .put("message", "No event with id=$id (already deleted, or not visible to this app).").toString() + "\n")
            else calendarJson(JSONObject().put("deleted", true).put("id", id).put("rows", rows))
        } catch (failure: Throwable) { providerFailure(failure) }
    }

    private fun reminder(id: Long, minutes: Int) {
        runCatching { store.resolver.insert(CalendarContract.Reminders.CONTENT_URI, ContentValues().apply {
            put("event_id", id); put("minutes", minutes); put("method", CalendarContract.Reminders.METHOD_ALERT)
        }) }
    }

    private fun providerFailure(failure: Throwable) = if (failure is SecurityException)
        calendarError("provider_blocked", "WRITE_CALENDAR is granted but the calendar provider refused the query (likely an OEM privacy layer like MIUI 'Other Permissions'). Ask the user to open app info and allow calendar access there. Underlying: ${failure.message}", 77)
    else calendarError("provider_error", failure.message ?: failure.toString())
}
