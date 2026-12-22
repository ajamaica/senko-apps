package com.usesenko.app.suggestions

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationManagerCompat

/**
 * A suggestion notification's actions. "Stop these" turns that kind off and clears what is queued for it;
 * "Not useful" keeps a follow-up's topic from ever being offered again.
 */
class SuggestionActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        when (intent.action) {
            ACTION_STOP -> {
                val kind = SuggestionKind.fromRaw(intent.getStringExtra(EXTRA_KIND)) ?: return
                SuggestionSettings(app).set(kind, false)
                SuggestionScheduler.cancel(app, kind)
            }
            // One still queued for the topic is stopped when its alarm fires (SuggestionScheduler.stillHolds).
            ACTION_NOT_USEFUL -> {
                val topic = intent.getStringExtra(EXTRA_TOPIC) ?: return
                synchronized(SuggestionSettings.lock) { SuggestionSettings(app).decline(topic) }
            }
            else -> return
        }
        if (intent.hasExtra(EXTRA_NOTIFICATION_ID)) {
            NotificationManagerCompat.from(app).cancel(intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0))
        }
    }

    companion object {
        const val ACTION_STOP = "com.usesenko.app.SUGGESTION_STOP"
        const val ACTION_NOT_USEFUL = "com.usesenko.app.SUGGESTION_NOT_USEFUL"
        const val EXTRA_KIND = "suggestion_kind"
        const val EXTRA_TOPIC = "suggestion_topic"
        const val EXTRA_NOTIFICATION_ID = "suggestion_notification_id"
    }
}
