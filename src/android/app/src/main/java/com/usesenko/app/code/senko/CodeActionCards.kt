package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.code.git.CodeGitHub
import com.usesenko.app.code.git.GitHubClient
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.CodeRunRecord
import com.usesenko.app.code.run.CodeRunTarget
import com.usesenko.app.code.senko.cards.CodeActionCard
import java.lang.ref.WeakReference
import kotlin.coroutines.coroutineContext
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONObject

/**
 * The cards of one project's chat that do something only on the person's tap: commit, push, open a pull request, run a
 * command on a build machine (Phase 4 Task 10). A tool call (`git_commit`, `git_push`, `github_pr_create`,
 * `build_machine_run`) makes its card here from what is true now and waits ([propose]); it never does the action. The
 * action runs in [confirm], which only the card's own button calls (through [tap], on [scope], so a screen going away
 * never cuts it short), on the main thread, and only when every one of these holds: the card is ready; its version is
 * the one drawn (a rebuilt card's old buttons do nothing); it was built in this process ([live]: a card read back from an
 * earlier launch is restored, inert until Check again builds it anew); the whole card has been on screen, top first
 * ([look], fed only by the card's on-screen probe); no tap on it is being carried out (CodeCardStore.begin). It then does
 * exactly what the card shows: the values are read from the store at the tap, re-checked against what is true now, and
 * bound to the engine call by value (`expectTree`, `expectParents`, `expect`). The model never names a card: it only
 * causes one to be made, under the key the host minted for its call.
 *
 * While the tool call waits, the person's answer (or what came of the action) is its result. When the agent's run ends
 * first (Stop, the app going to the background, the message ending, the 10-minute wait), the call answers "waiting" and
 * the card stays: a later tap is the person's own action, still for exactly what the card shows, and the model hears what
 * came of it in the next message's note ([noteLines]). Main thread. iOS twin: Code/Senko/CodeActionCards.swift.
 */
@MainThread
class CodeActionCards(host: CodeEditorHost, private val clock: CodeApprovalClock = CodeApprovalClock.SYSTEM) {
    private val hostRef = WeakReference(host)
    val host: CodeEditorHost? get() = hostRef.get()

    /** Where taps' work runs: the host's life, never a screen's (a card scrolled away or a sheet closing doesn't stop it). */
    val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** The GitHub client cards use (tests stub its transport). */
    var github: () -> GitHubClient = { hostRef.get()?.gitHub?.invoke() ?: CodeGitHub.client() }

    /** The person's build machines (tests give their own). */
    var machines: () -> List<BuildMachine> = { hostRef.get()?.workspace?.run?.machines?.value.orEmpty() }

    /**
     * Starts a build machine's run: the Run tab's controller (CodeRunController.start) when null. True when it started;
     * the callback hears the run's record when it ends (null: it never ran). Tests record it.
     */
    var startRun: ((com.usesenko.app.code.senko.CodeRunCommand, CodeRunTarget, (CodeRunRecord?) -> Unit) -> Boolean)? = null

    /** The last output of the run a card started (the Run tab's). */
    var runOutput: () -> ByteArray = { hostRef.get()?.workspace?.run?.outputTail ?: ByteArray(0) }

    private val waiters = HashMap<String, CancellableContinuation<String>>()
    private val timers = HashMap<String, Job>()

    /** Card keys whose tool call waits now: the chat's running bar stays away meanwhile (nothing runs). */
    var waiting by mutableStateOf<Set<String>>(emptySet())
        private set

    /** The version of each card built in this process. */
    private val live = HashMap<String, Int>()

    /**
     * The cards' monotonic clock, in milliseconds (tests move their own). The re-arm window of a card whose content changed
     * is measured on it, never on a UI animation.
     */
    var now: () -> Long = { System.nanoTime() / 1_000_000 }

    /** How long a changed card's button stays off after its new content was first laid out (tests may shorten it). */
    var rearmMillis: Long = REARM_MILLIS

    /** When each read key's content was first laid out (the probe's first report). */
    private val laidOut = HashMap<String, Long>()

    /** Read keys whose top has been on screen (the probe), and those read whole: top first, then the end. */
    private val topSeen = HashSet<String>()
    var read by mutableStateOf<Set<String>>(emptySet())
        private set

    /** What the person did with cards after their run ended, for the next message's note. */
    private val later = ArrayList<String>()

    /** The lines the current message's note carries (moved from [later] when it began). */
    var noteLines: List<String> = emptyList()
        private set

    // Making a card (the tool call)

    /** Makes the card [key] from [card] and waits for what the person does with it: the tool's answer. */
    suspend fun propose(key: String, card: CodeActionCard): String {
        val host = host ?: return UNAVAILABLE
        val version = (host.cards.record(key)?.action?.version ?: 0) + 1
        val made = card.copy(version = version, state = if (card.state == CodeActionCard.State.BLOCKED) CodeActionCard.State.BLOCKED else CodeActionCard.State.READY)
        host.cards.update(key, host.chatSessionId) { it.copy(action = made) }
        live[key] = version
        // Nothing to wait for: the card offers only Dismiss.
        if (made.state != CodeActionCard.State.READY) return answer("status" to "blocked", "reason" to blockedReason(made))
        if (!coroutineContext.isActive) return WAITING
        return suspendCancellableCoroutine { continuation ->
            waiters[key] = continuation
            waiting = waiting + key
            timers[key] = scope.launch {
                clock.sleep(TIMEOUT_MILLIS)
                answerTool(key, WAITING)
            }
            // A Stop (the call cancelled): the card stays for the person.
            continuation.invokeOnCancellation { scope.launch { answerTool(key, WAITING) } }
        }
    }

    /** The agent's run ended (Stop, the chat letting go, the message ending): every waiting call answers "waiting"; the cards stay. */
    fun runEnded() {
        for (key in waiters.keys.toList()) answerTool(key, WAITING)
    }

    /** A new message begins: what the person did with cards since the last one goes in its note. */
    fun beginMessage() {
        noteLines = later.takeLast(MAX_NOTE_LINES)
        later.clear()
    }

    fun isWaiting(key: String): Boolean = key in waiters

    fun isLive(key: String, version: Int): Boolean = live[key] == version

    // The probe (the only thing that fills [read])

    /**
     * Where the card [readKey] (CodeActionCard.readKey) is now, from its on-screen probe: [top] its top edge on screen, [end]
     * its bottom edge on screen. It counts as read once its top has been on screen and, after that, its end (the list
     * showing the end first, as it follows the bottom, isn't reading it).
     */
    fun look(readKey: String, top: Boolean, end: Boolean) {
        if (readKey !in laidOut) laidOut[readKey] = now()
        if (top) topSeen += readKey
        if (end && readKey in topSeen && readKey !in read) read = read + readKey
    }

    fun isRead(key: String, version: Int): Boolean = CodeActionCard.readKey(key, version) in read

    /**
     * Whether the card [key] at [version] may act: a card as first made at once; a card whose content changed
     * (CodeActionCard.changed) only [rearmMillis] after that content was first laid out, so a second tap under the
     * finger, or one in flight when it changed, lands on nothing.
     */
    fun isArmed(key: String, version: Int): Boolean {
        val card = host?.cards?.record(key)?.action ?: return false
        if (card.version != version) return false
        if (card.changed == null) return true
        val shown = laidOut[CodeActionCard.readKey(key, version)] ?: return false
        return now() - shown >= rearmMillis
    }

    /** How long until [isArmed] can turn true (0 when armed or never laid out), for the card's redraw. */
    fun armsIn(key: String, version: Int): Long {
        val shown = laidOut[CodeActionCard.readKey(key, version)] ?: return 0
        return (shown + rearmMillis - now()).coerceAtLeast(0)
    }

    // The person's taps

    /** A card button's tap: the work runs on [scope] (it outlives the card and its screen). */
    fun tap(work: suspend CodeActionCards.() -> Unit) {
        scope.launch { work() }
    }

    /** The card's main button (Commit, Push, Open pull request, Run once). Does nothing unless every gate in the class note holds. */
    suspend fun confirm(key: String, version: Int) {
        val host = host ?: return
        if (host.isClosed || host.session?.isOpen != true) return
        val card = host.cards.record(key)?.action ?: return
        if (card.state != CodeActionCard.State.READY || card.version != version || live[key] != version || !isRead(key, version) ||
            !isArmed(key, version)) return
        // A push goes only after the person's check, for exactly the head it was made for, and only when it allows one.
        if (card.kind == CodeActionCard.Kind.PUSH) {
            val check = card.pushCheck ?: return
            if (!check.allowsPush || check.checkedHead != card.push?.head) return
        }
        if (!host.cards.begin(key)) return
        try {
            // A waiter whose call was already cancelled (Stop) is no one listening: its outcome goes in the next note.
            val afterRun = waiters[key]?.isActive != true
            set(key) { it.copy(state = CodeActionCard.State.WORKING, note = null, afterRun = afterRun) }
            when (card.kind) {
                CodeActionCard.Kind.COMMIT -> CodeGitTools(host).commit(key, card)
                CodeActionCard.Kind.PUSH -> CodeGitTools(host).push(key, card)
                CodeActionCard.Kind.PULL_REQUEST -> CodeGitHubTools(host).open(key, card)
                CodeActionCard.Kind.MACHINE_RUN -> CodeRunTools(host).run(key, card)
            }
        } finally {
            host.cards.end(key)
        }
    }

    /** Cancel or Don't run: the person said no. Single-shot like [confirm] (a stale card does nothing). */
    fun decline(key: String, version: Int) {
        val host = host ?: return
        val card = host.cards.record(key)?.action ?: return
        if ((card.state != CodeActionCard.State.READY && card.state != CodeActionCard.State.RESTORED) || card.version != version ||
            key in host.cards.busy) return
        set(key) { it.copy(state = CodeActionCard.State.DECLINED, note = null) }
        // A card from an earlier launch: nothing of this conversation's is waiting for it, and the person only put away an
        // old card (it was never shown to them for a decision now): the model is told nothing.
        if (card.state == CodeActionCard.State.RESTORED) return
        finished(key, answer("status" to "declined", "message" to DECLINED_TEXT), "The person declined your ${noun(card.kind)} card.")
    }

    /**
     * Check what will be sent on a push card (the person's tap): asks the remote (CodeGitTools.checkPush). The same gates as
     * [confirm], read-to-end included (the card's remote, branch and commit were on screen first).
     */
    suspend fun checkPush(key: String, version: Int) {
        val host = host ?: return
        if (host.isClosed || host.session?.isOpen != true) return
        val card = host.cards.record(key)?.action ?: return
        if (card.kind != CodeActionCard.Kind.PUSH || card.state != CodeActionCard.State.READY || card.version != version || live[key] != version ||
            !isRead(key, version) || !isArmed(key, version)) return
        if (!host.cards.begin(key)) return
        try {
            CodeGitTools(host).checkPush(key, card)
        } finally {
            host.cards.end(key)
        }
    }

    /**
     * Discard outside merge state on a commit card over a merge started outside Senko (the person's tap; no tool reaches
     * it): the engine clears that state, and the card is built again as an ordinary commit.
     */
    suspend fun discardOutsideMerge(key: String, version: Int) {
        val host = host ?: return
        if (host.isClosed || host.session?.isOpen != true) return
        val card = host.cards.record(key)?.action ?: return
        if (card.kind != CodeActionCard.Kind.COMMIT || card.state != CodeActionCard.State.BLOCKED || !card.outsideMerge ||
            card.version != version || live[key] != version) return
        if (!host.cards.begin(key)) return
        try {
            CodeGitTools(host).discardOutsideMerge(key, card)
        } finally {
            host.cards.end(key)
        }
    }

    /** Dismiss on a blocked card: it closes; nothing else happens. */
    fun dismiss(key: String, version: Int) {
        val host = host ?: return
        val card = host.cards.record(key)?.action ?: return
        if (card.state != CodeActionCard.State.BLOCKED || card.version != version || key in host.cards.busy) return
        set(key) { it.copy(state = CodeActionCard.State.DECLINED, note = null) }
    }

    /**
     * Check again on a card from an earlier launch, or one whose shown values changed: built anew from what is true now (a
     * new version, to be read whole again). A card that can't be built again becomes blocked.
     */
    suspend fun refresh(key: String, version: Int) {
        val host = host ?: return
        if (host.isClosed || host.session?.isOpen != true) return
        val card = host.cards.record(key)?.action ?: return
        if (card.version != version || (card.state != CodeActionCard.State.RESTORED && card.state != CodeActionCard.State.READY)) return
        if (!host.cards.begin(key)) return
        try {
            rebuild(key, card, note = null)
        } finally {
            host.cards.end(key)
        }
    }

    // For the tools

    /** Changes card [key] in the store (what it shows stays the same version: the person's own edits, a state). */
    fun set(key: String, change: (CodeActionCard) -> CodeActionCard) {
        host?.cards?.update(key, null) { record -> record.action?.let { record.copy(action = change(it)) } ?: record }
    }

    /** Changes card [key] and gives it a new version (what it shows grew: it is read again before its button acts). */
    fun advance(key: String, change: (CodeActionCard) -> CodeActionCard) {
        val version = host?.cards?.record(key)?.action?.version ?: return
        set(key) { current -> change(current).let { it.copy(version = version + 1, changed = it.changed ?: CodeActionCard.changedOf(it.kind)) } }
        live[key] = version + 1
    }

    /**
     * The card is built again from what is true now (the values it showed changed under it): a new version, read again. A
     * rebuild that can no longer be done answers a waiting call "blocked" (it would wait for nothing).
     */
    suspend fun rebuild(key: String, card: CodeActionCard, note: String?) {
        val host = host ?: return
        val built = when (card.kind) {
            CodeActionCard.Kind.COMMIT -> CodeGitTools(host).rebuildCommit(card)
            CodeActionCard.Kind.PUSH -> CodeGitTools(host).rebuildPush(card)
            CodeActionCard.Kind.PULL_REQUEST -> CodeGitHubTools(host).rebuildPullRequest(card)
            CodeActionCard.Kind.MACHINE_RUN -> CodeRunTools(host).rebuildRun(card)
        }
        val version = (host.cards.record(key)?.action?.version ?: card.version) + 1
        set(key) {
            var next = built.copy(version = version, afterRun = false, changed = CodeActionCard.changedOf(card.kind))
            if (next.state != CodeActionCard.State.BLOCKED) next = next.copy(state = CodeActionCard.State.READY)
            if (note != null && next.note == null) next = next.copy(note = note)
            next
        }
        live[key] = version
        if (built.state == CodeActionCard.State.BLOCKED && key in waiters) {
            answerTool(key, answer("status" to "blocked", "reason" to blockedReason(built)))
        }
    }

    /** The tapped action ended: the card shows [state], and the call (or the next message) hears [answer]. */
    fun ended(key: String, state: CodeActionCard.State, note: String? = null, result: String? = null, answer: String, later: String) {
        if (host?.cards?.record(key)?.action == null) return
        set(key) { it.copy(state = state, note = note, result = result ?: it.result) }
        finished(key, answer, later)
    }

    private fun finished(key: String, answer: String, line: String) {
        // Only a call still waiting hears it; one already cancelled (its answer is on its way) leaves it for the next note.
        if (waiters[key]?.isActive == true) answerTool(key, answer) else {
            later += line
            while (later.size > MAX_NOTE_LINES) later.removeAt(0)
        }
    }

    private fun answerTool(key: String, text: String) {
        timers.remove(key)?.cancel()
        val waiter = waiters.remove(key)
        if (key in waiting) waiting = waiting - key
        if (waiter != null && waiter.isActive) waiter.resume(text)
    }

    companion object {
        const val TIMEOUT_MILLIS = 600_000L
        /** A changed card's button stays off this long after its new content was first laid out. */
        const val REARM_MILLIS = 1_000L
        /** Most "Since your last message" lines a note carries. */
        const val MAX_NOTE_LINES = 20

        // l10n-ok: everything below is model-only text.
        const val UNAVAILABLE = "{\"message\":\"The project isn't open. Ask the user to open it.\",\"status\":\"unavailable\"}"
        const val DECLINED_TEXT = "The person declined. Don't try another way."
        val WAITING: String = answer("status" to "waiting", "message" to
            "The person hasn't answered yet. The card stays on screen for them; don't propose it again. A later message says what they chose.")

        fun noun(kind: CodeActionCard.Kind): String = when (kind) {
            CodeActionCard.Kind.COMMIT -> "commit"
            CodeActionCard.Kind.PUSH -> "push"
            CodeActionCard.Kind.PULL_REQUEST -> "pull request"
            CodeActionCard.Kind.MACHINE_RUN -> "build machine"
        }

        fun blockedReason(card: CodeActionCard): String = when {
            card.kind == CodeActionCard.Kind.PULL_REQUEST -> "the branch isn't on GitHub at its local commit; push it first (git_push), then try again"
            card.kind == CodeActionCard.Kind.COMMIT && card.outsideMerge ->
                "a merge was started outside Senko (.git/MERGE_HEAD without Senko's own pull); its parents are never used. The person can discard that state on the card, which then commits normally"
            card.kind == CodeActionCard.Kind.MACHINE_RUN -> "the build machine changed or was removed"
            else -> "it can't be done as things are now"
        }

        /** [values] as one line of JSON, keys sorted (a value may be a String, Number, Boolean, List or null). */
        fun answer(vararg values: Pair<String, Any?>): String {
            val out = StringBuilder("{")
            values.sortedBy { it.first }.forEachIndexed { index, (name, value) ->
                if (index > 0) out.append(',')
                out.append(JSONObject.quote(name)).append(':').append(json(value))
            }
            return out.append('}').toString()
        }

        private fun json(value: Any?): String = when (value) {
            null -> "null"
            is String -> JSONObject.quote(value).replace("\\/", "/")
            is Number, is Boolean -> value.toString()
            is Map<*, *> -> answer(*value.entries.map { (k, v) -> k.toString() to v }.toTypedArray())
            is List<*> -> value.joinToString(",", "[", "]") { json(it) }
            else -> JSONObject.quote(value.toString())
        }
    }
}
