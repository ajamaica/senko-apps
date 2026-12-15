package com.usesenko.app.suggestions

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationManagerCompat

/** The "Stop these" action on a suggestion notification: turns that kind off and clears what is queued for it. */
class SuggestionActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_STOP) return
        val kind = SuggestionKind.fromRaw(intent.getStringExtra(EXTRA_KIND)) ?: return
        val app = context.applicationContext
        SuggestionSettings(app).set(kind, false)
        SuggestionScheduler.cancel(app, kind)
        if (intent.hasExtra(EXTRA_NOTIFICATION_ID)) {
            NotificationManagerCompat.from(app).cancel(intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0))
        }
    }

    companion object {
        const val ACTION_STOP = "com.usesenko.app.SUGGESTION_STOP"
        const val EXTRA_KIND = "suggestion_kind"
        const val EXTRA_NOTIFICATION_ID = "suggestion_notification_id"
    }
}
