package com.usesenko.app.wait

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.concurrent.ConcurrentHashMap

/**
 * Fires waits and resumes chats. Mirrors iOS WaitScheduler.tick(): every due wait of one chat goes
 * into one resume, one chat never has two resumes at once, and the waits are read again right
 * before sending so ones cancelled meanwhile are left out. Platform work is injected.
 */
internal class WaitEngine(
    private val store: WaitStore,
    private val clock: () -> Long,
    /** Runs a watch's check; returns (exit code, output). */
    private val check: suspend (Wait) -> Pair<Int, String>,
    /**
     * Waits for the chat to be idle, then calls `content` (synchronously, right before sending)
     * for the hidden note and visible text; null means nothing is left to send.
     */
    private val resumer: suspend (sessionId: String, content: () -> Pair<String, String>?) -> ResumeResult,
    private val arm: (Wait) -> Unit,
    private val disarm: (String) -> Unit,
    private val onFailed: (sessionId: String, note: String) -> Unit,
) {
    enum class ResumeResult { STARTED, BUSY, FAILED, NOTHING_TO_SEND }

    private val locks = ConcurrentHashMap<String, Mutex>()

    /** Handles the alarm for [waitId]. Returns true when a chat turn started. */
    suspend fun fire(waitId: String): Boolean {
        val sessionId = store.get(waitId)?.sessionId ?: return false
        return locks.getOrPut(sessionId) { Mutex() }.withLock { fireLocked(sessionId, waitId) }
    }

    private suspend fun fireLocked(sessionId: String, waitId: String): Boolean {
        // Gone: an earlier resume of this chat already took it, or it was cancelled.
        val first = store.get(waitId) ?: return false
        val now = clock()
        if (first.nextAt > now) { arm(first); return false }
        val due = listOf(first) + WaitPlanner.due(store.forSession(sessionId), now).filter { it.id != first.id }
        val fired = mutableListOf<Pair<Wait, WaitPlanner.Reason>>()
        for (wait in due) {
            if (wait.kind == "in") { fired += wait to WaitPlanner.Reason.DelayElapsed; continue }
            val (exit, output) = check(wait)
            // Cancelled or deleted while the check ran: drop it.
            val current = store.get(wait.id) ?: continue
            when (val o = WaitPlanner.checkOutcome(current, exit, output, clock())) {
                is WaitPlanner.Outcome.Reschedule -> { store.put(o.wait); arm(o.wait) }
                is WaitPlanner.Outcome.Resume -> fired += current to o.reason
            }
        }
        if (fired.isEmpty()) return false

        // The waits stay stored (and cancellable) until the chat is idle and the resume is sent.
        var sent: List<Pair<Wait, WaitPlanner.Reason>> = emptyList()
        val result = resumer(sessionId) {
            val remaining = fired.filter { store.get(it.first.id) != null }
            sent = remaining
            if (remaining.isEmpty()) {
                null
            } else {
                take(remaining.map { it.first.id })
                WaitPlanner.hiddenNote(remaining) to WaitPlanner.visibleText(remaining.map { it.first })
            }
        }
        when (result) {
            ResumeResult.STARTED -> store.recordResume(sessionId, clock())
            ResumeResult.BUSY -> {
                // The chat stayed busy: try again in a minute. Not a resume, so it doesn't count.
                val retry = clock() + 60
                for ((wait, _) in fired) {
                    val again = store.get(wait.id)?.copy(nextAt = retry) ?: continue
                    store.put(again)
                    arm(again)
                }
                return false
            }
            ResumeResult.FAILED -> {
                // No retry queue (spec note 6): drop the waits and tell the user.
                val gone = sent.ifEmpty { fired.filter { store.get(it.first.id) != null } }
                take(fired.map { it.first.id })
                onFailed(sessionId, (gone.firstOrNull() ?: fired.first()).first.note)
            }
            ResumeResult.NOTHING_TO_SEND -> take(fired.map { it.first.id })
        }
        return result == ResumeResult.STARTED
    }

    private fun take(ids: List<String>) {
        store.remove(ids)
        ids.forEach(disarm)
    }
}

/** The parts of a chat's composer that sending a message consumes. */
internal data class ComposerState<A>(
    val draft: String,
    val attachments: List<A>,
    val cardNotes: List<String>,
    val editingId: String?,
    val pastedTexts: List<com.usesenko.app.ui.chat.PastedText> = emptyList(),
)

/** Composer boundary used by both immediate and deferred turns. */
internal interface TurnComposer<A> {
    var composer: ComposerState<A>
    /** Hidden note the next send attaches to its user message. */
    var pendingNote: String?
}

/** A chat a wait can resume. */
internal interface ResumableChat<A> : TurnComposer<A> {
    /** Sends [text] as the user's message. Returns true when a turn started. */
    fun send(text: String): Boolean
}

/**
 * Sends a resume without touching the user's composer: staged attachments, card notes and an edit
 * in progress are set aside so the send doesn't carry or truncate them, then everything (draft
 * included, which a context dialog would wipe) is put back. The hidden note is never left behind.
 */
internal fun <A> sendResume(chat: ResumableChat<A>, note: String, text: String): Boolean {
    val saved = chat.composer
    chat.composer = saved.copy(attachments = emptyList(), cardNotes = emptyList(), editingId = null, pastedTexts = emptyList())
    chat.pendingNote = note
    try {
        return chat.send(text)
    } finally {
        chat.pendingNote = null
        chat.composer = saved
    }
}

/**
 * Decides when the foreground service that fires start may be stopped: only once no fire is in
 * flight, at least [minRunMs] after the latest start (stopping before onStartCommand calls
 * startForeground crashes the app), and never by a stale stop from an earlier fire.
 */
internal class ServiceLease(private val minRunMs: Long = 2_000L) {
    data class Stop(val delayMs: Long, val generation: Long)

    private var active = 0
    private var startedAtMs = 0L
    private var generation = 0L

    @Synchronized fun acquire(nowMs: Long) {
        active++
        startedAtMs = nowMs
        generation++
    }

    @Synchronized fun release(nowMs: Long): Stop {
        active = maxOf(0, active - 1)
        return Stop(maxOf(0L, startedAtMs + minRunMs - nowMs), generation)
    }

    @Synchronized fun mayStop(stop: Stop): Boolean = active == 0 && stop.generation == generation
}
