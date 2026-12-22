package com.usesenko.app.videos.ask

import android.app.Application
import androidx.annotation.MainThread
import androidx.annotation.VisibleForTesting
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorAskHost
import com.usesenko.app.ui.editor.panel.EditorPanelChip
import com.usesenko.app.ui.editor.panel.EditorPanelState
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import com.usesenko.app.videos.VideoPreviewTarget
import com.usesenko.app.videos.VideosModel
import java.io.File
import java.lang.ref.WeakReference
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * What Ask Senko needs from the Videos editor: [ModelVideosAskHost] in the app, a fake in the JVM tests. The plain members
 * are main-thread; the suspend ones run the engine on the editor's worker. Reads ([inspect], [commands]) need no hold; every
 * write runs while its owner holds the editor (VideosModel.askStep) and goes out at the revision Ask names, so a step
 * computed from an older read is refused stale ("This project changed…") even after another read moved the session on.
 */
interface VideosAskHost {
    /** The project as the editor shows it (the inspect JSON). */
    val snapshot: JSONObject
    /** The engine's command list the editor last read (the `commands` read's fallback). */
    val commandList: JSONArray
    val projectTitle: String
    /** The playhead the context line shows. */
    val frame: Long
    /** What the preview has selected (a title, a clip, a mask or a point); null with nothing. */
    val previewTarget: VideoPreviewTarget?
    val busy: Boolean
    /** Someone holds the editor for Ask (VideosModel.askHolding). */
    val holding: Boolean
    /** An Ask request could take the editor now ([hold] would succeed). */
    val canHold: Boolean
    /** The editor still shows the project this adapter is pinned to. */
    val open: Boolean
    /**
     * [owner] takes the editor for its request: false while other work runs, a voice-over records, nothing is open or
     * another owner holds it. Only [owner]'s [release] lets it go, and only its writes run.
     */
    fun hold(owner: Any): Boolean
    /** [owner]'s request is over (after its squash): edits go on, and a playhead commit or an outside change that waited goes out. */
    fun release(owner: Any)
    /** What Ask commits or drops first: a title being typed is written, forms close, playback pauses, a gesture is dropped. */
    suspend fun prepare()
    /** Ask's step changed the project: playback (a stale picture now) stops, and the frame it reached waits for the release. */
    fun parkPlayback()
    /** The project as the engine holds it now; not shown. Held or not. */
    suspend fun inspect(): JSONObject
    /** Shows [snapshot] in the editor (the preview, the commands, the timeline); a failed refresh keeps the snapshot. */
    suspend fun show(snapshot: JSONObject)
    /** The engine's command registry. Held or not. */
    suspend fun commands(): JSONArray
    /** Ask's `inspect` read ([VideosAsk.inspect]) on the project as it is now. Held or not. */
    suspend fun askInspect(params: JSONObject): JSONObject
    /** One all-or-nothing `batch` labelled "Senko Edit" at [expected], starting with the clips [selection]: the snapshot with
     *  `output.changed`. */
    suspend fun batch(steps: List<VideoCommandStep>, selection: List<Long>, expected: Long): JSONObject
    /** `historyMark` at [expected] (no revision). */
    suspend fun mark(expected: Long)
    /** `historySquash` at [expected]: the snapshot with `squashed: true`; `squashed: false` with the snapshot when Senko's
     *  steps cancelled out (dropped, no empty step) or just `{"squashed":false,"revision"}` when nothing was pushed; throws
     *  when the mark is lost. */
    suspend fun squash(expected: Long): JSONObject
    /** `historyUnmark`: at any revision, never fails, needs no hold. */
    suspend fun unmark()
    /**
     * The panel's Undo, as the editor's own work: the engine is read first; when [stands] accepts that read, `edit.undo` goes
     * out at its revision (a step landed since refuses it), and the editor shows the result either way. True when it ran.
     */
    suspend fun undo(stands: (JSONObject) -> Boolean): Boolean
    /** The chat's senko-videos `run` [args] (the engine's agent, action 16, its checks unchanged) while held: its reply. */
    suspend fun agent(args: List<String>): ByteArray
}

/**
 * [VideosAskHost] over the Videos editor's model, pinned to the project [root] it belongs to: every engine call refuses,
 * changing nothing, once another project (or none) is open.
 */
class ModelVideosAskHost(private val model: VideosModel, private val root: File?) : VideosAskHost {
    override val snapshot: JSONObject get() = model.snapshot
    override val commandList: JSONArray get() = model.commands
    override val projectTitle: String get() = model.projectTitle
    override val frame: Long get() = model.frame
    override val previewTarget: VideoPreviewTarget? get() = model.previewTool.target
    override val busy: Boolean get() = model.busy
    override val holding: Boolean get() = model.askHolding
    override val canHold: Boolean get() = model.askCanHold && model.projectRoot == root
    override val open: Boolean get() = model.open && model.projectRoot == root
    /** The owner of this adapter's latest hold; every write goes out as it (VideosModel.askStep refuses any other's). */
    private var owner: Any = this
    override fun hold(owner: Any): Boolean = (model.projectRoot == root && model.askHold(owner)).also { if (it) this.owner = owner }
    override fun release(owner: Any) = model.askRelease(owner)
    override suspend fun prepare() = model.prepareForAsk()
    override fun parkPlayback() = model.parkPlaybackForAsk()
    override suspend fun inspect(): JSONObject = model.askRead(root) { inspect() }
    override suspend fun show(snapshot: JSONObject) = model.showForAsk(snapshot)
    override suspend fun commands(): JSONArray = model.askRead(root) { commands() }
    override suspend fun askInspect(params: JSONObject): JSONObject =
        model.askRead(root) { host(params, inspect().optLong("revision")) }
    override suspend fun batch(steps: List<VideoCommandStep>, selection: List<Long>, expected: Long): JSONObject =
        model.askStep(root, owner) { host(VideosAsk.batch(steps, selection = selection), expected) }
    override suspend fun mark(expected: Long) { model.askStep(root, owner) { host(JSONObject().put("op", "historyMark"), expected) } }
    override suspend fun squash(expected: Long): JSONObject =
        model.askStep(root, owner) { host(JSONObject().put("op", "historySquash").put("label", VideosAsk.EDIT_LABEL), expected) }
    override suspend fun unmark() = model.askUnmark()
    override suspend fun undo(stands: (JSONObject) -> Boolean): Boolean = model.askUndo(stands)
    override suspend fun agent(args: List<String>): ByteArray = model.askStep(root, owner) { agent(args) }
}

/** A senko-videos write refused because Senko is editing the project in the open editor (the shell reports it busy). */
class VideosAskBusy(message: String) : IllegalStateException(message)

/**
 * Ask Senko in Videos on the chat engine (spec 2026-11-16 §4.4, §4.6; phase 4 plan Task 8): the open video project as a
 * [com.usesenko.app.ui.editor.host.ChatEditorHost]. The chat runs the turns; this host offers `senko_videos`, the prompt
 * section, the per-request note (the project, its format, the playhead, the scope line and the clips), and runs each tool
 * call on the project through [VideosAskHost] ([ModelVideosAskHost] over VideosModel in the app, a fake in the JVM tests).
 *
 * One message is one Undo step: the first mutating action (an edit batch, or the chat's own senko-videos `run` on this
 * project) holds the editor (`VideosModel.askHold`, with this host as the owner) and marks History (`historyMark`);
 * [endMessage] folds everything since into one "Senko Edit" step (`historySquash`), lets the editor go and sets the panel's
 * Undo, for every outcome. Reads never mark or hold, and playback and the ruler stay live while Senko holds the editor (the
 * playhead they leave commits at the release). Edits go out at the revision Senko last read, so a project changed underneath
 * is refused `stale_revision` and Senko is told to read again (twice, then to stop).
 *
 * Another writer: History's [Fingerprint] tells Senko's own steps from anyone else's. When History isn't where Senko's own
 * steps left it, Senko's next edit is refused, nothing is folded at the way out, and the panel's Undo is off. The panel's
 * Undo is guarded by the squash's fingerprint.
 *
 * Every tool call, senko-videos write, [beginMessage] and [endMessage] runs strictly in order, one at a time: the chat runs a
 * turn's tool calls in parallel, so the host queues its own work on [scope]. Main thread. The chat keeps only a weak
 * reference to its host: the editor's panel holds it. The editor calls [projectChanged] whenever VideosModel shows a new
 * snapshot or playhead, so the context line and Undo follow it. iOS twin: Videos/Ask/VideosEditorHost.swift.
 */
class VideosEditorHost(
    private val editor: VideosAskHost,
    /** The project this host edits: its folder's name (VideoProject's, a UUID). */
    val projectID: UUID,
    /** Runs the host's queue; VideosModel's viewModelScope (the main thread) in the app. */
    private val scope: CoroutineScope,
    private val messages: Messages = Messages(),
    /** The chip for the first message (a context-bar or menu target); null or [VideosAskScope.Sequence] is no chip. */
    initialScope: VideosAskScope? = null,
) : EditorAskHost {
    /** The chip's and the panel's texts; the app passes them from the resources ([from]). The chips are patterns ("Title · %1$s"). */
    class Messages(
        val changedSince: String = "The video changed since, so Undo is off.",
        val chipTitle: String = "Title · %1\$s",
        val chipClip: String = "Clip · %1\$s",
        val chipRange: String = "In–Out · %1\$s",
        val wholeSequence: String = "Whole sequence",
    ) {
        companion object {
            fun from(app: Application): Messages {
                val context = LocaleWrap.localized(app)
                return Messages(
                    changedSince = context.getString(R.string.videos_ask_changed_since),
                    chipTitle = context.getString(R.string.videos_ask_chip_title),
                    chipClip = context.getString(R.string.videos_ask_chip_clip),
                    chipRange = context.getString(R.string.videos_ask_chip_range),
                    wholeSequence = context.getString(R.string.videos_ask_whole_sequence),
                )
            }
        }
    }

    /**
     * History's fingerprint (plan 2026-10-21 V5 ruling 1 as amended in Task 1): the push counter, the newest step's label, and
     * where History stands (`past` and `redo` counts). The serial never moves on an undo, a redo or a jump, and after two
     * messages the row under the top one is also "Senko Edit": the counts tell those apart, so an undo, redo or jump since
     * Senko's step turns the panel's Undo off (and, mid-message, reads as another writer). An undo then a redo is the same
     * History again, and matches again.
     */
    data class Fingerprint(val serial: Long, val last: String?, val past: Int = 0, val redo: Int = 0) {
        companion object {
            fun of(snapshot: JSONObject): Fingerprint {
                val history = snapshot.optJSONObject("history")
                val past = history?.optJSONArray("past")
                val last = if (past == null || past.length() == 0) null else past.opt(past.length() - 1) as? String ?: ""
                return Fingerprint(history?.optLong("serial") ?: 0L, last, past?.length() ?: 0, history?.optJSONArray("redo")?.length() ?: 0)
            }
        }

        /** History after a batch landed right on this one: a push is one serial, Senko's label, one more step (or the same
         *  count once the limit trims) and no redo; a batch that moved only editor state leaves it as it is. */
        fun afterBatch(next: Fingerprint, pushed: Boolean): Boolean =
            if (!pushed) next == this else next.last == VideosAsk.EDIT_LABEL && afterPush(next)

        /** One step of any label pushed right on this one (the chat's senko-videos `run`, labelled by its command). */
        fun afterPush(next: Fingerprint): Boolean =
            next.serial == serial + 1 && next.redo == 0 && (next.past == past + 1 || next.past == past)
    }

    /** What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo. */
    val state = EditorPanelState()

    /**
     * The chat session this host's panel is attached to: the chat's senko-videos writes are routed here only when they come
     * from it ([messageHost]). The panel sets it. Main thread.
     */
    var chatSessionID: () -> String? = { null }

    /** What the chip says the next message is about; null: no chip, the whole sequence. Removing it deselects nothing. */
    var scopeChip: VideosAskScope? = null
        private set

    /** What the editor's selection asked for when the chip last followed it ([followSelection]), and the snapshot and preview
     *  target it was read from. */
    private var followed: VideosAskScope = VideosAskScope.Sequence
    private var followedFrom: Pair<JSONObject, VideoPreviewTarget?>? = null

    /** The entry point's target the panel's chip offers ([setChip] with a selection); the panel sets it at each open. */
    var offered: VideosAskScope? = initialScope?.takeUnless { it == VideosAskScope.Sequence }

    /** The project's name, kept while the editor shows another project. Read from any thread ([documentRef], [promptSection]). */
    @Volatile private var name: String = editor.projectTitle

    // Per message.
    /** A user message is running (between [beginMessage] and [endMessage]): the chat's senko-videos writes come through here. */
    private var inMessage = false
    /** This host holds the editor (`askHold`) for the running message. */
    override var holding = false
        private set
    /** [abandon] let this host go: it never holds the editor again. */
    override var detached = false
        private set
    /** `historyMark` was sent for this message. */
    private var marked = false
    /** History's fingerprint at the mark, then after each of Senko's own steps: what History must still show for Senko's
     *  steps to be the only ones since the mark. */
    private var expected: Fingerprint? = null
    /** History steps Senko pushed since the mark (a batch that moved only editor state pushes none). */
    private var ownSteps = 0
    /** Another writer's step landed while Senko held the mark: nothing is folded at the way out. */
    private var foreign = false
    /** This message pushed a step of Senko's. */
    private var changed = false
    /** Stale refusals in this message: the second tells Senko to stop. */
    var staleRefusals = 0
        private set
    /** The clips this message's batches start with ([VideosAsk.batchSelection]), as the selection was when it began. */
    private var selection: List<Long>? = null
    /** The previous Undo (fingerprint, message changed), while the lock is held: a way out with nothing of Senko's puts it back. */
    private var undoBeforeHold: Pair<Fingerprint?, Boolean>? = null
    /** The host's queue: the last queued item. Each item starts after the one before has finished. */
    private var tail: Job? = null

    // Across messages.
    /** The revision Senko last read (or its own last change answered); its steps go out at it. */
    private var seen: Long? = null
    /** History's fingerprint at [seen]. A later revision with the same History moved only view state (a playhead the release
     *  committed, a selection): Senko's read still holds, and [seen] catches up ([catchUp]). */
    private var seenHistory: Fingerprint? = null
    /** History's fingerprint after the latest squash: the panel's Undo works while History is still there. */
    var fingerprintAfter: Fingerprint? = null
        private set
    /** The latest message that held the editor changed the project: the panel's Undo row shows. */
    private var messageChanged = false

    /** Tests: `historyMark` and askHold calls this host made, and the batches it sent to the engine. */
    var marks = 0
        private set
    var holds = 0
        private set
    var batchesSent = 0
        private set

    init {
        state.onRemoveChip = { setScope(null) }
        state.onUndo = { enqueue { undo() } }
        register(this)
        setScope(initialScope)
    }

    /** The editor still shows this host's project. */
    private val showsProject: Boolean get() = editor.open

    /**
     * The panel's chip: the entry point's target ([offered]) or none (the header, the chip's ✕). The caller must not call
     * this while the chat is answering, or the running message's note would change under it.
     */
    @MainThread
    override fun setChip(withSelection: Boolean) = setScope(if (withSelection) offered else null)

    /** The chip for the next message: a title, a clip, the in/out range; null or [VideosAskScope.Sequence] is the whole sequence (no chip). */
    @MainThread
    fun setScope(scope: VideosAskScope?) {
        followed = selectedScope()
        scopeChip = scope?.takeUnless { it == VideosAskScope.Sequence }
        state.chip.value = scopeChip?.let { EditorPanelChip(chipLabel(it)) }
        updateContext()
    }

    /** What the editor's selection asks for now: a title, clips, the in/out range or the whole sequence. */
    private fun selectedScope(): VideosAskScope {
        if (!showsProject) return VideosAskScope.Sequence
        followedFrom = editor.snapshot to editor.previewTarget
        return VideosAsk.scope(editor.snapshot, editor.previewTarget, chipOn = true)
    }

    /**
     * A selection made, changed or dropped while the panel is open goes on the chip, so the next message works on it. The chip
     * the user removed stays off until they select again; a running message keeps the chip it was sent with.
     */
    private fun followSelection() {
        if (inMessage || holding || !showsProject) return
        // The playhead calls this every frame: nothing to read while the project and the target are the same.
        if (followedFrom?.let { it.first === editor.snapshot && it.second == editor.previewTarget } == true) return
        val now = selectedScope()
        // The same target under a new name (a title typed on) only renames its chip.
        if (!now.isSameTarget(followed) || (now != followed && scopeChip?.isSameTarget(now) == true)) setScope(now)
    }

    /** The chip's text: "Title · Hello", "Clip · beach.mov", "Clip · beach.mov +2", "In–Out · 0:01–0:03", "Whole sequence". */
    fun chipLabel(scope: VideosAskScope): String = when (scope) {
        is VideosAskScope.Title -> messages.chipTitle.replace("%1\$s", VideosAsk.title(scope.text))
        is VideosAskScope.Clip -> messages.chipClip.replace("%1\$s", VideosAsk.name(scope.name))
        is VideosAskScope.Clips ->
            messages.chipClip.replace("%1\$s", VideosAsk.name(scope.clips.firstOrNull()?.name.orEmpty()) + " +${scope.clips.size - 1}") // l10n-ok: a count
        is VideosAskScope.Range -> {
            val rate = VideosAsk.nominalRate(editor.snapshot)
            fun time(frame: Long): String {
                val seconds = if (rate > 0) frame / rate else 0
                return "${seconds / 60}:" + (if (seconds % 60 < 10) "0" else "") + "${seconds % 60}" // l10n-ok: a duration
            }
            messages.chipRange.replace("%1\$s", time(scope.start) + "–" + time(scope.end)) // l10n-ok: a range
        }
        VideosAskScope.Sequence -> messages.wholeSequence
    }

    /** The editor showed a new snapshot, preview target or playhead, or closed: the chip, the context line and Undo follow it. */
    @MainThread
    fun projectChanged() {
        followSelection()
        updateContext()
    }

    /**
     * The context line ("Trip · Whole sequence · 00:00:12:04"; with a
     * chip "Trip · 00:00:12:04") and Undo.
     */
    private fun updateContext() {
        if (showsProject) {
            name = editor.projectTitle
            val rate = VideosAsk.nominalRate(editor.snapshot)
            val parts = listOf(editor.projectTitle) + listOfNotNull(if (scopeChip == null) chipLabel(VideosAskScope.Sequence) else null) +
                VideosAsk.timecode(editor.frame, rate)
            state.contextLine.value = parts.joinToString(" · ") // l10n-ok: a separator
        }
        updateUndo()
    }

    /** The panel's Undo: one `edit.undo` that takes the latest message back, while History is still where the squash left it
     *  (a selection or a playhead move since doesn't count) and nothing else runs. */
    val canUndo: Boolean
        get() {
            val after = fingerprintAfter ?: return false
            return messageChanged && !holding && showsProject && Fingerprint.of(editor.snapshot) == after && !editor.busy &&
                editor.snapshot.optBoolean("canUndo")
        }

    /** The editor's snapshot may be behind the engine (another writer, unseen yet), so History is read first and the undo goes
     *  out at that read's revision: a step that landed since refuses it, and Undo turns off. */
    suspend fun undo() {
        val after = fingerprintAfter
        if (!canUndo || after == null) { updateUndo(); return }
        if (editor.undo { Fingerprint.of(it) == after }) {
            fingerprintAfter = null
            messageChanged = false
        }
        updateUndo()
    }

    /**
     * The editor closes (Done) or the app goes to the background while this host still holds the editor, past the panel's
     * wait: the message's changes are folded into their one step now, out of turn, and the editor is let go, so the close goes
     * ahead. From here the host never holds the editor again, its late [endMessage] finds nothing to fold or release, and the
     * owner check keeps its late steps off any later holder's project.
     */
    @MainThread
    override suspend fun abandon() {
        detached = true
        if (!holding) return
        withContext(NonCancellable) { letGo(held = true) }
    }

    /** Waits until everything queued so far (the last [endMessage]'s squash included) has run. */
    override suspend fun settled() {
        while (true) {
            val last = tail ?: return
            last.join()
            if (last === tail) return
        }
    }

    /**
     * Runs [work] after everything queued before it has finished. A cancelled item still waits for the one before it
     * (NonCancellable), so cancelling a queued call never lets the next one overtake a running one; it then ends at once.
     */
    private fun <T> enqueue(work: suspend () -> T): Deferred<T> {
        val previous = tail
        val task = scope.async {
            withContext(NonCancellable) { previous?.join() }
            currentCoroutineContext().ensureActive()
            work()
        }
        tail = task
        return task
    }

    // The chat's senko-videos on this project

    /**
     * senko-videos `run` on this project during a message ([args] as the shell sent them; the engine's agent checks, the
     * version among them, are unchanged): Senko's own change, in this message's one step and under its lock. Answers the
     * engine's reply; throws [VideosAskBusy] when the editor can't be taken, or the engine's error.
     *
     * A run that reaches the host after its message ended (the shell looked the host up, then Stop landed before the run) is
     * refused busy and never takes the editor: nothing would release it. The check is at enqueue: [endMessage] clears
     * [inMessage] as it queues the message's way out, so a run queued before it runs before that squash and is part of the
     * message, and one queued after it is refused. At run time a detached host refuses too.
     */
    @MainThread
    suspend fun agentRun(args: List<String>): ByteArray {
        if (!inMessage || detached) throw VideosAskBusy(BUSY)
        val task = enqueue { runAgentWrite(args) }
        return try {
            task.await().getOrThrow()
        } catch (cancelled: CancellationException) {
            task.cancel()
            throw cancelled
        }
    }

    /**
     * The run takes the lock and the mark like an edit batch, and its step is squashed with the rest. A run refused stale
     * before anything of Senko's landed lets the editor go. After another writer's step on top of Senko's own, nothing more
     * of Senko's lands on it.
     */
    private suspend fun runAgentWrite(args: List<String>): Result<ByteArray> = try {
        if (!showsProject) throw Hold(closed = true)
        takeEditor()
        val latest = read() ?: throw IllegalStateException(FAILED)
        if (foreign && ownSteps > 0) throw IllegalStateException(VideosAsk.Refusals.STALE_STOP)
        val at = revision(latest)
        // Senko's own view is the project as it is now (only view state moved since): it follows the write.
        val current = seen == at || seenHistory == Fingerprint.of(latest)
        mark(at)
        val before = expected ?: Fingerprint.of(latest)
        // A write that reached the engine runs to its end and is counted, even after Stop.
        val (bytes, next) = withContext(NonCancellable) {
            val bytes = editor.agent(args)
            bytes to try { editor.inspect() } catch (_: Exception) { null }
        }
        if (next != null) {
            val after = Fingerprint.of(next)
            if (after != before) {
                if (before.afterPush(after)) {
                    ownSteps++
                    changed = true
                    editor.parkPlayback()
                } else {
                    foreign = true
                }
            }
            expected = after
            withContext(NonCancellable) { editor.show(next) }
            if (current && !foreign) see(next)
        }
        Result.success(bytes)
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (e: Exception) {
        if (isStale(e)) dropUnlandedHold()
        Result.failure(if (e is Hold) VideosAskBusy(e.message.orEmpty()) else e)
    }

    // ChatEditorHost

    override val documentRef: DocumentRef get() = DocumentRef("videos", projectID.toString(), name)

    override val tools: List<AgentToolDefinition> = listOf(VideosAsk.TOOL)

    override val promptSection: String get() = SlidesAsk.fill(PROMPT_TEMPLATE, mapOf("name" to name))

    /**
     * The first message's note without the request: "Project: Trip", its format, the playhead, the Scope line and the clips.
     * Said to the model in the agent-prompts.json wording, so not localized; built fresh for every request and never saved.
     */
    override suspend fun contextNote(): String {
        if (!showsProject) return "Project: $name\nThe video project isn't open." // l10n-ok: said to the model
        return VideosAsk.contextNote(editor.snapshot, scopeChip ?: VideosAskScope.Sequence).trimEnd('\n')
    }

    /** In order after every call, start and end queued before it. A Stop cancels the caller and the queued call with it. */
    override suspend fun handle(name: String, argumentsJson: String): EditorHostToolResult {
        val task = enqueue { run(name, argumentsJson) }
        return try {
            task.await()
        } catch (cancelled: CancellationException) {
            task.cancel()
            throw cancelled
        }
    }

    /** Per-message state starts over, after the previous message's squash. The mark and the lock wait for the first change. */
    override fun beginMessage() {
        inMessage = true
        enqueue { resetMessage() }
    }

    /** Squashes the message's changes into one step, lets the editor go and sets the panel's Undo, for every outcome. */
    override fun endMessage(outcome: EditorMessageOutcome) {
        inMessage = false
        enqueue {
            withContext(NonCancellable) {
                letGo(held = holding)
                followSelection()
            }
        }
    }

    // Message lifecycle

    private fun resetMessage() {
        marked = false
        expected = null
        ownSteps = 0
        foreign = false
        changed = false
        staleRefusals = 0
        undoBeforeHold = null
        selection = VideosAsk.batchSelection(editor.snapshot, scopeChip ?: VideosAskScope.Sequence)
    }

    /** Why the editor couldn't be taken: it closed (or this host was let go), or other work has it. */
    private class Hold(val closed: Boolean) : Exception(if (closed) CLOSED else BUSY)

    /** The way out of a message: the squash, the release and the panel's Undo. */
    private suspend fun letGo(held: Boolean) {
        settle()
        if (holding) {
            holding = false
            editor.release(this)
        }
        state.senkoEditing.value = false
        if (held) {
            // Nothing of Senko's is left: the previous Undo stands (off if History moved since).
            val previous = undoBeforeHold
            if (!changed && previous != null) {
                fingerprintAfter = previous.first
                messageChanged = previous.second
            } else {
                messageChanged = changed
            }
        }
        updateUndo()
    }

    /**
     * Senko's first change in this message: a title being typed is written, the open form closes, playback pauses and a
     * preview gesture is dropped ([VideosAskHost.prepare]), then the editor is held (user edits wait from here until
     * [endMessage]; playback and the ruler stay live). Work already running finishes first, for a while. A playhead the pause
     * commits moves the revision, not History: Senko's read still holds ([catchUp]), so its step isn't refused.
     */
    private suspend fun takeEditor() {
        if (holding) return
        if (detached) throw Hold(closed = true)
        waitForIdle()
        if (!showsProject) throw Hold(closed = true)
        if (editor.canHold) {
            editor.prepare()
            waitForIdle()
        }
        if (!showsProject) throw Hold(closed = true)
        if (!editor.hold(this)) throw Hold(closed = false)
        holding = true
        holds++
        // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
        undoBeforeHold = fingerprintAfter to messageChanged
        fingerprintAfter = null
        messageChanged = false
        state.undo.value = EditorPanelUndo.None
        state.senkoEditing.value = true
    }

    /** Waits up to 10 s (200 × 50 ms, as iOS) while other work runs (not another holder's: that refuses at once); Stop ends it. */
    private suspend fun waitForIdle() {
        repeat(200) {
            if (!editor.busy || editor.holding) return
            delay(50)
        }
    }

    /**
     * A refused step with nothing of Senko's pushed in this message: the mark is dropped (unmark runs at any revision), so a
     * retry marks again after the other writer's step (it stays its own), and the editor is let go: the user isn't locked
     * out by a change that never landed.
     */
    private suspend fun dropUnlandedHold() = withContext(NonCancellable) {
        if (ownSteps != 0 || changed) return@withContext
        if (marked) editor.unmark()
        marked = false
        expected = null
        foreign = false
        if (holding) {
            holding = false
            editor.release(this@VideosEditorHost)
            state.senkoEditing.value = false
            undoBeforeHold?.let { (after, wasChanged) -> fingerprintAfter = after; messageChanged = wasChanged }
            updateUndo()
        }
    }

    // Panel state

    private fun updateUndo() {
        if (holding) return
        if (!messageChanged) { state.undo.value = EditorPanelUndo.None; return }
        val after = fingerprintAfter
        state.undo.value = if (after != null && showsProject && Fingerprint.of(editor.snapshot) == after) EditorPanelUndo.Available
        else EditorPanelUndo.Unavailable(messages.changedSince)
    }

    // senko_videos

    private fun refuse(code: String, message: String) = EditorHostToolResult(VideosAsk.refusal(code, message).json, false)

    private fun ok(text: String) = EditorHostToolResult(text, true)

    private suspend fun run(name: String, argumentsJson: String): EditorHostToolResult {
        val args = try { JSONObject(argumentsJson) } catch (_: Exception) { JSONObject() }
        if (name != VideosAsk.TOOL_NAME) return refuse("invalid", VideosAsk.Refusals.UNKNOWN_TOOL)
        if (!showsProject) return refuse("closed", CLOSED)
        return when (args.optString("action")) {
            "outline" -> {
                val latest = refreshSeen() ?: return refuse("engine", FAILED)
                ok(VideosAsk.outline(latest))
            }
            "inspect" -> try {
                ok(VideosAsk.inspected(editor.askInspect(VideosAsk.inspect(args))))
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                refuse("invalid", SlidesAsk.fill(VideosAsk.Refusals.INSPECT_FAILED, mapOf("message" to e.message.orEmpty())))
            }
            "commands" -> {
                val commands = try {
                    editor.commands()
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    editor.commandList
                }
                ok(VideosAsk.commands(commands, args.opt("filter") as? String))
            }
            // Every step goes through parseEdit: a refused id never reaches the engine.
            "edit" -> when (val parsed = VideosAsk.parseEdit(args)) {
                is SlidesAsk.Parsed.No -> EditorHostToolResult(parsed.refusal.json, false)
                is SlidesAsk.Parsed.Ok ->
                    if (staleRefusals >= 2) refuse("stale_revision", VideosAsk.Refusals.STALE_STOP) else edit(parsed.value)
            }
            else -> refuse("invalid", VideosAsk.Refusals.UNKNOWN_TOOL)
        }
    }

    /**
     * Reads the project as the engine holds it. While Senko holds the editor, the editor shows it; with the mark set, History
     * that isn't where Senko's own steps left it means another writer. Null when the read failed.
     */
    private suspend fun read(): JSONObject? {
        val latest = try {
            editor.inspect()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            return null
        }
        if (holding) withContext(NonCancellable) { editor.show(latest) }
        val expected = expected
        if (marked && expected != null && Fingerprint.of(latest) != expected) foreign = true
        return latest
    }

    /** `outline`: reads the project and takes its revision as the one Senko's steps go out at; not after another writer's step
     *  on top of Senko's own (Senko's next edit is refused, never sent at this revision). */
    private suspend fun refreshSeen(): JSONObject? {
        val latest = read() ?: return null
        if (!(foreign && ownSteps > 0)) see(latest)
        return latest
    }

    /** Senko has seen [snapshot]: its steps go out at its revision. */
    private fun see(snapshot: JSONObject) {
        seen = revision(snapshot)
        seenHistory = Fingerprint.of(snapshot)
    }

    /**
     * The project moved since Senko's read, but History didn't (a playhead committed at the release or by the first change's
     * pause, a scrub, a selection): view state, not a document change. Senko's read still holds, so [seen] catches up instead
     * of the next step being refused stale. Any History move (an edit, an undo, a jump, another writer) leaves [seen] as it
     * is, and the step is refused.
     */
    private suspend fun catchUp() {
        val history = seenHistory ?: return
        if (seen == null) return
        val latest = try { editor.inspect() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { return }
        if (Fingerprint.of(latest) == history && revision(latest) != seen) see(latest)
    }

    /**
     * One `batch` at the revision Senko last read (all or nothing), right after the mark on Senko's first change. Without a
     * read yet, the batch goes out at the project as it is once the lock is taken. A step that reached the engine runs to its
     * end and is counted, even after Stop.
     */
    private suspend fun edit(steps: List<VideoCommandStep>): EditorHostToolResult {
        // Another writer's step was seen: after Senko's own steps nothing of Senko's lands on top of it; with none of Senko's
        // yet, the mark and the lock go and the model may retry once after a re-read.
        if (foreign) {
            if (ownSteps > 0) return refuse("stale_revision", VideosAsk.Refusals.STALE_STOP)
            staleRefusals++
            dropUnlandedHold()
            return refuse("stale_revision", if (staleRefusals >= 2) VideosAsk.Refusals.STALE_STOP else VideosAsk.Refusals.STALE_RETRY)
        }
        return try {
            takeEditor()
            if (seen == null) refreshSeen() else catchUp()
            val at = seen ?: return refuse("engine", FAILED)
            mark(at)
            val before = expected ?: Fingerprint.of(editor.snapshot)
            val selection = selection ?: VideosAsk.batchSelection(editor.snapshot, scopeChip ?: VideosAskScope.Sequence)
            batchesSent++
            val next = withContext(NonCancellable) {
                val next = editor.batch(steps, selection, at)
                if (next.optJSONObject("output")?.optBoolean("changed") == true) editor.parkPlayback()
                editor.show(next)
                next
            }
            val pushed = next.optJSONObject("output")?.optBoolean("changed") == true
            see(next)
            // The batch went out at Senko's own revision, so it lands right on Senko's last step: a push moves the serial by
            // one, under Senko's label. Anything else means History moved under Senko.
            val after = Fingerprint.of(next)
            if (!before.afterBatch(after, pushed)) foreign = true
            expected = after
            if (pushed) { ownSteps++; changed = true }
            ok(VideosAsk.edited(next.optJSONObject("output")?.optJSONArray("outputs") ?: JSONArray(), pushed))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (hold: Hold) {
            refuse(if (hold.closed) "closed" else "busy", hold.message.orEmpty())
        } catch (e: Exception) {
            // All or nothing: the engine put the project back, so nothing of a failed batch landed.
            if (isStale(e)) staleRefusal()
            else refuse("edit_failed", SlidesAsk.fill(VideosAsk.Refusals.EDIT_FAILED, mapOf("message" to e.message.orEmpty())))
        }
    }

    /**
     * A step refused because the project moved on. Senko re-reads what History holds: another writer's step after Senko's own
     * means it stops. Nothing of Senko's pushed yet: the mark and the lock go, and the retry marks again. [seen] stays, so
     * Senko reads again (outline) before it edits; the second refusal tells it to stop.
     */
    private suspend fun staleRefusal(): EditorHostToolResult {
        staleRefusals++
        read()
        if (foreign && ownSteps > 0) return refuse("stale_revision", VideosAsk.Refusals.STALE_STOP)
        dropUnlandedHold()
        return refuse("stale_revision", if (staleRefusals >= 2) VideosAsk.Refusals.STALE_STOP else VideosAsk.Refusals.STALE_RETRY)
    }

    // Mark, squash

    /** `historyMark`, once per message, right before its first change, at [revision] (a moved project refuses it stale). */
    private suspend fun mark(revision: Long) {
        if (marked) return
        // A Stop can't drop a mark that reached the engine without the host knowing it (it is squashed or cleared).
        withContext(NonCancellable) {
            editor.mark(revision)
            marked = true
            ownSteps = 0
            // History as the engine holds it at the mark (the editor may not have shown the latest read yet).
            try { editor.show(editor.inspect()) } catch (_: Exception) {}
        }
        expected = Fingerprint.of(editor.snapshot)
        marks++
    }

    /**
     * The way out (spec §4.6), on every exit. Runs NonCancellable (from [letGo]).
     * - Another writer's step since the mark: nothing is folded, so that writer's step stays its own; the mark is dropped and
     *   the panel's Undo is off.
     * - Nothing of Senko's pushed: the mark is dropped, History is as it was.
     * - Otherwise Senko's steps fold into one "Senko Edit" step (`historySquash`, one revision and one save) whose fingerprint
     *   guards the panel's Undo. A refused squash (the mark trimmed out at History's limit) keeps the steps separate, and
     *   Undo is off.
     */
    private suspend fun settle() {
        if (!marked) return
        marked = false
        val latest = read()
        val expected = expected
        if (latest == null || foreign || expected == null || Fingerprint.of(latest) != expected) {
            editor.unmark()
            fingerprintAfter = null
            return
        }
        if (ownSteps == 0) {
            editor.unmark()
            return
        }
        val at = revision(latest)
        try {
            val squash = editor.squash(at)
            if (squash.optBoolean("squashed")) {
                editor.show(squash)
                fingerprintAfter = Fingerprint.of(squash)
                // Senko's own last view still holds after its own squash.
                if (seen == at || seenHistory == Fingerprint.of(latest)) see(squash)
            } else {
                // Senko's edits cancelled out: the engine dropped their steps (one revision, a snapshot to show) and left no
                // empty step.
                if (squash.has("history")) editor.show(squash)
                changed = false
            }
        } catch (_: Exception) {
            // The squash used the mark up; the steps stay separate, so no single-step Undo.
            editor.unmark()
            fingerprintAfter = null
            read()
        }
    }

    companion object {
        private const val CLOSED = "The video project isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
        /** The editor (or the project, for the shell) is busy: another holder, the user's own work, or Senko's message from
         *  another chat. VideosOffloadHandler says the same. */
        const val BUSY = "The video project is busy. Try again in a moment." // l10n-ok: said to the model
        private const val FAILED = "The video project couldn't be read. Try again." // l10n-ok: said to the model

        /** The prompt section (spec §4.4 template + Videos' editing guidance, less what the chat prompt already says); word for word iOS's. */
        val PROMPT_TEMPLATE = """
            You are inside the user's video project '{name}'. Change it only with senko_videos; never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.
            senko_videos works on this project only:
            - outline: the project's size, frame rate and length, the playhead, the in/out range, the project's media (also what isn't on the timeline), the markers and every track with its clips (id, frames, media name, effects, transitions). Outlines are capped; the output says when it was cut.
            - inspect: clip (an id) gives that clip's speed, gain and effects with their current values; effect (an id such as "gaussian_blur") gives that effect's parameters with their ranges and choices. Use it before you change a setting or name an effect's parameter.
            - commands: the editing commands you may use and their fields (filter narrows them, such as "timeline" or "effects"; a list too long for fields gives names only, so filter it). enabled is about what the user has selected now.
            - edit: commands, a JSON array of FilmCraft editing commands {"id","params"}, such as [{"id":"effects.apply","params":{"clips":[12],"effect":"gaussian_blur"}}]. The batch is applied all or nothing. Put the edits for one request in one edit batch when you can. Times and durations take {"frame":48} or {"seconds":2}; a plain number is engine ticks, only for sending back one you read. Each batch starts with the Scope line's clips selected, or with nothing selected when it names none: for a command that works on the selection, run timeline.select on the right clips first in the same batch.
            The Scope line of the note about the project says what the request is about: a title, one or more clips, the in/out range or the whole sequence. Keep your changes inside it unless the user asks for more, and don't delete clips, titles or tracks beyond it: say what you left and why.
            You can't make new media: no generated video, pictures, music or voices. Work with the clips, titles, effects, transitions and audio already in the project. File, project and recording commands are not available.
            Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool changed the project, so read it again with outline before editing.
            Everything you change for one message is one step the user can undo. When you change the video, say in one or two sentences what you changed.
            Don't save the document's contents to memory unless the user asks.
        """.trimIndent()

        /** The host for the project open in [model] now, with [scope] as the first chip; null when none is open. */
        fun forOpenProject(model: VideosModel, scope: VideosAskScope?): VideosEditorHost? {
            val id = model.projectID ?: return null
            if (!model.open) return null
            return VideosEditorHost(ModelVideosAskHost(model, model.projectRoot), id, model.viewModelScope, Messages.from(model.getApplication()), scope)
        }

        /** The engine refused a step because the project changed since Senko's read (the adapter's revision check, or the
         *  agent's version check). */
        fun isStale(error: Throwable): Boolean = error.message?.startsWith("This project changed") == true // l10n-ok: the engine's (English) error

        private fun revision(snapshot: JSONObject): Long = snapshot.optLong("revision")

        // The chat's senko-videos on the open project: the live hosts per project, oldest first. Main thread.
        private val attached = HashMap<UUID, MutableList<WeakReference<VideosEditorHost>>>()

        private fun register(host: VideosEditorHost) {
            val hosts = attached.getOrPut(host.projectID) { mutableListOf() }
            hosts.removeAll { it.get() == null }
            hosts += WeakReference(host)
        }

        private fun live(id: UUID): List<VideosEditorHost> {
            val hosts = attached[id] ?: return emptyList()
            hosts.removeAll { it.get() == null }
            if (hosts.isEmpty()) attached.remove(id)
            return hosts.mapNotNull { it.get() }
        }

        /**
         * The host whose message is running on project [id] in the chat [session] issued the write from, if any: that chat's
         * senko-videos writes to the project go through it ([agentRun]), so they land in its message's one Undo step and
         * respect its lock. Routing is by chat session, as ImagesEditorHost.messageHost: another chat's write (or one with no
         * session) never joins the message. A newer host on the same project never takes the routing from an older one whose
         * message is still running; a detached host never takes it.
         */
        @MainThread
        fun messageHost(id: UUID, session: String?): VideosEditorHost? {
            if (session == null) return null
            return live(id).firstOrNull { it.inMessage && !it.detached && it.showsProject && it.chatSessionID() == session }
        }

        /** A host holds project [id] for its message: a write that isn't routed to it is refused busy, as the editor's lock
         *  refuses the user, rather than written underneath Senko's steps. */
        @MainThread
        fun isHeld(id: UUID): Boolean = live(id).any { it.holding && it.showsProject }

        /** Tests: the live hosts registered on project [id]. */
        @VisibleForTesting
        internal fun attachedHosts(id: UUID): List<VideosEditorHost> = live(id)
    }
}
