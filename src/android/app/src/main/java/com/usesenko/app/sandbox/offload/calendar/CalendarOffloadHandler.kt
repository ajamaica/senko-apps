package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class CalendarOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), CalendarCommand.BOOLEAN_FLAGS + OffloadOutput.OUTPUT_FLAGS)
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, CALENDAR_HELP)
        val result = try {
            OffloadGate.enforce("calendar", "android-calendar", args, request)?.let { return it }
            val command = args.positional.firstOrNull() ?: "list"
            if (command !in setOf("list", "calendars", "freebusy", "create", "update", "delete")) {
                return NativeOffloadResult(2, "android-calendar: unknown subcommand '$command'\n$CALENDAR_HELP")
            }
            val writing = command in setOf("create", "update", "delete") && !(command == "create" && args.hasFlag("dry-run"))
            CalendarAccess(context).require(writing, command != "delete")?.let { return it }
            val store = CalendarStore(context.contentResolver)
            when (command) {
                "calendars" -> calendarJson(JSONArray(store.calendars().map { it.json() }))
                "list" -> CalendarReads(store).list(args)
                "freebusy" -> CalendarReads(store).freebusy(args)
                "create" -> CalendarWrites(store).create(args)
                "update" -> CalendarWrites(store).update(args)
                else -> CalendarWrites(store).delete(args)
            }
        } catch (failure: Throwable) {
            calendarError("internal", failure.message ?: failure.toString())
        }
        return result.copy(output = OffloadOutput.formatBody(result.output.trimEnd('\n'), args) + "\n")
    }
}

internal fun calendarJson(value: Any): NativeOffloadResult = NativeOffloadResult(0, when(value) {
    is JSONObject -> value.toString(2)
    is JSONArray -> value.toString(2)
    else -> value.toString()
} + "\n")
internal fun calendarError(code: String, message: String, exit: Int = 1) =
    NativeOffloadResult(exit, JSONObject().put("error", code).put("message", message).toString() + "\n")
internal fun calendarUsage(message: String) = NativeOffloadResult(2, "$message\n")
internal fun calendarTime(ms: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).format(Date(ms))
internal const val NO_WRITABLE_CALENDAR = "No writable calendar found. Ask the user to add a Google, Exchange, or local calendar account, or pass --calendar <name> / --calendar-id <id>. Run `android-calendar calendars` to list available calendars."
internal const val NO_CALENDAR_PROVIDER = "Calendar provider failed or missing on this device."
