package com.usesenko.app.notification

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.config.confirm.PendingConfigChange
import com.usesenko.app.data.repository.BackgroundSettingsRepository
import com.usesenko.app.i18n.LocaleWrap

class ConfigConfirmNotifier(
    private val context: Context,
    private val backgroundSettings: BackgroundSettingsRepository,
    private val isAppForeground: () -> Boolean,
) {
    companion object { const val CHANNEL_ID = "senko_config_confirm" }
    init { NotificationChannels.ensure(context, NotificationChannels.configConfirm) }

    fun notifyIfBackgrounded(change: PendingConfigChange): Boolean {
        if (isAppForeground() || !backgroundSettings.taskNotificationsEnabled.value) return false
        val manager = NotificationManagerCompat.from(context)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU && !manager.areNotificationsEnabled()) return false
        val strings = LocaleWrap.wrap(context)
        val caption = change.caption?.trim()?.takeIf(String::isNotEmpty)
        val body = caption ?: if (change.items.size > 1) {
            strings.getString(R.string.notif_config_confirm_body_multi, change.items.size)
        } else strings.getString(R.string.notif_config_confirm_body_single)
        val id = change.id.hashCode()
        val target = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val tap = PendingIntent.getActivity(context, id, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(strings.getString(R.string.notif_config_confirm_title))
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
            .setContentIntent(tap)
            .build()
        return try {
            manager.notify("config-confirm", id, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    fun cancel(changeId: String) {
        NotificationManagerCompat.from(context).cancel("config-confirm", changeId.hashCode())
    }
}
