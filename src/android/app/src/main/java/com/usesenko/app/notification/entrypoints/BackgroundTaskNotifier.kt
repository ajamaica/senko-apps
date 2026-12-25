package com.usesenko.app.notification

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.usesenko.app.R
import com.usesenko.app.data.repository.BackgroundSettingsRepository
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.suggestions.SessionSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

class BackgroundTaskNotifier(
    private val context: Context,
    private val chatRepository: ChatRepository,
    private val backgroundSettings: BackgroundSettingsRepository,
    private val isAppForeground: () -> Boolean,
) {
    companion object {
        const val CHANNEL_ID = "senko_task_completed"

        /**
         * The chat title a notification may show; null for the default one. A webhook's chat is titled from a
         * message that holds what an outside service posted, so it stays off the lock screen. Only webhooks start
         * automation chats on Android.
         */
        internal fun shownTitle(title: String?, source: String?): String? =
            title?.takeIf { it.isNotBlank() && source != SessionSource.AUTOMATION }
    }
    private val work = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    init { NotificationChannels.ensure(context, NotificationChannels.taskCompleted) }

    fun notifyTaskCompleted(sessionId: String, isError: Boolean = false) {
        if (isAppForeground() || !backgroundSettings.taskNotificationsEnabled.value) return
        work.launch {
            try {
                val strings = LocaleWrap.wrap(context)
                val session = chatRepository.getSession(sessionId)
                val name = shownTitle(session?.title, session?.source)
                    ?: strings.getString(R.string.notif_task_completed_default_title)
                val manager = NotificationManagerCompat.from(context)
                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU && !manager.areNotificationsEnabled()) return@launch
                val id = sessionId.hashCode()
                val target = Intent(Intent.ACTION_VIEW, Uri.parse("senko://session/$sessionId"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                val tap = PendingIntent.getActivity(context, id, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                val body = strings.getString(if (isError) R.string.notif_task_failed_body else R.string.notif_task_completed_body)
                val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                    .setSmallIcon(R.mipmap.ic_launcher)
                    .setContentTitle(if (isError) "❌ $name" else name)
                    .setContentText(body)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                    .setAutoCancel(true)
                    .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                    .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                    .setContentIntent(tap)
                    .build()
                manager.notify(id, notification)
            } catch (error: SecurityException) {
                AppLogger.warning("BackgroundTaskNotifier", "Task notification failed: ${error.message}")
            } catch (error: Exception) {
                AppLogger.warning("BackgroundTaskNotifier", "Task notification failed: ${error.message}")
            }
        }
    }

    fun cancelAllCompletedNotifications() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.activeNotifications.filter { it.notification.channelId == CHANNEL_ID }.forEach {
                manager.cancel(it.tag, it.id)
            }
        } catch (error: Exception) {
            AppLogger.warning("BackgroundTaskNotifier", "Task notification cleanup failed: ${error.message}")
        }
    }
}
