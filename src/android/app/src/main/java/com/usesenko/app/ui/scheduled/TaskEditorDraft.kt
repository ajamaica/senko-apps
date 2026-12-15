package com.usesenko.app.ui.scheduled

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.scheduled.ScheduledRepeatMode
import com.usesenko.app.scheduled.ScheduledTargetMode
import com.usesenko.app.scheduled.ScheduledTask
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset

/** A task a suggestion hands to the next new-task editor; it takes it once and the slot empties. */
internal object TaskEditorPrefill {
    @Volatile
    var pending: ScheduledTask? = null

    @Synchronized
    fun take(): ScheduledTask? = pending.also { pending = null }
}

internal enum class TaskTarget { NEW, FOLLOW_UP, RERUN }

/** UI-only incomplete selections stay outside the persisted task contract. */
internal class TaskEditorDraft(initial: ScheduledTask) {
    var task by mutableStateOf(initial)
    var target by mutableStateOf(when (initial.targetMode) {
        ScheduledTargetMode.NewSession -> TaskTarget.NEW
        is ScheduledTargetMode.AppendToSession -> TaskTarget.FOLLOW_UP
        is ScheduledTargetMode.RerunMessage -> TaskTarget.RERUN
    })
        private set
    var sessionId by mutableStateOf(initial.targetMode.sessionIdOrNull)
        private set
    var messageId by mutableStateOf((initial.targetMode as? ScheduledTargetMode.RerunMessage)?.messageId)
        private set
    var sessionTitle by mutableStateOf<String?>(null)
    var messageTitle by mutableStateOf<String?>(null)
    var modelTitle by mutableStateOf<String?>(null)
    val needsPrompt get() = target != TaskTarget.RERUN
    val ready get() = (!needsPrompt || task.prompt.isNotBlank()) && when (target) {
        TaskTarget.NEW -> true
        TaskTarget.FOLLOW_UP -> sessionId != null
        TaskTarget.RERUN -> sessionId != null && messageId != null
    }
    fun changeTarget(value: TaskTarget) {
        target = value
        if (value == TaskTarget.NEW) { sessionId = null; sessionTitle = null }
        if (value != TaskTarget.RERUN) { messageId = null; messageTitle = null }
    }
    fun chooseSession(id: String, title: String) {
        sessionId = id; sessionTitle = title; messageId = null; messageTitle = null
    }
    fun chooseMessage(id: String, title: String) { messageId = id; messageTitle = title }
    fun chooseModel(type: String?, id: String?, title: String?) {
        task = task.copy(modelBinding = if (type != null && id != null) binding(type, id) else null, modelId = null)
        modelTitle = title
    }
    fun submission(models: List<ScheduledTasksViewModel.ModelOption>): ScheduledTask {
        check(ready)
        val destination = when (target) {
            TaskTarget.NEW -> ScheduledTargetMode.NewSession
            TaskTarget.FOLLOW_UP -> ScheduledTargetMode.AppendToSession(requireNotNull(sessionId))
            TaskTarget.RERUN -> ScheduledTargetMode.RerunMessage(requireNotNull(sessionId), requireNotNull(messageId))
        }
        val binding = parsedBinding(task.modelBinding)
        return task.copy(label = task.label.trim(), prompt = task.prompt.trim(), targetMode = destination,
            customDays = if (task.repeatMode == ScheduledRepeatMode.CUSTOM) task.customDays else emptySet(),
            modelId = if (task.modelBinding == null) task.modelId else
                models.firstOrNull { binding?.first == "entry" && it.entryId == binding.second }?.modelId)
    }
    companion object {
        fun fresh(prefill: ScheduledTask? = null) = TaskEditorDraft(prefill ?: ScheduledTask(label = "", timeOfDayHour = 9, timeOfDayMinute = 0,
            repeatMode = ScheduledRepeatMode.DAILY, prompt = ""))
        fun binding(type: String, id: String): String = JSONObject().put("type", type).put(type + "Id", id).toString()
        fun parsedBinding(value: String?): Pair<String, String>? = runCatching {
            val json = JSONObject(value ?: return null)
            val type = json.getString("type")
            if (type !in listOf("entry", "group")) return null
            type to json.getString(type + "Id").takeIf { it.isNotEmpty() }.let { it ?: return null }
        }.getOrNull()
        fun pickerDate(local: Long, zone: ZoneId = ZoneId.systemDefault()): Long =
            Instant.ofEpochMilli(local).atZone(zone).toLocalDate().atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
        fun localDate(utc: Long, zone: ZoneId = ZoneId.systemDefault()): Long =
            Instant.ofEpochMilli(utc).atZone(ZoneOffset.UTC).toLocalDate().atStartOfDay(zone).toInstant().toEpochMilli()
    }
}
