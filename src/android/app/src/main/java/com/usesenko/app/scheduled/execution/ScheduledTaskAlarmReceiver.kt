package com.usesenko.app.scheduled

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.usesenko.app.logging.AppLogger
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout

/** Starts a task within the broadcast deadline; long-running work belongs to the runner. */
class ScheduledTaskAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ScheduledTaskManager.ACTION_FIRE) return
        val id = intent.getStringExtra(ScheduledTaskManager.EXTRA_TASK_ID) ?: return
        val lease = goAsync()
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            try {
                withTimeout(8_000) {
                    val manager = ScheduledTaskManager(context)
                    val task = manager.get(id)
                    if (task != null && task.enabled) {
                        manager.rescheduleNext(id)
                        ScheduledAgentRunner.run(context, task, waitForCompletion = false)
                    }
                }
            } catch (failure: Exception) {
                AppLogger.error("ScheduledTaskAlarmReceiver", "Task delivery failed: ${failure.message}")
            } finally {
                lease.finish()
            }
        }
    }
}
