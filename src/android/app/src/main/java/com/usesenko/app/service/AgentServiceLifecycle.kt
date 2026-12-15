package com.usesenko.app.service

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.os.Bundle
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import androidx.core.app.NotificationCompat
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.notification.NotificationChannels
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch
import java.util.Locale

/** Android lifetime owner for the process-wide agent activity signals. */
class AgentForegroundService : Service() {
    companion object {
        private const val STATUS_ID = 9001
        private const val NUDGE_ID = 9002
        private const val STOP_ACTION = "com.usesenko.app.STOP_AGENT_SERVICE"
        private val requests = ForegroundStartGate()
        @Volatile private var current: AgentForegroundService? = null

        fun startService(context: Context, sessionCount: Int, toolStatus: String) {
            val intent = Intent(context, AgentForegroundService::class.java)
                .putExtra("session_count", sessionCount)
                .putExtra("tool_status", toolStatus)
            requests.start {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            }
        }

        @Suppress("UNUSED_PARAMETER")
        fun stopService(context: Context) {
            requests.stop { current?.stopSelf() }
        }
    }

    private val lifetime = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var notifications: NotificationManager? = null
    private var cpu: PowerManager.WakeLock? = null
    private var indicator: ToolOverlayController? = null
    private var retired = false
    private var promoted = false
    private var dismissedRun: Long? = null
    private var nudgeSent = false
    private val tracker get() = SessionActivityTracker
    private val app get() = application as? SenkoApp
    private val text get() = LocaleWrap.wrap(this)

    override fun onCreate() {
        super.onCreate()
        current = this
        notifications = getSystemService(NotificationManager::class.java)
        NotificationChannels.ensure(this, NotificationChannels.agentStatus)
        NotificationChannels.ensure(this, NotificationChannels.overlayNudge)
        cpu = getSystemService(PowerManager::class.java)?.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK, "senko:inference"
        )?.also { it.setReferenceCounted(false); it.acquire() }
        indicator = ToolOverlayController(this).also { overlay ->
            overlay.onDismissByUser = {
                dismissedRun = tracker.currentRunStartedAtMs.value
                overlay.hide()
                tracker.dismissOverlay()
            }
        }
        lifetime.launch {
            // The first emission also renders a service created before its first start command.
            tracker.runProgress.collect { publishStatus(sessionCount(), tracker.currentToolStatus.value) }
        }
        val settings = app?.backgroundSettingsRepository
        val signals = mutableListOf<Flow<*>>(
            tracker.activeSessions.map { it.isNotEmpty() }.distinctUntilChanged(), tracker.currentToolStatus, tracker.currentToolName,
            tracker.currentToolTitle, tracker.isToolRunning, tracker.lastToolOutcome,
            tracker.lastToolName, tracker.lastToolTitle, tracker.lastToolStatus,
            tracker.lastReplyExcerpt, tracker.currentSessionId, tracker.cameraSuppressActive,
            tracker.lastTaskFinishedAtMs, tracker.currentRunStartedAtMs
        )
        app?.isAppForegroundFlow?.let(signals::add)
        settings?.backgroundOverlayEnabled?.let(signals::add)
        settings?.dynamicIslandEnabled?.let(signals::add)
        lifetime.launch {
            merge(*signals.map { flow -> flow.map { Unit } }.toTypedArray()).collect {
                if (!retired) updateIndicator(refreshLiveStatus = true)
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (retired) return START_NOT_STICKY
        val stop = intent?.action == STOP_ACTION
        try {
            // Even a stop delivered as the first command must satisfy Android's FGS deadline.
            if (!stop || !promoted) {
                val count = intent?.getIntExtra("session_count", sessionCount()) ?: sessionCount()
                val status = intent?.getStringExtra("tool_status") ?: tracker.currentToolStatus.value
                val notification = statusNotification(count, status)
                if (Build.VERSION.SDK_INT >= 34) {
                    startForeground(STATUS_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                } else startForeground(STATUS_ID, notification)
                promoted = true
            }
        } catch (failure: RuntimeException) {
            requests.foregrounded { stopSelf() }
            releaseResources()
            stopSelf()
            throw failure
        }
        requests.foregrounded { stopSelf() }
        if (stop) {
            tracker.cancelAllActiveStreams()
            requests.stop { stopSelf() }
            return START_NOT_STICKY
        }
        updateIndicator()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        tracker.clearPresence()
        if (tracker.activeSessions.value.isEmpty()) stopService(this)
        super.onTaskRemoved(rootIntent)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        indicator?.onConfigurationChanged()
    }

    override fun onDestroy() {
        releaseResources()
        if (current === this) current = null
        super.onDestroy()
    }

    private fun releaseResources() {
        if (retired) return
        retired = true
        lifetime.cancel()
        indicator?.onDismissByUser = null
        runCatching { indicator?.hide() }
        runCatching { cpu?.let { if (it.isHeld) it.release() } }
        cpu = null
        if (current === this) {
            runCatching { stopForeground(STOP_FOREGROUND_REMOVE) }
            runCatching { notifications?.cancel(STATUS_ID) }
        }
    }

    private fun sessionCount(): Int = tracker.activeSessions.value.size.takeIf { it > 0 }
        ?: tracker.presentSessions.value.size

    private fun publishStatus(count: Int, status: String) {
        if (retired) return
        runCatching { notifications?.notify(STATUS_ID, statusNotification(count, status)) }
    }

    private fun statusNotification(count: Int, status: String): Notification {
        val context = text
        val completed = tracker.activeSessions.value.isEmpty() && tracker.lastTaskFinishedAtMs.value != null
        val title = if (completed) {
            context.getString(if (tracker.lastToolOutcome.value == ToolOutcome.Cancelled)
                R.string.overlay_completion_cancelled else R.string.bg_service_notification_title_completed)
        } else tracker.currentToolName.value?.let { ToolStatus.label(context, it) }
            ?: context.getString(R.string.bg_service_notification_title)
        val sessions = context.resources.getQuantityString(R.plurals.bg_service_sessions, count, count)
        val started = tracker.currentRunStartedAtMs.value
        val end = if (completed) tracker.lastTaskFinishedAtMs.value ?: SystemClock.elapsedRealtime()
            else SystemClock.elapsedRealtime()
        val seconds = if (started == null) 0 else ((end - started).coerceAtLeast(0) / 1000)
        val elapsed = String.format(Locale.ROOT, "%d:%02d", seconds / 60, seconds % 60)
        var duration = elapsed
        val steps = tracker.runProgress.value[tracker.currentSessionId.value]?.completedSteps ?: 0
        if (steps > 0) duration = context.resources.getQuantityString(
            R.plurals.bg_service_text_with_steps, steps, duration, steps
        )
        val body = if (completed) context.getString(R.string.bg_service_notification_text_completed, sessions, duration)
            else context.getString(R.string.bg_service_notification_text, sessions, ToolStatus.display(context, status), duration)
        val content = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java).setFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 1,
            Intent(this, AgentForegroundService::class.java).setAction(STOP_ACTION),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        if (liveUpdatesEnabled() && Build.VERSION.SDK_INT >= 36) {
            return AgentLiveNotifications.build(this, title, body, elapsed,
                if (completed) R.drawable.ic_notification_completed else toolIcon(tracker.currentToolName.value),
                content, if (completed) null else stop, completed, tracker.isToolRunning.value)
        }
        val builder = NotificationCompat.Builder(this, NotificationChannels.agentStatus.id)
            .setContentTitle(title).setContentText(body).setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setSmallIcon(if (completed) R.drawable.ic_notification_completed else toolIcon(tracker.currentToolName.value))
            .setOngoing(true).setOnlyAlertOnce(true).setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW).setShowWhen(false).setContentIntent(content)
        if (!completed) {
            builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, context.getString(R.string.bg_service_stop_action),
                stop)
            if (tracker.isToolRunning.value) builder.setProgress(0, 0, true)
        }
        return builder.build()
    }

    private fun toolIcon(toolName: String?): Int = when (toolName) {
        "shell_execute", "file_write", "file_edit" -> android.R.drawable.ic_menu_edit
        "file_read", "read_image" -> android.R.drawable.ic_menu_view
        "browser_use" -> android.R.drawable.ic_menu_compass
        "memory_write", "memory_get" -> android.R.drawable.ic_menu_save
        "web_search" -> android.R.drawable.ic_menu_search
        else -> android.R.drawable.ic_menu_manage
    }

    private fun liveUpdatesEnabled(): Boolean = DynamicIslandSupport.isDynamicIslandActive(
        this, app?.takeIf { it.subsystemsReady() }?.backgroundSettingsRepository?.dynamicIslandEnabled?.value == true
    )

    private fun updateIndicator(refreshLiveStatus: Boolean = false) {
        val overlay = indicator ?: return
        val foreground = app?.isAppForeground() ?: true
        val enabled = app?.backgroundSettingsRepository?.backgroundOverlayEnabled?.value == true
        val active = tracker.activeSessions.value.isNotEmpty()
        val finished = tracker.lastTaskFinishedAtMs.value != null
        if (liveUpdatesEnabled()) {
            overlay.hide()
            if (refreshLiveStatus && active) publishStatus(sessionCount(), tracker.currentToolStatus.value)
            return
        }
        if (!foreground && active && enabled && !overlay.hasOverlayPermission()) postPermissionNudge()
        if (active) dismissedRun = null
        val dismissed = !active && dismissedRun != null && dismissedRun == tracker.currentRunStartedAtMs.value
        if (foreground || !enabled || tracker.cameraSuppressActive.value || !overlay.hasOverlayPermission() || dismissed || (!active && !finished)) {
            overlay.hide()
            return
        }
        runCatching {
            overlay.show(
                if (active) tracker.currentToolName.value else tracker.lastToolName.value,
                if (active) tracker.currentToolStatus.value else tracker.lastToolStatus.value.orEmpty(),
                active, if (active) ToolOutcome.Unknown else tracker.lastToolOutcome.value,
                if (active) null else tracker.lastReplyExcerpt.value, tracker.currentSessionId.value,
                if (active) tracker.currentToolTitle.value else tracker.lastToolTitle.value
            )
        }
    }

    private fun postPermissionNudge() {
        if (nudgeSent) return
        val context = text
        runCatching {
            val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)
                .setData(Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val notification = NotificationCompat.Builder(this, NotificationChannels.overlayNudge.id)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(context.getString(R.string.bg_overlay_nudge_title))
                .setContentText(context.getString(R.string.bg_overlay_nudge_body))
                .setStyle(NotificationCompat.BigTextStyle().bigText(context.getString(R.string.bg_overlay_nudge_body)))
                .setAutoCancel(true).setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setContentIntent(PendingIntent.getActivity(this, 2, intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)).build()
            notifications?.notify(NUDGE_ID, notification)
            nudgeSent = true
        }
    }
}


/** Native Android16 rendering kept separate so its public SDK result can be exercised on AOSP. */
internal object AgentLiveNotifications {
    @androidx.annotation.RequiresApi(36)
    fun build(
        context: Context, title: String, body: String, elapsed: String, icon: Int,
        content: PendingIntent, stop: PendingIntent?, completed: Boolean, toolRunning: Boolean
    ): Notification {
        val style = Notification.ProgressStyle()
            .setProgressSegments(listOf(Notification.ProgressStyle.Segment(100)))
            .setProgress(if (completed) 100 else 0)
            .setProgressIndeterminate(toolRunning && !completed)
            .setStyledByProgress(false)
            .setProgressTrackerIcon(null)
        val builder = Notification.Builder(context, NotificationChannels.agentStatus.id)
            .setContentTitle(title).setContentText(body).setSmallIcon(icon)
            .setContentIntent(content).setOngoing(true).setOnlyAlertOnce(true)
            .setColorized(false).setShowWhen(false).setShortCriticalText(elapsed)
            .setStyle(style)
            .addExtras(Bundle().apply { putBoolean("android.requestPromotedOngoing", true) })
        if (stop != null) builder.addAction(Notification.Action.Builder(
            Icon.createWithResource(context, android.R.drawable.ic_menu_close_clear_cancel),
            LocaleWrap.wrap(context).getString(R.string.bg_service_stop_action), stop
        ).build())
        return builder.build()
    }
}
