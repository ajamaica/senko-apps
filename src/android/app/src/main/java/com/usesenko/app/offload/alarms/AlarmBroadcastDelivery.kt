package com.usesenko.app.offload

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.scheduled.ScheduledTaskManager
import com.usesenko.app.wait.WaitScheduler

/** Restores persisted schedules at boot and presents delivered alarm notifications. */
class AlarmReceiver : BroadcastReceiver() {
    companion object {
        // Stable notification identity for deliveries without a persisted alarm ID.
        private const val FALLBACK_NOTIFICATION_ID = 1862642762
        private const val NOTIFICATION_GROUP = "senko_alarm_group"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            recover("alarms") { AlarmOffloadManager(context).rescheduleAll() }
            recover("scheduled tasks") { ScheduledTaskManager(context).rescheduleAll() }
            recover("waits") { WaitScheduler.rescheduleAll(context) }
            recover("suggestions") { com.usesenko.app.suggestions.SuggestionScheduler.rescheduleAll(context) }
            return
        }

        val alarmId = intent.getStringExtra(AlarmOffloadManager.EXTRA_ALARM_ID)
        val localized = LocaleWrap.wrap(context)
        val label = intent.getStringExtra(AlarmOffloadManager.EXTRA_ALARM_LABEL)
            ?: localized.getString(R.string.alarm_default_label)
        if (alarmId != null) {
            recover("delivered alarm") { AlarmOffloadManager(context).onAlarmFired(alarmId) }
        }

        val notificationId = alarmId?.let { it.hashCode() and Int.MAX_VALUE }
            ?: FALLBACK_NOTIFICATION_ID
        val launcher = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val contentIntent = launcher?.let {
            PendingIntent.getActivity(
                context, notificationId, it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val notification = NotificationCompat.Builder(context, AlarmOffloadManager.CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(localized.getString(R.string.alarm_notification_title))
            .setContentText(label)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(Notification.CATEGORY_ALARM)
            .setAutoCancel(true)
            .setGroup(NOTIFICATION_GROUP)
            .setDefaults(Notification.DEFAULT_ALL)
            .also { builder -> if (contentIntent != null) builder.setContentIntent(contentIntent) }
            .build()
        try {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(notificationId, notification)
        } catch (denied: SecurityException) {
            AppLogger.warning("AlarmReceiver", "Alarm notification permission denied: ${denied.message}")
        }
    }

    private inline fun recover(kind: String, action: () -> Unit) {
        // Recovery of one schedule family must not prevent the other deliveries.
        runCatching(action).onFailure {
            AppLogger.warning("AlarmReceiver", "Unable to recover $kind: ${it.message}")
        }
    }
}
