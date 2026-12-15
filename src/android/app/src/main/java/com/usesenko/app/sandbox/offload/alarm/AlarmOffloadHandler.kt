package com.usesenko.app.sandbox.offload

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.AlarmClock
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject
import java.util.Locale

class AlarmOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), OffloadOutput.OUTPUT_FLAGS)
        val command = args.positional.firstOrNull() ?: return NativeOffloadResult(2, ALARM_HELP)
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, ALARM_HELP)
        fun error(message: String) = NativeOffloadResult(2, "android-alarm: $message\n")
        fun success(action: String, data: JSONObject): NativeOffloadResult {
            val body = JSONObject().put("tool", "android-alarm").put("ok", true).put("action", action).put("data", data)
            return NativeOffloadResult(0, OffloadOutput.formatBody(body.toString(2), args) + "\n")
        }
        if (command in setOf("open", "list", "cancel")) {
            return try {
                context.startActivity(Intent(AlarmClock.ACTION_SHOW_ALARMS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                success("open", JSONObject().put("opened", true).put("hint", "System Clock launched. Tell the user to view, edit, or cancel alarms in the Clock app's Alarms tab (or Timers tab for timers). Senko cannot enumerate or cancel alarms programmatically — Android's Clock API is fire-and-forget."))
            } catch (_: ActivityNotFoundException) {
                failure(args, "no_clock_app", "No Clock app handles ACTION_SHOW_ALARMS. Install or re-enable a Clock app to manage alarms.")
            } catch (exception: Exception) { failure(args, "open_failed", exception.message.orEmpty()) }
        }
        val timer = command == "timer"
        if (!timer && command !in setOf("set", "schedule")) return error("unknown subcommand '$command'\n" + ALARM_HELP.trimEnd('\n'))
        val raw = args.get(if (timer) "duration" else "time") ?: args.positional.getOrNull(1)
            ?: return NativeOffloadResult(2, if (timer) "android-alarm timer: --duration <seconds|5m|1h> is required\n" else "android-alarm set: --time <HH:MM|ISO> is required\n")
        val label = args.get("label") ?: if (timer) "Timer" else "Alarm"
        val data = JSONObject().put("label", label).put("system_alarm", "ok").put("view_url", "senko://views/alarm")
        val intent = Intent(if (timer) AlarmClock.ACTION_SET_TIMER else AlarmClock.ACTION_SET_ALARM)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(AlarmClock.EXTRA_SKIP_UI, true).putExtra(AlarmClock.EXTRA_MESSAGE, label)
        if (timer) {
            val seconds = AlarmCommandTime.duration(raw) ?: return error("invalid duration '$raw' (use seconds or shorthand 30s, 5m, 1h, 2d)")
            if (seconds <= 0) return error("duration must be positive")
            intent.putExtra(AlarmClock.EXTRA_LENGTH, seconds)
            data.put("duration_seconds", seconds).put("fires_at", AlarmCommandTime.iso(System.currentTimeMillis() + seconds.toLong() * 1000))
                .put("hint", "Timer started in the system Clock app. Open the Clock app's Timer tab, or senko://views/alarm inside Senko, to view or stop.")
        } else {
            val time = AlarmCommandTime.parse(raw) ?: return error("invalid time '$raw' (expected HH:MM or ISO 8601)")
            val repeat = (args.get("repeat") ?: "ONCE").uppercase(Locale.ROOT)
            if (repeat !in setOf("ONCE", "DAILY", "WEEKDAYS")) return error("invalid --repeat '$repeat' (use ONCE, DAILY, WEEKDAYS)")
            intent.putExtra(AlarmClock.EXTRA_HOUR, time.first).putExtra(AlarmClock.EXTRA_MINUTES, time.second)
            if (repeat != "ONCE") intent.putIntegerArrayListExtra(AlarmClock.EXTRA_DAYS, ArrayList(if (repeat == "DAILY") (1..7).toList() else (2..6).toList()))
            data.put("hour", time.first).put("minute", time.second).put("repeat", repeat).put("time", AlarmCommandTime.next(time.first, time.second))
                .put("hint", "Alarm saved to the system Clock app. Open the Clock app, or senko://views/alarm inside Senko, to view or cancel.")
        }
        try { context.startActivity(intent) } catch (exception: Exception) {
            val message = when (exception) {
                is ActivityNotFoundException -> "No system Clock app handles ACTION_SET_${if (timer) "TIMER" else "ALARM"}. Install or re-enable a Clock app."
                is SecurityException -> "System Clock refused the ${if (timer) "timer —" else "alarm —"} SET_ALARM permission missing or revoked: ${exception.message}"
                else -> "System Clock dispatch failed: ${exception.message}"
            }
            return failure(args, "system_clock_unavailable", message, "Re-enable or install a Clock app (e.g. Google Clock) and grant the SET_ALARM permission.")
        }
        return success(if (timer) "timer" else "set", data)
    }

    private fun failure(args: OffloadArgs, code: String, message: String, hint: String? = null) = NativeOffloadResult(1,
        OffloadOutput.formatBody(JSONObject().put("error", code).put("message", message).apply { hint?.let { put("hint", it) } }.toString(), args) + "\n")
}
