package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.senko.cards.CodeCardStore
import com.usesenko.app.code.senko.cards.CodeDiffCard
import java.lang.ref.WeakReference
import kotlin.time.ComparableTimeMark
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.serialization.Serializable

/**
 * Code's lock, per file and per edit: Senko never pauses the person's typing. An edit of a file the person is working in
 * (its tab open, and typed in within the last 10 s or holding unsaved changes) isn't written: it waits as a suggestion,
 * shown on its diff card and above the editor, until the person accepts or rejects it. The engine's revision check covers
 * the gap between that check and the write: a keystroke in between makes the edit stale, and it waits too. Accept matches
 * the edit again on the text as it is then (one `senko` edit and a save) or finds it out of date and writes nothing. The
 * model hears the outcome only with the person's next message. Kept in `cards.json`. Main thread. iOS twin:
 * Code/Senko/CodePendingSuggestions.swift.
 */
@MainThread
class CodePendingSuggestions(
    host: CodeEditorHost,
    /**
     * The typing window's clock. It must be the session's ([com.usesenko.app.code.core.CodeSession.timeSource]), whose
     * marks [com.usesenko.app.code.core.CodeSession.lastUserCommand] gives; tests pass one TestTimeSource to both.
     */
    var timeSource: TimeSource.WithComparableMarks = TimeSource.Monotonic,
) {
    private val hostRef = WeakReference(host)
    private val host: CodeEditorHost? get() = hostRef.get()

    @Serializable
    data class Pending(
        val id: String,
        val path: String,
        /** The card key of the call that made it (CodeCardStore.mint). */
        val cardId: String,
        /** The buffer's revision when the edit was worked out. */
        val baseRevision: Long,
        /** `file_edit`'s match and replacement. */
        val oldString: String? = null,
        val newString: String? = null,
        /** `file_write`'s whole new text. */
        val wholeText: String? = null,
        val replaceAll: Boolean = false,
        /** SHA-256 (hex) of the text the edit was worked out on: a whole-text suggestion applies only to that text. */
        val baseDigest: String? = null,
    )

    sealed interface Outcome {
        data class Applied(val revision: Long) : Outcome
        data object OutOfDate : Outcome
        /** It no longer waits (already accepted or rejected, or being accepted): nothing was done. */
        data object Ignored : Outcome
    }

    private val store: CodeCardStore? get() = host?.cards

    val all: List<Pending> get() = store?.pending.orEmpty()

    fun pending(path: String): List<Pending> = all.filter { it.path == path }

    /**
     * Whether an edit of [path] waits: the file is open in a tab the editor holds, and the person typed in it within the
     * last 10 s, or it has unsaved changes. Synchronous, with the typing: nothing comes between this and the read that
     * follows it.
     */
    fun shouldWait(path: String): Boolean {
        val host = host ?: return false
        val session = host.session ?: return false
        val tab = host.workspace?.tabs?.firstOrNull { it.path == path } ?: return false
        if (tab.buffer == 0L || !session.editorHolds(tab.buffer)) return false
        val dirty = runCatching { session.info(tab.buffer).dirty }.getOrDefault(false)
        return waits(dirty, session.lastUserCommand(tab.buffer), timeSource.markNow())
    }

    /** Keeps [pending]; its id. */
    fun add(pending: Pending): String {
        val store = store ?: return pending.id
        store.replacePending(store.pending.filter { it.id != pending.id } + pending)
        return pending.id
    }

    /**
     * Applies the suggestion to the file as it is now: [Outcome.Applied] with the new revision, or [Outcome.OutOfDate]
     * (its text isn't there any more, or a whole-text suggestion's file changed) with nothing written. Either way it no
     * longer waits. Single-shot: it stops waiting before any wait, so a second Accept (a double tap, or the card's and the
     * editor bar's) or a Reject meanwhile does nothing ([Outcome.Ignored]).
     */
    suspend fun accept(id: String): Outcome {
        val host = host ?: return Outcome.Ignored
        val pending = all.firstOrNull { it.id == id } ?: return Outcome.Ignored
        if (!host.cards.begin(pending.cardId)) return Outcome.Ignored
        remove(id)
        try {
            val card = host.agentTools.applySuggestion(pending)
            host.cards.update(pending.cardId, null) { record ->
                if (card != null) record.copy(diff = card)
                else record.copy(diff = record.diff?.copy(state = CodeDiffCard.State.OUT_OF_DATE, pendingId = null))
            }
            return if (card != null) Outcome.Applied(card.revisionAfter ?: 0) else Outcome.OutOfDate
        } finally {
            host.cards.end(pending.cardId)
        }
    }

    /** Drops the suggestion; the file is left as it is. Does nothing once it no longer waits, or while it is being accepted. */
    fun reject(id: String) {
        val host = host ?: return
        val pending = all.firstOrNull { it.id == id } ?: return
        if (pending.cardId in host.cards.busy) return
        remove(id)
        host.cards.update(pending.cardId, null) { it.copy(diff = it.diff?.copy(state = CodeDiffCard.State.REJECTED, pendingId = null)) }
    }

    private fun remove(id: String) {
        val store = store ?: return
        store.replacePending(store.pending.filter { it.id != id })
    }

    companion object {
        val TYPING_WINDOW: Duration = 10.seconds

        /**
         * The rule: unsaved changes, or typing less than [TYPING_WINDOW] before [now]. A mark from another clock can't be
         * compared: it counts as typing (the edit waits rather than lands).
         */
        fun waits(dirty: Boolean, typed: ComparableTimeMark?, now: ComparableTimeMark): Boolean {
            if (dirty) return true
            if (typed == null) return false
            return runCatching { now - typed < TYPING_WINDOW }.getOrDefault(true)
        }

        /** The lines (0-based, of [text]) a suggestion for that text would change: the editor outlines them. */
        fun lines(pending: Pending, text: String): List<IntRange> {
            val old = pending.oldString?.takeIf { it.isNotEmpty() } ?: return emptyList()
            val found = when (val outcome = CodeEditMatcher.locate(old, text)) {
                is CodeEditMatcher.Outcome.Exact -> outcome.ranges
                is CodeEditMatcher.Outcome.Folded -> outcome.ranges
                is CodeEditMatcher.Outcome.Missing -> return emptyList()
            }
            val positions = CodeTextPositions(text)
            return (if (pending.replaceAll) found else found.take(1)).map { range ->
                // The line of the last matched character (a match ending in a line break doesn't take in the next line).
                positions.position(range.first).line..positions.position(range.last).line
            }
        }
    }
}
