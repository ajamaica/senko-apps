package com.usesenko.app.service

import android.content.Context
import android.os.SystemClock
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Process-wide activity signals shared by chat, notifications and the tool indicator. */
object SessionActivityTracker {
    data class RunProgress(val runId: String, val completedSteps: Int)

    private val progress = MutableStateFlow<Map<String, RunProgress>>(emptyMap())
    val runProgress: StateFlow<Map<String, RunProgress>> = progress.asStateFlow()
    private val active = MutableStateFlow<Set<String>>(emptySet())
    val activeSessions: StateFlow<Set<String>> = active.asStateFlow()
    private val present = MutableStateFlow<Set<String>>(emptySet())
    val presentSessions: StateFlow<Set<String>> = present.asStateFlow()
    private val status = MutableStateFlow("Idle")
    val currentToolStatus: StateFlow<String> = status.asStateFlow()
    private val finished = MutableStateFlow<Long?>(null)
    val lastTaskFinishedAtMs: StateFlow<Long?> = finished.asStateFlow()
    private val started = MutableStateFlow<Long?>(null)
    val currentRunStartedAtMs: StateFlow<Long?> = started.asStateFlow()
    private val name = MutableStateFlow<String?>(null)
    val currentToolName: StateFlow<String?> = name.asStateFlow()
    private val title = MutableStateFlow<String?>(null)
    val currentToolTitle: StateFlow<String?> = title.asStateFlow()
    private val running = MutableStateFlow(false)
    val isToolRunning: StateFlow<Boolean> = running.asStateFlow()
    private val outcome = MutableStateFlow(ToolOutcome.Unknown)
    val lastToolOutcome: StateFlow<ToolOutcome> = outcome.asStateFlow()
    private val previousName = MutableStateFlow<String?>(null)
    val lastToolName: StateFlow<String?> = previousName.asStateFlow()
    private val previousTitle = MutableStateFlow<String?>(null)
    val lastToolTitle: StateFlow<String?> = previousTitle.asStateFlow()
    private val previousStatus = MutableStateFlow<String?>(null)
    val lastToolStatus: StateFlow<String?> = previousStatus.asStateFlow()
    private val reply = MutableStateFlow<String?>(null)
    val lastReplyExcerpt: StateFlow<String?> = reply.asStateFlow()
    private val session = MutableStateFlow<String?>(null)
    val currentSessionId: StateFlow<String?> = session.asStateFlow()
    private val camera = MutableStateFlow(false)
    val cameraSuppressActive: StateFlow<Boolean> = camera.asStateFlow()

    private val lock = Any()
    private val stops = linkedMapOf<String, () -> Unit>()
    private val errors = mutableSetOf<String>()
    private var appContext: Context? = null
    private var completion: ((String, Boolean) -> Unit)? = null

    fun updateRunProgress(sessionId: String, runId: String, completedSteps: Int) {
        synchronized(lock) { progress.value = progress.value + (sessionId to RunProgress(runId, completedSteps)) }
    }

    fun setCameraSuppressActive(active: Boolean) { camera.value = active }

    fun setCompletionListener(listener: ((sessionId: String, isError: Boolean) -> Unit)?) {
        synchronized(lock) { completion = listener }
    }

    fun init(context: Context) {
        synchronized(lock) { appContext = context.applicationContext }
    }

    fun publishLastReply(sessionId: String, fullText: String?) {
        val compact = fullText?.lineSequence()?.map(String::trim)?.filter(String::isNotEmpty)
            ?.joinToString(" ")?.takeIf(String::isNotEmpty) ?: return
        synchronized(lock) {
            session.value = sessionId
            reply.value = if (compact.length > 72) compact.take(72) + "…" else compact
        }
    }

    fun dismissOverlay() {
        synchronized(lock) {
            outcome.value = ToolOutcome.Unknown
            clearPrevious()
        }
    }

    private fun clearPrevious() {
        previousName.value = null
        previousTitle.value = null
        previousStatus.value = null
        reply.value = null
    }

    fun setActive(sessionId: String, onStop: (() -> Unit)? = null) {
        synchronized(lock) {
            if (active.value.isEmpty()) {
                started.value = SystemClock.elapsedRealtime()
                finished.value = null
            }
            active.value = active.value + sessionId
            session.value = sessionId
            if (onStop != null) stops[sessionId] = onStop
            clearPrevious()
            refreshService()
        }
    }

    fun setInactive(sessionId: String) {
        val notification = synchronized(lock) {
            val existed = sessionId in active.value
            active.value = active.value - sessionId
            stops.remove(sessionId)
            val failed = errors.remove(sessionId)
            if (active.value.isEmpty()) {
                if (existed) finished.value = SystemClock.elapsedRealtime()
                status.value = "Idle"
                name.value = null
                title.value = null
                running.value = false
                if (failed) outcome.value = ToolOutcome.Error
            }
            refreshService()
            if (existed) completion?.let { it to failed } else null
        }
        // Call application code after publishing the finished state; it may start another run.
        notification?.let { (listener, failed) -> listener(sessionId, failed) }
    }

    fun markStreamError(sessionId: String) {
        synchronized(lock) { errors.add(sessionId) }
    }

    fun setPresent(sessionId: String) {
        synchronized(lock) {
            if (sessionId !in present.value) {
                present.value = present.value + sessionId
                refreshService()
            }
        }
    }

    fun setAbsent(sessionId: String) {
        synchronized(lock) {
            if (sessionId in present.value) {
                present.value = present.value - sessionId
                refreshService()
            }
        }
    }

    fun clearPresence() {
        synchronized(lock) {
            if (present.value.isNotEmpty()) {
                present.value = emptySet()
                refreshService()
            }
        }
    }

    fun cancelAllActiveStreams() {
        val callbacks = synchronized(lock) { stops.values.toList() }
        // A callback can remove itself, add a session or throw without skipping its siblings.
        callbacks.forEach { callback -> runCatching { callback() } }
    }

    fun isActive(sessionId: String): Boolean = sessionId in active.value

    fun updateToolStatus(status: String) {
        synchronized(lock) {
            this.status.value = status
            if (active.value.isNotEmpty()) refreshService()
        }
    }

    fun updateToolStatus(status: String, toolName: String?, isRunning: Boolean) {
        updateToolStatus(status, toolName, isRunning, null)
    }

    fun updateToolStatus(status: String, toolName: String?, isRunning: Boolean, toolTitle: String?) {
        synchronized(lock) {
            this.status.value = status
            name.value = toolName
            title.value = toolTitle?.takeIf { it.isNotBlank() }
            running.value = isRunning
            if (isRunning) outcome.value = ToolOutcome.Unknown
            if (active.value.isNotEmpty()) refreshService()
        }
    }

    fun clearToolRunning(outcome: ToolOutcome = ToolOutcome.Unknown) {
        synchronized(lock) {
            if (!running.value && name.value == null) return
            previousName.value = name.value
            previousTitle.value = title.value
            previousStatus.value = status.value.takeUnless { it.isBlank() || it == "Idle" }
            this.outcome.value = outcome
            name.value = null
            title.value = null
            running.value = false
            if (active.value.isNotEmpty()) refreshService()
        }
    }

    private fun refreshService() {
        val context = appContext ?: return
        val strings = LocaleWrap.wrap(context)
        val count = active.value.size
        when {
            count > 0 -> {
                val message = status.value.takeUnless { it.isBlank() || it == "Idle" }
                    ?: if (count == 1) strings.getString(R.string.notif_one_task_running)
                    else strings.getString(R.string.notif_n_tasks_running, count)
                AgentForegroundService.startService(context, count, message)
            }
            present.value.isNotEmpty() -> AgentForegroundService.startService(
                context, present.value.size, strings.getString(R.string.notif_in_session)
            )
            else -> AgentForegroundService.stopService(context)
        }
    }
}
