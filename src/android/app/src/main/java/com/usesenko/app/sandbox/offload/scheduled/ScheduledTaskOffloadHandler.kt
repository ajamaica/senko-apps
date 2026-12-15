package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.scheduled.ScheduledAgentRunner
import com.usesenko.app.scheduled.ScheduledRepeatMode
import com.usesenko.app.scheduled.ScheduledTargetMode
import com.usesenko.app.scheduled.ScheduledTask
import com.usesenko.app.scheduled.ScheduledTaskManager
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

class ScheduledTaskOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult = try {
        val args = OffloadArgs(request.argv.drop(1), setOf("help", "h", "disabled"))
        if (args.hasFlag("help", "h")) NativeOffloadResult(0, SCHEDULED_TASK_HELP)
        else when (val action = args.positional.firstOrNull() ?: "list") {
            "list" -> {
                val tasks = ScheduledTaskManager(context).list()
                result(JSONObject().put("count", tasks.size).put("tasks", JSONArray(tasks.map(::describe))))
            }
            "create", "add" -> create(args)
            "delete", "remove", "enable", "disable", "run" -> operate(action, args)
            else -> NativeOffloadResult(2, "senko-scheduled: unknown subcommand '$action'\n$SCHEDULED_TASK_HELP")
        }
    } catch (invalid: IllegalArgumentException) {
        NativeOffloadResult(2, "senko-scheduled: ${invalid.message}\n")
    } catch (failure: Exception) {
        NativeOffloadResult(1, "senko-scheduled: ${failure.message}\n")
    }

    private fun create(args: OffloadArgs): NativeOffloadResult {
        val time = requireNotNull(args.get("time")) { "--time HH:MM required" }.split(':')
        require(time.size == 2) { "--time must be HH:MM" }
        val hour = requireNotNull(time[0].toIntOrNull()?.takeIf { it in 0..23 }) { "bad hour in --time" }
        val minute = requireNotNull(time[1].toIntOrNull()?.takeIf { it in 0..59 }) { "bad minute in --time" }
        val repeat = when ((args.get("repeat") ?: "once").lowercase()) {
            "once" -> ScheduledRepeatMode.ONCE
            "daily" -> ScheduledRepeatMode.DAILY
            "weekdays" -> ScheduledRepeatMode.WEEKDAYS
            "custom" -> ScheduledRepeatMode.CUSTOM
            else -> throw IllegalArgumentException("--repeat must be once|daily|weekdays|custom")
        }
        val target = when ((args.get("target") ?: "new").lowercase()) {
            "new" -> ScheduledTargetMode.NewSession
            "follow-up", "followup" -> ScheduledTargetMode.AppendToSession(requireNotNull(args.get("session")) { "--session required for follow-up target" })
            "rerun" -> ScheduledTargetMode.RerunMessage(
                requireNotNull(args.get("session")) { "--session required for rerun target" },
                requireNotNull(args.get("message")) { "--message required for rerun target" },
            )
            else -> throw IllegalArgumentException("--target must be new|follow-up|rerun")
        }
        val prompt = args.get("prompt").orEmpty()
        require(target is ScheduledTargetMode.RerunMessage || prompt.isNotBlank()) { "--prompt required (except for rerun target)" }
        val days = if (repeat == ScheduledRepeatMode.CUSTOM) requireNotNull(args.get("days")) { "--days required for custom repeat" }.split(',').mapNotNull { token ->
            listOf("sun", "mon", "tue", "wed", "thu", "fri", "sat").indexOf(token.trim().lowercase().take(3)).takeIf { it >= 0 }?.plus(1)
        }.toSet() else emptySet()
        val task = ScheduledTask(label = args.get("label").orEmpty(), timeOfDayHour = hour, timeOfDayMinute = minute,
            repeatMode = repeat, customDays = days, prompt = prompt, targetMode = target,
            modelId = args.get("model"), enabled = !args.hasFlag("disabled"),
            startDateMs = args.get("start")?.let(::date), endDateMs = args.get("end")?.let(::date))
        return result(JSONObject().put("created", describe(ScheduledTaskManager(context).create(task))))
    }

    private fun operate(action: String, args: OffloadArgs): NativeOffloadResult {
        val id = requireNotNull(args.get("id")) { "--id required" }
        val manager = ScheduledTaskManager(context)
        val task = manager.get(id) ?: return NativeOffloadResult(1, "senko-scheduled: no task with id=$id\n")
        return when (action) {
            "delete", "remove" -> { ScheduledTaskManager(context).delete(id); NativeOffloadResult(0, JSONObject().put("deleted", id).toString()) }
            "enable", "disable" -> {
                val enabled = action == "enable"
                ScheduledTaskManager(context).setEnabled(id, enabled)
                NativeOffloadResult(0, JSONObject().put("id", id).put("enabled", enabled).toString())
            }
            else -> {
                val session = runBlocking { ScheduledAgentRunner.run(context, task) }
                result(JSONObject().put("id", id).put("ran", session != null).put("sessionId", session), if (session == null) 1 else 0)
            }
        }
    }

    private fun describe(task: ScheduledTask): JSONObject = JSONObject()
        .put("id", task.id).put("label", task.label).put("time", "%02d:%02d".format(task.timeOfDayHour, task.timeOfDayMinute))
        .put("repeat", task.repeatMode.name.lowercase()).put("prompt", task.prompt).put("target", task.targetMode.encode())
        .put("enabled", task.enabled).put("model", task.modelId).put("nextTriggerMs", task.nextTriggerMs())
        .put("startDateMs", task.startDateMs).put("endDateMs", task.endDateMs)
        .put("lastFiredAt", task.lastFiredAt).put("lastResultPreview", task.lastResultPreview).put("lastResultSessionId", task.lastResultSessionId)
        .apply { if (task.customDays.isNotEmpty()) put("days", JSONArray(task.customDays.toList())) }

    private fun date(value: String): Long {
        val parts = value.split('-')
        require(parts.size == 3) { "--start/--end must be YYYY-MM-DD" }
        return Calendar.getInstance().apply {
            clear()
            set(parts[0].toInt(), parts[1].toInt() - 1, parts[2].toInt(), 0, 0, 0)
        }.timeInMillis
    }
    private fun result(value: JSONObject, code: Int = 0) = NativeOffloadResult(code, value.toString(2))
}
