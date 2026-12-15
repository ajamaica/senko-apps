package com.usesenko.app.scheduled

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.notification.NotificationChannels

class ScheduledTaskManager(private val context: Context) {
    private val tasks = ScheduledTaskStore(context)
    init { NotificationChannels.ensure(LocaleWrap.wrap(context), NotificationChannels.scheduledTasks) }

    fun store(): ScheduledTaskStore = tasks
    fun list(): List<ScheduledTask> = tasks.all()
    fun get(taskId: String): ScheduledTask? = tasks.get(taskId)

    fun create(task: ScheduledTask): ScheduledTask {
        tasks.upsert(task)
        schedule(task)
        return task
    }

    fun update(task: ScheduledTask): ScheduledTask {
        cancel(task.id)
        val saved = tasks.update(task.id) { latest ->
            task.copy(lastFiredAt = latest.lastFiredAt, lastResultPreview = latest.lastResultPreview,
                lastResultSessionId = latest.lastResultSessionId, runHistory = latest.runHistory)
        } ?: task.also(tasks::upsert)
        schedule(saved)
        return saved
    }

    fun setEnabled(taskId: String, enabled: Boolean) {
        val changed = tasks.update(taskId) { it.copy(enabled = enabled) } ?: return
        if (enabled) schedule(changed) else cancel(taskId)
    }

    fun delete(taskId: String) {
        cancel(taskId)
        tasks.delete(taskId)
    }

    fun rescheduleAll() { tasks.all().forEach(::schedule) }

    fun rescheduleNext(taskId: String) {
        val task = tasks.get(taskId) ?: return
        if (task.repeatMode == ScheduledRepeatMode.ONCE) tasks.update(taskId) { it.copy(enabled = false) }
        else schedule(task)
    }

    fun markFired(taskId: String, sessionId: String?, resultPreview: String?, ok: Boolean = true) {
        val now = System.currentTimeMillis()
        tasks.update(taskId) { task ->
            task.copy(lastFiredAt = now, lastResultSessionId = sessionId, lastResultPreview = resultPreview,
                runHistory = (listOf(ScheduledRun(now, sessionId, resultPreview, ok)) + task.runHistory).take(ScheduledTask.MAX_RUN_HISTORY))
        }
    }

    private fun pending(taskId: String): PendingIntent = PendingIntent.getBroadcast(
        context, taskId.hashCode() and Int.MAX_VALUE,
        Intent(context, ScheduledTaskAlarmReceiver::class.java).setAction(ACTION_FIRE).putExtra(EXTRA_TASK_ID, taskId),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun cancel(taskId: String) {
        val intent = pending(taskId)
        (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(intent)
        intent.cancel()
    }

    private fun schedule(task: ScheduledTask) {
        if (!task.enabled) return
        val at = task.nextTriggerMs() ?: return
        val intent = pending(task.id)
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        try {
            manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
        } catch (denied: SecurityException) {
            AppLogger.warning("ScheduledTaskManager", "Exact alarm denied for ${task.id}; trying inexact delivery: ${denied.message}")
            runCatching { manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent) }
                .onFailure { AppLogger.warning("ScheduledTaskManager", "Unable to schedule ${task.id}: ${it.message}") }
        }
    }

    companion object {
        const val ACTION_FIRE = "com.usesenko.app.scheduled.FIRE"
        const val EXTRA_TASK_ID = "task_id"
        const val CHANNEL_ID = "senko_scheduled_tasks"
    }
}
