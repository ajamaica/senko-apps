package com.usesenko.app.offload

import android.app.ActivityOptions
import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle

/** The buttons on another app's notification, and pressing them for the user. */
internal object NotificationActions {
    data class Info(val title: String, val acceptsText: Boolean)

    /** Stable for a given notification, so a `list` index can be used later. */
    fun of(notification: Notification): List<Notification.Action> {
        val main = notification.actions.orEmpty().toList()
        if (main.any { info(it).acceptsText }) return main
        // Messaging apps often keep their reply action for watches only.
        return main + Notification.WearableExtender(notification).actions.filter { info(it).acceptsText }
    }

    fun info(action: Notification.Action) = Info(
        title = action.title?.toString().orEmpty(),
        acceptsText = action.remoteInputs.orEmpty().any { it.allowFreeFormInput } && canCarryText(action),
    )

    /** Android drops text filled into an immutable intent, so that reply would silently vanish. */
    private fun canCarryText(action: Notification.Action): Boolean {
        val intent = action.actionIntent ?: return false
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.S || !intent.isImmutable
    }

    /** [requested] if that action takes text, or with none requested the first that does. */
    fun replyIndex(actions: List<Info>, requested: Int?): Int? =
        if (requested != null) requested.takeIf { actions.getOrNull(it)?.acceptsText == true }
        else actions.indexOfFirst { it.acceptsText }.takeIf { it >= 0 }

    /** @throws PendingIntent.CanceledException if the app has withdrawn the action. */
    fun send(context: Context, action: Notification.Action, text: String?) {
        val fill = Intent()
        val inputs = action.remoteInputs.orEmpty().filter { it.allowFreeFormInput }
        if (text != null) {
            val results = Bundle().apply { inputs.forEach { putCharSequence(it.resultKey, text) } }
            RemoteInput.addResultsToIntent(inputs.toTypedArray(), fill, results)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                RemoteInput.setResultsSource(fill, RemoteInput.SOURCE_FREE_FORM_INPUT)
            }
        }
        // Without this, Android 14+ blocks actions that open an activity.
        val options = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            @Suppress("DEPRECATION")
            ActivityOptions.makeBasic()
                .setPendingIntentBackgroundActivityStartMode(ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
                .toBundle()
        } else null
        val intent = action.actionIntent ?: throw PendingIntent.CanceledException()
        intent.send(context, 0, fill, null, null, null, options)
    }
}
