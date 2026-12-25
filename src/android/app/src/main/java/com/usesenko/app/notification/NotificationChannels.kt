package com.usesenko.app.notification

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import androidx.annotation.StringRes
import com.usesenko.app.R

/**
 * Single registry for every notification channel the app owns.
 *
 * Android freezes a channel's name/description at first creation unless the app
 * calls createNotificationChannel again; that call updates the text of an existing
 * channel without touching user-chosen importance/sound. Callers therefore always
 * go through [ensure], which refreshes stale text, and [refreshAll] is invoked
 * when the in-app language changes.
 */
object NotificationChannels {
    class Def(
        val id: String,
        @StringRes val nameRes: Int,
        @StringRes val descriptionRes: Int?,
        val importance: Int,
        val showBadge: Boolean = true,
        val vibration: Boolean = false,
    ) {
        /** Id this channel had before the Senko rename, if it was renamed. */
        val legacyId: String? = if (id.startsWith("senko_")) "minis_" + id.removePrefix("senko_") else null
    }

    val agentStatus = Def("agent_status", R.string.bg_service_channel_name, R.string.bg_service_channel_description, NotificationManager.IMPORTANCE_LOW, showBadge = false)
    val overlayNudge = Def("overlay_permission_nudge", R.string.bg_overlay_nudge_channel_name, R.string.bg_overlay_nudge_channel_description, NotificationManager.IMPORTANCE_DEFAULT)
    val taskCompleted = Def("senko_task_completed", R.string.notif_task_completed_channel_name, R.string.notif_task_completed_channel_description, NotificationManager.IMPORTANCE_DEFAULT)
    val configConfirm = Def("senko_config_confirm", R.string.notif_config_confirm_channel_name, R.string.notif_config_confirm_channel_description, NotificationManager.IMPORTANCE_DEFAULT)
    val scheduledTasks = Def("senko_scheduled_tasks", R.string.notif_scheduled_channel_name, R.string.notif_scheduled_channel_description, NotificationManager.IMPORTANCE_DEFAULT)
    val alarms = Def("senko_alarms", R.string.notif_alarm_channel_name, R.string.notif_alarm_channel_description, NotificationManager.IMPORTANCE_HIGH, vibration = true)
    val agentNotifications = Def("senko_agent_notifications", R.string.notif_agent_channel_name, null, NotificationManager.IMPORTANCE_DEFAULT)

    val suggestions = Def("senko_suggestions", R.string.channel_suggestions, R.string.channel_suggestions_desc, NotificationManager.IMPORTANCE_DEFAULT)
    val webhooks = Def("senko_webhooks", R.string.webhook_channel_name, R.string.webhook_channel_description, NotificationManager.IMPORTANCE_HIGH)

    val all: List<Def> = listOf(agentStatus, overlayNudge, taskCompleted, configConfirm, scheduledTasks, alarms, agentNotifications, suggestions, webhooks)

    /** Pure decision: (re)create when the channel is missing or its visible text is stale. */
    fun needsUpdate(
        exists: Boolean,
        existingName: CharSequence?,
        existingDescription: String?,
        name: String,
        description: String?,
    ): Boolean =
        !exists || existingName?.toString() != name || (existingDescription ?: "") != (description ?: "")

    /** Create the channel, or refresh its name/description in the current language. */
    fun ensure(base: Context, def: Def) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        // Service/receiver/application contexts do not carry the in-app language on API <= 32.
        val context = com.usesenko.app.i18n.LocaleWrap.wrap(base)
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        val name = context.getString(def.nameRes)
        val description = def.descriptionRes?.let { context.getString(it) }
        migrateLegacy(nm, def, name, description)
        val existing = nm.getNotificationChannel(def.id)
        if (!needsUpdate(existing != null, existing?.name, existing?.description, name, description)) return
        val channel = NotificationChannel(def.id, name, def.importance).apply {
            this.description = description
            setShowBadge(def.showBadge)
            if (def.vibration) enableVibration(true)
        }
        nm.createNotificationChannel(channel)
    }

    /**
     * Carry a channel created under its pre-rename id over to the new id with
     * the settings the user chose for it, then delete the old one. Apps may
     * set a new channel's initial importance, sound, vibration and lights, so
     * copying them at creation is what preserves the user's choices.
     */
    private fun migrateLegacy(nm: NotificationManager, def: Def, name: String, description: String?) {
        val legacyId = def.legacyId ?: return
        val old = nm.getNotificationChannel(legacyId) ?: return
        if (nm.getNotificationChannel(def.id) == null) {
            val channel = NotificationChannel(def.id, name, old.importance).apply {
                this.description = description
                setShowBadge(old.canShowBadge())
                setSound(old.sound, old.audioAttributes)
                enableVibration(old.shouldVibrate())
                old.vibrationPattern?.let { vibrationPattern = it }
                enableLights(old.shouldShowLights())
                lightColor = old.lightColor
                lockscreenVisibility = old.lockscreenVisibility
                old.group?.let { group = it }
            }
            nm.createNotificationChannel(channel)
        }
        nm.deleteNotificationChannel(legacyId)
    }

    /** Refresh every channel; call after the in-app language changes. */
    fun refreshAll(context: Context) {
        all.forEach { runCatching { ensure(context, it) } }
    }
}
