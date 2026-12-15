package com.usesenko.app.wait

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.debug.HeadlessChatRunner
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.sandbox.ShellExecutor
import com.usesenko.app.sandbox.TerminalSanitizer
import com.usesenko.app.scheduled.ScheduledTaskManager
import com.usesenko.app.service.AgentForegroundService
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.InputAttachment
import com.usesenko.app.ui.chat.sendMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Arms alarms for senko-wait and resumes chats when they fire. */
object WaitScheduler {
    const val ACTION_FIRE = "com.usesenko.app.wait.FIRE"
    const val EXTRA_ID = "wait_id"
    private const val TAG = "WaitScheduler"
    private const val CHECK_TIMEOUT_MS = 60_000L
    private const val IDLE_TIMEOUT_MS = 30 * 60_000L

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val lease = ServiceLease()

    private fun nowSec() = System.currentTimeMillis() / 1000

    /** Saves and arms a new wait. Returns the wait and whether the alarm is exact. */
    internal fun create(context: Context, sessionId: String, request: WaitCommand.Request): Pair<Wait, Boolean> {
        val wait = WaitPlanner.make(request, sessionId, nowSec(), WaitCommand.newId())
        WaitStore.get(context).put(wait)
        return wait to arm(context, wait)
    }

    fun cancel(context: Context, sessionId: String, id: String?): List<String> {
        val store = WaitStore.get(context)
        val gone = store.forSession(sessionId).filter { id == null || it.id == id }.map { it.id }
        gone.forEach { disarm(context, it) }
        store.remove(gone)
        return gone
    }

    fun onSessionDeleted(context: Context, sessionId: String) {
        WaitStore.get(context).removeSession(sessionId).forEach { disarm(context, it.id) }
    }

    fun rescheduleAll(context: Context) {
        val all = WaitStore.get(context).all()
        all.forEach { arm(context, it) }
        AppLogger.info(TAG, "re-armed ${all.size} waits")
    }

    private fun pending(context: Context, id: String): PendingIntent =
        PendingIntent.getBroadcast(
            context, id.hashCode() and 0x7FFFFFFF,
            Intent(context, WaitAlarmReceiver::class.java).setAction(ACTION_FIRE).putExtra(EXTRA_ID, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    /** Returns true when the exact alarm was accepted. */
    private fun arm(context: Context, wait: Wait): Boolean {
        val am = context.getSystemService(AlarmManager::class.java)
        val at = maxOf(wait.nextAt, nowSec()) * 1000
        return try {
            am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending(context, wait.id)); true
        } catch (e: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending(context, wait.id)); false
        }
    }

    private fun disarm(context: Context, id: String) {
        val pi = pending(context, id)
        context.getSystemService(AlarmManager::class.java).cancel(pi)
        pi.cancel()
    }

    @Volatile private var engine: WaitEngine? = null

    @Synchronized private fun engine(context: Context): WaitEngine = engine ?: run {
        val app = context.applicationContext
        WaitEngine(
            store = WaitStore.get(app),
            clock = ::nowSec,
            check = { runCheck(app, it) },
            resumer = { sessionId, content -> resumeChat(app, sessionId, content) },
            arm = { arm(app, it) },
            disarm = { disarm(app, it) },
            onFailed = { sessionId, note -> notifyFailure(app, sessionId, note) },
        ).also { engine = it }
    }

    /**
     * Runs a due wait with every other due wait of its chat: checks watches, then resumes the chat
     * once or re-arms. Never call with a blocking wait from a receiver thread.
     */
    suspend fun fire(context: Context, waitId: String) {
        val wait = WaitStore.get(context).get(waitId) ?: return
        if (wait.nextAt > nowSec()) { arm(context, wait); return }
        // Start the foreground service first: background starts are only allowed briefly after the alarm.
        lease.acquire(SystemClock.elapsedRealtime())
        try {
            AgentForegroundService.startService(
                context, 1, context.getString(R.string.wait_tool_status, wait.note),
            )
        } catch (t: Throwable) {
            AppLogger.warning(TAG, "foreground service start failed: ${t.message}")
        }
        var started = false
        try {
            started = engine(context).fire(waitId)
        } finally {
            // A started turn's activity tracker owns the service now; otherwise let it go.
            if (started) lease.release(SystemClock.elapsedRealtime()) else releaseService(context)
        }
    }

    /**
     * Runs a watch's check as a one-shot runtime process with that chat's mounts and environment
     * (not in the chat's persistent shell, whose timeout would leave the command running there and
     * block the agent's own commands). The process tree is killed at [CHECK_TIMEOUT_MS].
     */
    private suspend fun runCheck(context: Context, wait: Wait): Pair<Int, String> = withContext(Dispatchers.IO) {
        try {
            // A wait kept from a Code project's conversation never runs its check in the chat's shell.
            if (ExecutionCoordinator.ownsShell(wait.sessionId)) {
                return@withContext 1 to "unavailable: checks don't run for a Code project's conversation" // l10n-ok: model-only
            }
            if (!SandboxKernel.isBooted) SandboxKernel.boot(context.applicationContext)
            val (mounts, env) = ExecutionCoordinator.oneShotContext(context, wait.sessionId)
            val r = ShellExecutor.execute(
                context.applicationContext, wait.until.orEmpty(), timeout = CHECK_TIMEOUT_MS,
                environment = env, bindMounts = mounts, sessionId = wait.sessionId, backgroundCheck = true,
            )
            r.exitCode to TerminalSanitizer.sanitize(r.output)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (t: Throwable) {
            AppLogger.warning(TAG, "check failed to start: ${t.message}"); 1 to (t.message ?: "")
        }
    }

    /** Stops the service fire() started once no fire is in flight and no turn is running. */
    private fun releaseService(context: Context) {
        val app = context.applicationContext
        val stop = lease.release(SystemClock.elapsedRealtime())
        // Stopping before onStartCommand calls startForeground crashes the app, so give it time.
        scope.launch {
            delay(stop.delayMs)
            try {
                // A later fire restarted the service, or is still running: leave it to that fire.
                if (lease.mayStop(stop) && SessionActivityTracker.activeSessions.value.isEmpty()) {
                    AgentForegroundService.stopService(app)
                }
            } catch (t: Throwable) {
                AppLogger.warning(TAG, "service release failed: ${t.message}")
            }
        }
    }

    /**
     * Waits (up to [IDLE_TIMEOUT_MS]) for the chat to be idle, then sends the resume with the user's
     * composer set aside. The idle check, [content] and the send run on Main with no suspension
     * between them, so nothing can start a turn in that window.
     */
    private suspend fun resumeChat(
        app: Context,
        sessionId: String,
        content: () -> Pair<String, String>?,
    ): WaitEngine.ResumeResult {
        val senko = app as? SenkoApp ?: return WaitEngine.ResumeResult.FAILED
        if (!senko.subsystemsReady()) return WaitEngine.ResumeResult.FAILED
        if (senko.chatRepository.getSession(sessionId) == null) return WaitEngine.ResumeResult.NOTHING_TO_SEND
        return try {
            val vm = withContext(Dispatchers.Main) { HeadlessChatRunner.viewModel(senko, sessionId) }
            // The provider resolves on Main; wait for it off Main (see HeadlessChatRunner.prompt).
            withContext(Dispatchers.Default) { withTimeoutOrNull(5_000L) { vm.activeEntryId.first { it != null } } }
                ?: return WaitEngine.ResumeResult.FAILED
            val giveUpAt = SystemClock.elapsedRealtime() + IDLE_TIMEOUT_MS
            withContext(Dispatchers.Main) {
                // A running turn, a compaction or an open context dialog all hold the send.
                while (vm.isStreaming.value || vm._isCompacting.value || vm._showCompactBeforeSendPrompt.value) {
                    if (SystemClock.elapsedRealtime() >= giveUpAt) return@withContext WaitEngine.ResumeResult.BUSY
                    delay(1_000L)
                }
                val (note, text) = content() ?: return@withContext WaitEngine.ResumeResult.NOTHING_TO_SEND
                if (sendResume(ViewModelChat(vm), note, text)) WaitEngine.ResumeResult.STARTED
                else WaitEngine.ResumeResult.FAILED
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (t: Throwable) {
            AppLogger.warning(TAG, "resume failed: ${t.message}")
            WaitEngine.ResumeResult.FAILED
        }
    }

    /** [ResumableChat] over the chat's live ViewModel (the one an open ChatScreen shows). Main thread only. */
    private class ViewModelChat(private val vm: ChatViewModel) : ResumableChat<InputAttachment> {
        override var composer: ComposerState<InputAttachment>
            get() = ComposerState(
                draft = vm._inputText.value, attachments = vm._attachments.value,
                cardNotes = vm.pendingCardActionNotes.toList(), editingId = vm._editingMessageId.value,
                pastedTexts = vm._pastedTexts.value,
            )
            set(value) {
                if (vm._inputText.value != value.draft) vm._inputText.value = value.draft
                if (vm._attachments.value != value.attachments) vm._attachments.value = value.attachments
                if (vm.pendingCardActionNotes != value.cardNotes) {
                    vm.pendingCardActionNotes.clear()
                    vm.pendingCardActionNotes.addAll(value.cardNotes)
                }
                if (vm._editingMessageId.value != value.editingId) vm._editingMessageId.value = value.editingId
                if (vm._pastedTexts.value != value.pastedTexts) vm._pastedTexts.value = value.pastedTexts
            }
        override var pendingNote: String?
            get() = vm.pendingTurnSourceNote
            set(value) { vm.pendingTurnSourceNote = value }

        // sendMessage sets isStreaming synchronously when a turn starts.
        override fun send(text: String): Boolean {
            vm.sendMessage(text)
            return com.usesenko.app.ui.chat.deferredSendAccepted(vm.isStreaming.value, vm.sendParkedForContext)
        }
    }

    private fun notifyFailure(context: Context, sessionId: String, note: String) {
        val open = PendingIntent.getActivity(
            context, sessionId.hashCode() and 0x7FFFFFFF,
            Intent(Intent.ACTION_VIEW, Uri.parse("senko://session/$sessionId")).setPackage(context.packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val n = NotificationCompat.Builder(context, ScheduledTaskManager.CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_recent_history)
            .setContentTitle(context.getString(R.string.wait_resume_failed_title))
            .setContentText(note)
            .setContentIntent(open).setAutoCancel(true).build()
        try { context.getSystemService(NotificationManager::class.java).notify(sessionId.hashCode(), n) }
        catch (e: SecurityException) { AppLogger.warning(TAG, "notify denied: ${e.message}") }
    }
}
