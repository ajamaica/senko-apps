package com.usesenko.app.suggestions

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.notification.NotificationChannels
import org.json.JSONObject

/** Fires when a planned suggestion is due: posts the notification and records the delivery. */
class SuggestionAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != SuggestionScheduler.ACTION_FIRE) return
        val suggestion = runCatching {
            PlannedSuggestion.fromJson(JSONObject(intent.getStringExtra(SuggestionScheduler.EXTRA_SUGGESTION).orEmpty()))
        }.getOrNull() ?: return
        val app = context.applicationContext
        val localized = LocaleWrap.wrap(app)
        val settings = SuggestionSettings(app)
        synchronized(SuggestionSettings.lock) {
            // The alarm is spent whether or not anything is shown.
            settings.planned = settings.planned.filterNot { it.kind == suggestion.kind && it.fireAt == suggestion.fireAt }
            // Held back by doze for over an hour: likely outside the delivery window now, so it is dropped.
            if (SuggestionAlarmTiming.tooLate(suggestion.fireAt, System.currentTimeMillis())) return
            if (!settings.enabled || !settings.isOn(suggestion.kind)) return
            val manager = NotificationManagerCompat.from(app)
            if (!manager.areNotificationsEnabled()) return
            if (!SuggestionScheduler.stillHolds(app, suggestion)) return
            val (title, body) = SuggestionCopy.content(localized, suggestion) ?: return

            NotificationChannels.ensure(app, NotificationChannels.suggestions)
            val id = SuggestionScheduler.requestCode(suggestion)
            val open = PendingIntent.getActivity(
                app, id,
                Intent(Intent.ACTION_VIEW, Uri.parse(SuggestionLink.uri(suggestion))).setPackage(app.packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val stop = PendingIntent.getBroadcast(
                app, id,
                Intent(app, SuggestionActionReceiver::class.java).setAction(SuggestionActionReceiver.ACTION_STOP)
                    .putExtra(SuggestionActionReceiver.EXTRA_KIND, suggestion.kind.raw)
                    .putExtra(SuggestionActionReceiver.EXTRA_NOTIFICATION_ID, id),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = NotificationCompat.Builder(app, NotificationChannels.suggestions.id)
                .setSmallIcon(R.drawable.senko_mark)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(open)
            if (suggestion.kind == SuggestionKind.FOLLOW_UP) {
                val notUseful = PendingIntent.getBroadcast(
                    app, id,
                    Intent(app, SuggestionActionReceiver::class.java).setAction(SuggestionActionReceiver.ACTION_NOT_USEFUL)
                        .putExtra(SuggestionActionReceiver.EXTRA_TOPIC, suggestion.taskId)
                        .putExtra(SuggestionActionReceiver.EXTRA_NOTIFICATION_ID, id),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                // The words come from a chat: a lock screen that hides private content says only that there is one.
                val hidden = NotificationCompat.Builder(app, NotificationChannels.suggestions.id)
                    .setSmallIcon(R.drawable.senko_mark)
                    .setContentTitle(localized.getString(R.string.suggestion_hidden_title))
                    .build()
                builder.setStyle(NotificationCompat.BigTextStyle().bigText(body))
                    .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                    .setPublicVersion(hidden)
                    .addAction(android.R.drawable.ic_menu_close_clear_cancel, localized.getString(R.string.suggestion_action_not_useful), notUseful)
            }
            val notification = builder
                .addAction(android.R.drawable.ic_lock_silent_mode, localized.getString(R.string.suggestion_action_stop), stop)
                .build()
            try {
                manager.notify(id, notification)
            } catch (e: SecurityException) {
                AppLogger.warning("SuggestionAlarmReceiver", "Cannot post suggestion: ${e.message}")
                return
            }
            // Only what was shown counts toward the planner's limits.
            val key = SuggestionHistory.deliveryKey(suggestion.kind, suggestion.taskId, suggestion.sessionId)
            val history = settings.history
            if (history.deliveries.none { it.kind == suggestion.kind && it.fireAt == suggestion.fireAt }) {
                settings.history = history.copy(
                    deliveries = history.deliveries + SuggestionHistory.Delivery(suggestion.kind, suggestion.fireAt, key))
            }
        }
    }
}
