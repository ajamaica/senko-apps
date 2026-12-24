package com.usesenko.app.webhooks.push

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.notification.NotificationChannels
import com.usesenko.app.webhooks.WebhookBackend
import com.usesenko.app.webhooks.WebhookOpenedStore
import com.usesenko.app.webhooks.WebhookTaskStore

/** Turns an event push into the notification that opens it. */
object WebhookNotifier {
    data class Push(val webhookId: String, val eventId: String, val title: String)

    private const val NOTIFICATION_ID = 1
    private const val MAX_TITLE = 80
    private val spaces = Regex("[\\s\\p{Z}]+")

    /** Null unless the message is a webhook event with ids of the server's shape. */
    fun parse(data: Map<String, String>): Push? {
        if (data["kind"] != "webhook") return null
        val webhookId = data["webhook_id"]?.takeIf(WebhookBackend::isId) ?: return null
        val eventId = data["event_id"]?.takeIf(WebhookBackend::isId) ?: return null
        return Push(webhookId, eventId, data["title"].orEmpty())
    }

    /**
     * False once signed out, or once this device's registration was dropped: the push is then for an account that
     * is no longer here.
     */
    internal fun accepts(account: String?, pushToken: String?): Boolean = account != null && pushToken != null

    fun link(push: Push): Uri = Uri.parse(linkText(push))

    internal fun linkText(push: Push) = "senko://action/webhook?hook=${push.webhookId}&event=${push.eventId}"

    /** The local task's name, or else the pushed title as one short line. */
    internal fun title(localName: String?, pushed: String): String =
        localName?.takeIf { it.isNotBlank() }
            ?: pushed.replace(spaces, " ").trim().take(MAX_TITLE).dropLastWhile { it.isHighSurrogate() }

    fun post(context: Context, push: Push) {
        // Recorded first, so the link can be claimed even if the process dies before notifying.
        WebhookOpenedStore(context).delivered(push.eventId, push.webhookId, System.currentTimeMillis())
        try {
            val manager = NotificationManagerCompat.from(context)
            if (!manager.areNotificationsEnabled()) return
            NotificationChannels.ensure(context, NotificationChannels.webhooks)
            val strings = LocaleWrap.wrap(context)
            val body = strings.getString(R.string.webhook_new_event)
            val target = Intent(Intent.ACTION_VIEW, link(push)).setPackage(context.packageName)
            val open = PendingIntent.getActivity(
                context, push.webhookId.hashCode(), target,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val name = title(WebhookTaskStore(context).byWebhook(push.webhookId)?.name, push.title)
            val notification = NotificationCompat.Builder(context, NotificationChannels.webhooks.id)
                .setSmallIcon(R.drawable.senko_mark)
                .setContentTitle(name.ifEmpty { body })
                .setContentText(body)
                .setContentIntent(open)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .build()
            // Tagged by webhook: a newer event replaces the one still showing.
            manager.notify(push.webhookId, NOTIFICATION_ID, notification)
        } catch (error: Exception) {
            AppLogger.warning("WebhookNotifier", "Event notification failed: ${error.javaClass.simpleName}")
        }
    }
}
