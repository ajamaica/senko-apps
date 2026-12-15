package com.usesenko.app.offload

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent

/** Platform boundary for scheduling persisted alarm identities. */
internal interface AlarmBackend {
    fun exact(id: String, requestCode: Int, label: String, triggerAtMs: Long)
    fun daily(id: String, requestCode: Int, label: String, triggerAtMs: Long)
    fun cancel(id: String, requestCode: Int, label: String)
}

internal class AndroidAlarmBackend(private val context: Context) : AlarmBackend {
    private val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    init {
        com.usesenko.app.notification.NotificationChannels.ensure(
            com.usesenko.app.i18n.LocaleWrap.wrap(context),
            com.usesenko.app.notification.NotificationChannels.alarms,
        )
    }
    override fun exact(id: String, requestCode: Int, label: String, triggerAtMs: Long) {
        manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent(id, requestCode, label))
    }
    override fun daily(id: String, requestCode: Int, label: String, triggerAtMs: Long) {
        manager.setRepeating(AlarmManager.RTC_WAKEUP, triggerAtMs, AlarmManager.INTERVAL_DAY, pendingIntent(id, requestCode, label))
    }
    override fun cancel(id: String, requestCode: Int, label: String) {
        val pending = pendingIntent(id, requestCode, label)
        manager.cancel(pending)
        pending.cancel()
    }
    private fun pendingIntent(id: String, requestCode: Int, label: String): PendingIntent {
        val intent = Intent(context, AlarmReceiver::class.java).apply {
            putExtra(AlarmOffloadManager.EXTRA_ALARM_ID, id)
            putExtra(AlarmOffloadManager.EXTRA_ALARM_LABEL, label)
        }
        return PendingIntent.getBroadcast(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
}
