package com.usesenko.app.offload

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.notification.NotificationChannels

class ScheduledNotificationReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(EXTRA_ID) ?: "unknown"
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "Senko"
        val body = intent.getStringExtra(EXTRA_BODY).orEmpty()
        runCatching { ScheduledNotificationStore(context).remove(id) }
        NotificationChannels.ensure(context, NotificationChannels.agentNotifications)
        val code = id.hashCode() and Int.MAX_VALUE
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(contentIntentFor(context, code))
            .build()
        try { NotificationManagerCompat.from(context).notify(code, notification) } catch (_: SecurityException) { }
    }

    companion object {
        const val EXTRA_ID = "scheduled_notification_id"
        const val EXTRA_TITLE = "scheduled_notification_title"
        const val EXTRA_BODY = "scheduled_notification_body"
        const val CHANNEL_ID = "senko_agent_notifications"

        fun contentIntentFor(context: Context, notifId: Int): PendingIntent = PendingIntent.getActivity(
            context, notifId,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
