package com.usesenko.app.images.ask

import android.app.Application
import androidx.annotation.MainThread
import androidx.annotation.VisibleForTesting
import com.usesenko.app.R
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.decks.ask.SlidesEditorHost
import com.usesenko.app.decks.ask.SlidesImageUnavailable
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.images.ImagesCanvasGeometry
import com.usesenko.app.images.ImagesCrop
import com.usesenko.app.images.ImagesCropFrame
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesRect
import com.usesenko.app.images.cropCanvas
import com.usesenko.app.images.cropDirty
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorAskHost
import com.usesenko.app.ui.editor.panel.EditorPanelChip
import com.usesenko.app.ui.editor.panel.EditorPanelState
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.lang.ref.WeakReference
import java.util.UUID
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/** A step refused because the image moved on (the engine's revision check, status 3). */
class ImagesAskStale(message: String) : IllegalStateException(message)

/**
 * What Ask Senko needs from the Images editor: [ModelImagesAskHost] in the app, a fake in the JVM tests. The plain members
 * are main-thread; the suspend ones run the engine on the editor's worker (ImagesModel.askStep while held, askRead for the
 * reads) and show the image as it is after them.
 */
interface ImagesAskHost {
    /** The active canvas's inspect JSON (ImagesState.document); null when no image is open. */
    val document: JSONObject?
    /** The image's title (its project's); null when no image is open. */
    val title: String?
    /** The image's revision; -1 when none is open. */
    val revision: Long
    val canUndo: Boolean
    /** The frame the user drew with Crop and hasn't applied; null with none. */
    val crop: ImagesCropFrame?
    val busy: Boolean
    /** ImagesModel.close() is running: no Ask may take the image now. */
    val closing: Boolean
    /** An Ask request could take the image now ([hold] would succeed). */
    val canHold: Boolean
    /**
     * [owner] holds the image for a request: false while other work runs, while it closes or with no image open. Only
     * [owner]'s [release] lets it go, and only its steps run: a late step or release from an older host can't touch a newer hold.
     */
    fun hold(owner: Any): Boolean
    /** [owner]'s request is over (after its squash): the image saves once, then user edits go on. */
    suspend fun release(owner: Any)
    /**
     * Ask's temporary selection [channel] stayed on canvas [canvas] (Smart Object contents Senko opened couldn't close): the
     * editor puts the selection back from it and deletes it as soon as that canvas is active again.
     */
    fun leaveChannel(canvas: Long, channel: String)
    /** What Ask commits or drops before it runs: a name being typed is applied, a crop frame dropped, Move's transform committed. */
    suspend fun prepare()
    /** What the Undo drops first, as the editor's Undo: a name being typed, a crop frame, Move's open transform. */
    fun dropDrafts()
    /** The image as it is now (the editor shows it); answers its revision. Held or not. */
    suspend fun refresh(): Long
    /** The engine's command registry (SI_COMMANDS). Held or not. */
    suspend fun commands(): JSONArray
    /** One SI_EDIT batch (all or nothing) at [revision]; [ImagesAskStale] when the image moved on. */
    suspend fun edit(ops: JSONArray, revision: Long): Step
    /** The engine's place of [bytes] named [name] (the layer takes its stem) at [revision]. */
    suspend fun place(bytes: ByteArray, name: String, revision: Long): Step
    /** One SI_RUN command at [revision] (host-only ones included): its result JSON; the image is shown again even when the revision didn't move. */
    suspend fun run(id: String, revision: Long, params: JSONObject = JSONObject()): Pair<JSONObject, Step>
    /** The canvas as Ask Senko sees it, with its measurements; null when it can't be drawn. Held or not. */
    suspend fun look(): ImagesLook?
    /** The active canvas as PNG (the fill's composite). Held or not. */
    suspend fun exportPNG(): ByteArray
    /** The panel's Undo: the image's own `edit.undo` at [expected]; true when it ran without an error. */
    suspend fun undo(expected: Long): Boolean
    /** senko-images' version of the image (ImagesModel.versionForAgent). Held or not. */
    suspend fun agentVersion(): String
    /** The chat's senko-images edit (ImagesModel.editForAgent, its checks unchanged) while held: the revision after it. */
    suspend fun agentEdit(revision: Long, ops: String, version: String): Long
    /** The chat's senko-images place (ImagesModel.placeForAgent) while held: the revision after it. */
    suspend fun agentPlace(revision: Long, name: String, bytes: ByteArray, version: String): Long

    /** A step's own answer, read in the same worker call: the revision after it and the document it left. */
    data class Step(val revision: Long, val document: JSONObject?, /** What each command of an [edit] answered, in order. */ val results: JSONArray? = null)
}

/**
 * [ImagesAskHost] over the Images editor's model, pinned to the image [project] the host belongs to: every engine step
 * refuses, changing nothing, once another image (or none) is open.
 */
class ModelImagesAskHost(private val model: ImagesModel, private val project: UUID) : ImagesAskHost {
    private val state get() = model.state.value.takeIf { it.project?.id == project }
    override val document: JSONObject? get() = state?.document
    override val title: String? get() = state?.project?.title
    override val revision: Long get() = state?.identity?.revision ?: -1
    override val canUndo: Boolean get() = (state?.undo ?: 0) > 0
    override val crop: ImagesCropFrame?
        get() = state?.takeIf { it.cropDirty() }?.let { s -> s.cropCanvas()?.let { (w, h) -> s.crop?.let { ImagesCrop.frame(it, w, h) } } }
    override val busy: Boolean get() = model.state.value.busy
    override val closing: Boolean get() = model.askClosing
    override val canHold: Boolean get() = !model.askClosing && model.askCanHold(project)
    /** The owner of this adapter's latest hold; every step goes out as it (ImagesModel.askStep refuses any other's). */
    private var owner: Any = this
    override fun hold(owner: Any) = model.askHold(project, owner).also { if (it) this.owner = owner }
    override suspend fun release(owner: Any) = model.askRelease(project, owner)
    override fun leaveChannel(canvas: Long, channel: String) = model.askLeaveChannel(project, canvas, channel)
    override suspend fun prepare() = model.prepareForAsk()
    override fun dropDrafts() = model.dropDraftsForAsk()
    // Reads take the image by id and never need the hold (phase 4: the lock waits for Senko's first change).
    override suspend fun refresh(): Long = model.askRead(project) { refresh() }
    override suspend fun commands(): JSONArray = model.askRead(project) { commands() }
    override suspend fun edit(ops: JSONArray, revision: Long): ImagesAskHost.Step = model.askStep(project, owner) { edit(ops, revision) }
    override suspend fun place(bytes: ByteArray, name: String, revision: Long): ImagesAskHost.Step =
        model.askStep(project, owner) { place(bytes, name, revision) }
    override suspend fun run(id: String, revision: Long, params: JSONObject): Pair<JSONObject, ImagesAskHost.Step> =
        model.askStep(project, owner) { run(id, params, revision) }
    override suspend fun look(): ImagesLook? = state?.preview?.let { ImagesLook.render(it) }
    override suspend fun exportPNG(): ByteArray = model.askRead(project) { exportPNG() }
    override suspend fun undo(expected: Long): Boolean = model.askUndo(project, expected)
    override suspend fun agentVersion(): String = model.askRead(project) { agentVersion() }
    override suspend fun agentEdit(revision: Long, ops: String, version: String): Long =
        model.askStep(project, owner) { agentEdit(revision, ops, version) }
    override suspend fun agentPlace(revision: Long, name: String, bytes: ByteArray, version: String): Long =
        model.askStep(project, owner) { agentPlace(revision, name, bytes, version) }
}

/**
 * Ask Senko in Photos on the chat engine (spec 2026-11-16 §4.4, §4.6; phase 4 plan Task 6): the open image as a
 * [com.usesenko.app.ui.editor.host.ChatEditorHost]. The chat runs the turns; this host offers `senko_images` and
 * `senko_picture`, the prompt section, the per-request note (image, canvas, active layer and the chip), and runs each tool
 * call on the image through [ImagesAskHost] ([ModelImagesAskHost] over ImagesModel in the app, a fake in the JVM tests).
 *
 * One message is one Undo step: the first mutating action (an edit batch, a picture, or the chat's own senko-images write
 * to this image) holds the image (`ImagesModel.askHold`, with this host as the owner) and sends `senko.history.mark`;
 * [endMessage] squashes everything since into one "Senko Edit" step (`senko.history.squash`), lets the image go and sets
 * the panel's Undo, for every outcome. Reads never mark or hold. Edits go out at the revision Senko last read, so an image
 * changed underneath is refused `stale_revision` and Senko is told to read again (twice, then to stop). The panel's Undo is
 * guarded by the squash's revision.
 *
 * The selection chip (agent-prompts.json `_selectionRule`): on, Senko sees the selection box and `senko_picture` mode
 * selection fills it; off, the message runs as if nothing is selected: the box is left out, mode selection is refused, and
 * the selection is parked in a temporary alpha channel and deselected before Senko's first change, then put back at the
 * squash, inside it.
 *
 * Every tool call, senko-images write, [beginMessage] and [endMessage] runs strictly in order, one at a time: the chat runs
 * a turn's tool calls in parallel, so the host queues its own work on [scope]. Main thread. iOS twin:
 * Images/Ask/ImagesEditorHost.swift.
 *
 * The chat keeps only a weak reference to its host: the editor holds this host for as long as the panel can use it. The
 * editor calls [imageChanged] whenever ImagesModel publishes a new state, so the context line and Undo follow it.
 */
class ImagesEditorHost(
    private val editor: ImagesAskHost,
    /** The image this host edits: its project id (ImageProject.id, the `.pcraft` file's name). */
    val projectID: UUID,
    /** Where senko_picture's pictures come from (the managed senko-image path; a fake in tests). */
    private val pictures: ImagesPictureGenerator,
    /** Runs the host's queue; ImagesModel's askScope (the main thread) in the app. */
    private val scope: CoroutineScope,
    private val messages: Messages = Messages(),
    /** The fill's pixel work ([BitmapImagesFillRaster]; a fake on the JVM). */
    private val raster: ImagesFillRaster = BitmapImagesFillRaster,
    /** Where the raster work runs: off the main thread (the JVM tests run it in place). */
    private val work: CoroutineContext = Dispatchers.Default,
) : EditorAskHost {
    /** The image open in [model] now; throws when none is open ([forOpenProject] answers null instead). */
    constructor(model: ImagesModel, pictures: ImagesPictureGenerator) : this(
        ModelImagesAskHost(model, checkNotNull(model.state.value.project) { "Open an image first." }.id), // l10n-ok: never shown (forOpenProject checks first)
        model.state.value.project!!.id, pictures, model.askScope, Messages.from(model.application),
    )

    /** The panel's and the chip's texts and the new layers' names; the app passes them from the resources ([from]). */
    class Messages(
        val changedSince: String = "The image changed since, so Undo is off.",
        val chip: (width: Int, height: Int) -> String = { width, height -> "Selection · $width × $height px" },
        val pictureLayer: String = "Senko picture",
        val fillLayer: String = "Senko fill",
    ) {
        companion object {
            fun from(app: Application): Messages {
                val context = LocaleWrap.localized(app)
                return Messages(
                    changedSince = context.getString(R.string.images_ask_changed_since),
                    chip = { width, height -> context.getString(R.string.images_ask_selection, width, height) },
                    pictureLayer = context.getString(R.string.images_ask_picture_layer),
                    fillLayer = context.getString(R.string.images_ask_fill_layer),
                )
            }
        }
    }

    /** What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo. */
    val state = EditorPanelState()

    /**
     * The chat session this host's panel is attached to: the chat's senko-images writes are routed here only when they
     * come from it ([messageHost]). The panel sets it. Main thread.
     */
    var chatSessionID: () -> String? = { null }

    /** The image's name, kept while the editor shows another image. Read from any thread ([documentRef], [promptSection]). */
    @Volatile private var name: String = editor.title.orEmpty()

    // Per message.
    /** A user message is running (between [beginMessage] and [endMessage]): the chat's senko-images writes come through here. */
    private var inMessage = false
    /** The selection box the chip last followed: only a selection that changed since brings the chip back. */
    private var chipBox: List<Int>? = null
    /** Chip off: the selection there is now is one Senko made in this message, so it may read and fill it. */
    private var ownSelection = false
    /** The crop frame (and its canvas size) the user had drawn when Senko's first change dropped it: the note keeps giving it. */
    private var askedCrop: Pair<ImagesCropFrame, Pair<Int, Int>>? = null
    /** This host holds the image (`askHold`) for the running message. */
    override var holding = false
        private set
    /** [abandon] let this host go: it never holds an image again (a picture that ignored Stop can't take it once idle). */
    override var detached = false
        private set
    /** `senko.history.mark` was sent for this message. */
    private var marked = false
    /** The revision the mark answered at, and the canvas it was set on (a squash must run on that canvas). */
    private var markRevision: Long? = null
    private var markCanvas: Long? = null
    /**
     * Senko's own History steps since the mark: with nothing of Senko's left at the way out, that many Undos go back to the
     * mark. Counted rather than read from History's length, which stops growing once History is trimmed at its limit.
     */
    private var ownSteps = 0
    /** Another writer's step landed between two of Senko's (seen at a re-read): that step stays its own at the way out. */
    private var interleaved = false
    /** The image's revision after this message's last step of Senko's: the squash's expected revision. */
    private var lastChange: Long? = null
    /** A step of Senko's with an undo step landed: a stale refusal after it doesn't mark again at the retry. */
    private var undoLanded = false
    /** This message changed the image (what Senko made is still there). */
    private var changed = false
    private var staleRefusals = 0
    /** A picture whose place was refused stale: the retry with the same prompt, mode, quality and fill plan places these bytes. */
    private class Kept(val prompt: String, val mode: String, val quality: String, val plan: ImagesAsk.FillPlan?, val bytes: ByteArray)
    private var keptPicture: Kept? = null
    /** Chip off with a selection: Senko's first change first parks the selection (in a temporary channel) and deselects. */
    private var deselectPending = false
    /** The alpha channel the user's selection is parked in (chip off); put back and deleted at the squash. */
    private var savedSelection: String? = null
    /** The previous Undo (revision, message changed), while the lock is held: a way out with nothing of Senko's puts it back. */
    private var undoBeforeHold: Pair<Long?, Boolean>? = null
    /** The host's queue: the last queued item. Each item starts after the one before has finished. */
    private var tail: Job? = null

    // Across messages.
    /** The revision Senko last read (or its own last change answered); its steps go out at it. */
    private var seen: Long? = null
    /** The image's revision after the latest squash: the panel's Undo works while the image is still at it. */
    var revisionAfter: Long? = null
        private set
    /** The latest message that held the image changed it: the "Updated by Senko" row shows. */
    private var messageChanged = false

    /** Tests: `senko.history.mark` and askHold calls this host made. */
    var marks = 0
        private set
    var holds = 0
        private set
    /** Tests only: runs after a picture is placed and before its mask (a failure there must leave no layer). */
    @VisibleForTesting internal var testAfterPlace: (suspend () -> Unit)? = null
    /** Tests only: runs right before a picture is placed (a failure there, after the chip-off park, leaves no step). */
    @VisibleForTesting internal var testBeforePlace: (suspend () -> Unit)? = null
    /** Tests only: runs right after the mark landed (another writer there makes Senko's step stale with a mark set). */
    @VisibleForTesting internal var testAfterMark: (suspend () -> Unit)? = null
    /** Tests only: putting the user's selection back fails (its temporary channel must still go). */
    @VisibleForTesting internal var testFailRestore = false

    init {
        state.onRemoveChip = { setChip(withSelection = false) }
        state.onUndo = { enqueue { undo() } }
        register(this)
        chipBox = selectionBox()
        imageChanged()
    }

    /** The editor still shows this host's image and isn't closing it. */
    private val showsImage: Boolean get() = !editor.closing && editor.document != null
    private val revision: Long get() = editor.revision

    /** The image has a selection, and the chip is on or Senko made it in this message: Senko sees the box and may fill it. */
    private val selectionOn: Boolean
        get() = (state.chip.value != null || ownSelection) && editor.document?.optBoolean("hasSelection") == true

    /**
     * The chip for the next message: the image's selection now (the panel's entry points, a selection made while the panel
     * is open), or none (the chip's ✕).
     * The caller must not call this while the chat is answering, or the running message's note would change under it.
     */
    @MainThread
    override fun setChip(withSelection: Boolean) {
        chipBox = selectionBox()
        val label = if (withSelection && showsImage) chipLabel(editor.document) else null
        state.chip.value = label?.let { EditorPanelChip(it) }
    }

    private fun selectionBox(): List<Int>? {
        val document = editor.document
        if (!showsImage || document == null || !document.optBoolean("hasSelection")) return null
        return ImagesAsk.bounds(document)?.toList()
    }

    /**
     * A selection made, changed or dropped while the panel is open goes on the chip, so the next message works on it. The
     * chip the user removed stays off until they select again; a running message keeps the chip it was sent with.
     */
    private fun followSelection() {
        if (!inMessage && !holding && selectionBox() != chipBox) setChip(withSelection = true)
    }

    /** "Selection · 40 × 30 px": the chip for the image's selection; null without one. */
    private fun chipLabel(document: JSONObject?): String? {
        if (document == null || !document.optBoolean("hasSelection")) return null
        val box = ImagesAsk.bounds(document) ?: return null
        return messages.chip(box[2], box[3])
    }

    /** The editor published a new state: the panel's context line (the active layer) and Undo follow it. Main thread. */
    @MainThread
    fun imageChanged() {
        if (showsImage) {
            state.contextLine.value = active(editor.document)?.optString("name").orEmpty()
            editor.title?.let { name = it }
        }
        followSelection()
        updateUndo()
    }

    /** The panel's Undo: one `edit.undo` at the squash's revision, which takes the latest message back, while nothing changed since. */
    val canUndo: Boolean
        get() {
            val after = revisionAfter ?: return false
            return showsImage && !holding && revision == after && !editor.busy && editor.canUndo
        }

    /** What Undo drops goes first (a name being typed, an unapplied crop frame, Move's open transform), as the editor's own Undo. */
    suspend fun undo() {
        val at = revisionAfter
        if (!canUndo || at == null) { updateUndo(); return }
        editor.dropDrafts()
        if (editor.undo(at) && revision != at) {
            revisionAfter = null
            messageChanged = false
        }
        updateUndo()
    }

    /**
     * The editor closes while this host still holds the image, past the panel's wait (a picture generation that outlives
     * Stop keeps the message from ending): the message's changes are squashed into their one step now, out of turn, the
     * parked selection comes back and the image is let go, so the close goes ahead. From here the host never holds an image
     * again, its late [endMessage] finds nothing to squash or release, and the owner check keeps its late steps off any later
     * holder's image.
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

    // The chat's senko-images on this image

    /**
     * `senko-images edit` on this image during a message (ImagesModel.editForAgent, its checks unchanged): Senko's own
     * change, in this message's one step and under its lock. Throws as the shell reports it: `stale_revision: …`, `busy: …`.
     */
    @MainThread
    suspend fun agentEdit(revision: Long, ops: String, version: String): Long =
        agentWrite(revision, version) { at, current -> editor.agentEdit(at, ops, current) }

    /** `senko-images place` on this image during a message (ImagesModel.placeForAgent), as [agentEdit]. */
    @MainThread
    suspend fun agentPlace(revision: Long, name: String, bytes: ByteArray, version: String): Long =
        agentWrite(revision, version) { at, current -> editor.agentPlace(at, name, bytes, current) }

    /**
     * A write that reaches the host after its message ended (the shell looked the host up, then Stop landed before the
     * write) is refused busy and never takes the image: nothing would release it. The check is at enqueue: [endMessage]
     * clears [inMessage] as it queues the message's way out, so a write queued before it runs before that squash and is
     * part of the message, and one queued after it is refused. At run time a detached host refuses too.
     */
    private suspend fun agentWrite(revision: Long, version: String, write: suspend (Long, String) -> Long): Long {
        if (!inMessage || detached) throw IllegalStateException("busy: $BUSY")
        val task = enqueue { runAgentWrite(revision, version, write) }
        return try {
            task.await().getOrThrow()
        } catch (cancelled: CancellationException) {
            task.cancel()
            throw cancelled
        }
    }

    /**
     * The write takes the lock and the mark like an edit batch, and its step is squashed with the rest. Chip off with a
     * selection, the selection is parked first, in its own step, as before a picture (_selectionRule). The mark and the park
     * are the host's own steps: a write that read the image just before them goes out at the image after them (nothing
     * else can land in between, the image is held); a write that read an older image is refused stale as before. A write
     * refused stale before anything of Senko's landed lets the image go.
     */
    private suspend fun runAgentWrite(expected: Long, expectedVersion: String, write: suspend (Long, String) -> Long): Result<Long> = try {
        if (detached) throw Hold(closed = false)
        if (!showsImage) throw Hold(closed = true)
        takeImage()
        refreshImage()
        val base = revision
        val baseVersion = editor.agentVersion()
        var at = mark(base)
        if (deselectPending) {
            val channel = temporaryChannel()
            at = withContext(NonCancellable) { editor.edit(saveAndDeselect(channel), at) }.revision
            savedSelection = channel
            deselectPending = false
            ownSteps++
            lastChange = at
            undoLanded = true
            if (seen == base) seen = at
        }
        var goesOut = expected to expectedVersion
        if (at != base && expected == base && expectedVersion == baseVersion) goesOut = at to editor.agentVersion()
        val next = withContext(NonCancellable) { write(goesOut.first, goesOut.second) }
        ownSteps++
        if (seen == at) seen = next
        changed = true
        undoLanded = true
        lastChange = next
        Result.success(next)
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (e: Exception) {
        if (isStale(e)) dropUnlandedHold()
        Result.failure(
            when {
                e is Hold && e.closed -> IllegalStateException(NOT_OPEN)
                e is Hold -> IllegalStateException("busy: $BUSY")
                isStale(e) && e.message?.startsWith("stale_revision") != true -> IllegalArgumentException("stale_revision: inspect again before editing.")
                else -> e
            },
        )
    }

    // ChatEditorHost

    override val documentRef: DocumentRef get() = DocumentRef("photos", projectID.toString(), name)

    override val tools: List<AgentToolDefinition> = listOf(ImagesAsk.TOOL, ImagesAsk.PICTURE_TOOL)

    override val promptSection: String get() = SlidesAsk.fill(PROMPT_TEMPLATE, mapOf("name" to name))

    /**
     * "Image: Beach, 4032x3024 px", the active layer and, with the chip, the selection. Said to the model in the
     * agent-prompts.json wording, so not localized (the chip's label is the user's); built fresh for every request.
     */
    override suspend fun contextNote(): String {
        val name = name
        val document = editor.document
        if (!showsImage || document == null) return "Image: $name\nThe image isn't open." // l10n-ok: said to the model
        val lines = mutableListOf(
            line(ImagesAsk.IMAGE_LINE, mapOf("name" to SlidesAsk.cut(document.optString("name"), ImagesAsk.NAME_CAP),
                "width" to document.optInt("width").toString(), "height" to document.optInt("height").toString())),
        )
        active(document)?.let { lines += line(ImagesAsk.ACTIVE_LINE, mapOf("layer" to ImagesAsk.item(it))) }
        val chip = state.chip.value
        val box = ImagesAsk.bounds(document)
        if (chip != null && document.optBoolean("hasSelection") && box != null) {
            lines += "Selected: ${chip.label}" // l10n-ok: said to the model
            lines += line(ImagesAsk.SELECTION_LINE, mapOf("x" to "${box[0]}", "y" to "${box[1]}", "width" to "${box[2]}", "height" to "${box[3]}"))
        }
        // The canvas still has the size the frame was drawn on: once Senko cropped, the frame means nothing.
        val size = document.optInt("width") to document.optInt("height")
        (editor.crop ?: askedCrop?.takeIf { it.second == size }?.first)?.let { crop ->
            lines += line(ImagesAsk.CROP_LINE, mapOf("x" to "${crop.x}", "y" to "${crop.y}", "width" to "${crop.width}", "height" to "${crop.height}",
                "angle" to "${crop.angle}"))
        }
        return lines.joinToString("\n")
    }

    private fun line(template: String, values: Map<String, String>) = SlidesAsk.fill(template, values).trim('\n')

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
        followSelection()
        inMessage = true
        enqueue { resetMessage() }
    }

    /** Squashes the message's changes into one step, lets the image go and sets the panel's Undo, for every outcome. */
    override fun endMessage(outcome: EditorMessageOutcome) {
        inMessage = false
        enqueue { withContext(NonCancellable) { letGo(held = holding); ownSelection = false; askedCrop = null; followSelection() } }
    }

    // Message lifecycle

    private fun resetMessage() {
        marked = false
        markRevision = null
        markCanvas = null
        ownSteps = 0
        interleaved = false
        lastChange = null
        undoLanded = false
        changed = false
        staleRefusals = 0
        keptPicture = null
        deselectPending = false
        savedSelection = null
        undoBeforeHold = null
        ownSelection = false
        askedCrop = null
    }

    /** Why the image couldn't be taken: it closed (or this host was let go), or other work has it. */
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
            // Nothing of Senko's is left: the previous Undo stands (off if the image moved since).
            val previous = undoBeforeHold
            if (!changed && previous != null) {
                revisionAfter = previous.first
                messageChanged = previous.second
            } else {
                messageChanged = changed
            }
        }
        updateUndo()
    }

    /**
     * Senko's first change in this message: what Undo would drop is applied or dropped first (a name being typed, a crop
     * frame, Move's open transform), then the image is held (user edits wait from here until [endMessage]). A task already
     * running (an autosave, the user's command) finishes first, for a while. Throws [Hold] when the image can't be taken.
     */
    private suspend fun takeImage() {
        if (holding) return
        if (detached) throw Hold(closed = true)
        waitForIdle()
        if (!showsImage) throw Hold(closed = true)
        if (editor.canHold) {
            val canvas = editor.document?.let { it.optInt("width") to it.optInt("height") }
            editor.crop?.let { crop -> if (canvas != null) askedCrop = crop to canvas }
            editor.prepare()
            waitForIdle()
        }
        if (!showsImage) throw Hold(closed = true)
        if (!editor.hold(this)) throw Hold(closed = false)
        holding = true
        holds++
        // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
        undoBeforeHold = revisionAfter to messageChanged
        revisionAfter = null
        messageChanged = false
        state.undo.value = EditorPanelUndo.None
        state.senkoEditing.value = true
        // Chip off: the selection is parked before Senko's first change (_selectionRule).
        deselectPending = savedSelection == null && !selectionOn && editor.document?.optBoolean("hasSelection") == true
    }

    /** Waits up to 10 s (200 × 50 ms, as iOS) while other work runs; Stop and a closing editor end it. */
    private suspend fun waitForIdle() {
        repeat(200) {
            if (!editor.busy || editor.closing) return
            delay(50)
        }
    }

    /**
     * A refused step with nothing of Senko's landed in this message: the mark is dropped (best effort; unmark is accepted at
     * any revision and never moves it), so a retry marks again after the other writer's step (it stays its own), and the
     * image is let go: the user isn't locked out by a change that never landed.
     */
    private suspend fun dropUnlandedHold() = withContext(NonCancellable) {
        if (undoLanded) return@withContext
        if (marked) unmark()
        marked = false
        lastChange = null
        if (holding) {
            holding = false
            editor.release(this@ImagesEditorHost)
            state.senkoEditing.value = false
            undoBeforeHold?.let { (after, wasChanged) -> revisionAfter = after; messageChanged = wasChanged }
            updateUndo()
        }
    }

    private suspend fun unmark() {
        try { editor.run(UNMARK, revision) } catch (_: Exception) {}
    }

    // Panel state

    private fun updateUndo() {
        if (holding) return
        if (!messageChanged) { state.undo.value = EditorPanelUndo.None; return }
        val after = revisionAfter
        state.undo.value = if (after != null && showsImage && revision == after) EditorPanelUndo.Available
        else EditorPanelUndo.Unavailable(messages.changedSince)
    }

    // senko_images

    private fun refuse(code: String, message: String) = EditorHostToolResult(ImagesAsk.refusal(code, message).json, false)

    private fun refuse(hold: Hold) = refuse(if (hold.closed) "closed" else "busy", hold.message.orEmpty())

    private fun failed(message: String?) =
        refuse("image_failed", SlidesAsk.fill(ImagesAsk.Refusals.IMAGE_FAILED, mapOf("message" to message.orEmpty())))

    private fun ok(text: String, image: ByteArray? = null) = EditorHostToolResult(text, true, image)

    /** [answer] with the photo as it is now: its measurements under `look`, and the picture. Without them when it can't be drawn. */
    private suspend fun showing(answer: JSONObject): EditorHostToolResult {
        val look = try { editor.look() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }
            ?: return ok(SlidesAsk.text(answer))
        answer.put("look", JSONObject(look.measurements))
        return EditorHostToolResult(SlidesAsk.text(answer), true, look.jpeg, "image/jpeg")
    }

    private suspend fun run(name: String, argumentsJson: String): EditorHostToolResult {
        val args = try { JSONObject(argumentsJson) } catch (_: Exception) { JSONObject() }
        if (!showsImage) return refuse("closed", CLOSED)
        return when (name) {
            ImagesAsk.TOOL_NAME -> images(args)
            ImagesAsk.PICTURE_TOOL_NAME -> picture(args)
            else -> refuse("invalid", ImagesAsk.Refusals.UNKNOWN_TOOL)
        }
    }

    /** Reads the revision Senko's steps go out at, and shows the image as it is now (`outline`). */
    private suspend fun refreshSeen() {
        seen = try { editor.refresh() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { return }
        noteInterleaving()
    }

    /** The image as it is now, without moving what Senko has seen. */
    private suspend fun refreshImage() {
        try { editor.refresh() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) {}
        noteInterleaving()
    }

    /** With the mark set, an image that isn't at Senko's own last step moved through another writer: that step stays its own. */
    private fun noteInterleaving() {
        if (marked && revision != (lastChange ?: markRevision)) interleaved = true
    }

    private suspend fun images(args: JSONObject): EditorHostToolResult = try {
        when (args.optString("action")) {
            "look" -> {
                refreshSeen()
                val document = editor.document ?: throw Hold(closed = true)
                showing(JSONObject().put("width", document.optInt("width")).put("height", document.optInt("height")))
            }
            "outline" -> {
                refreshSeen()
                val document = editor.document ?: throw Hold(closed = true)
                ok(ImagesAsk.outline(document, selectionOn))
            }
            "commands" -> ok(ImagesAsk.commandList(editor.commands(), args.opt("filter") as? String))
            "edit" -> when (val parsed = ImagesAsk.commands(args.opt("commands"))) {
                is SlidesAsk.Parsed.No -> EditorHostToolResult(parsed.refusal.json, false)
                is SlidesAsk.Parsed.Ok ->
                    if (staleRefusals >= 2) refuse("stale_revision", ImagesAsk.Refusals.STALE_STOP) else edit(parsed.value)
            }
            else -> refuse("invalid", ImagesAsk.Refusals.UNKNOWN_TOOL)
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (hold: Hold) {
        refuse(hold)
    } catch (e: Exception) {
        refuse("engine", e.message.orEmpty())
    }

    /**
     * One edit batch at the revision Senko last read (SI_EDIT, all or nothing; the engine's agent policy checks each
     * command). With the chip off and a selection, Senko's first batch parks the selection and deselects first, in the same
     * batch, so a refused batch leaves the selection as it was. Without a read yet, the batch goes out at the image as it is
     * once the lock is taken. A step that reached the editor runs to its end and is counted, even after Stop.
     */
    private suspend fun edit(ops: JSONArray): EditorHostToolResult = try {
        takeImage()
        if (seen == null) refreshSeen()
        val start = seen ?: throw Hold(closed = true)
        val at = mark(start)
        val saving = if (deselectPending) temporaryChannel() else null
        val steps = JSONArray()
        saving?.let { channel -> saveAndDeselect(channel).let { first -> for (i in 0 until first.length()) steps.put(first.get(i)) } }
        for (i in 0 until ops.length()) steps.put(ops.get(i))
        val next = withContext(NonCancellable) { editor.edit(steps, at) }
        if (saving != null) { savedSelection = saving; deselectPending = false }
        ownSteps++
        changeLanded(next.revision)
        val document = next.document
        if (document == null) ok("""{"ok":true}""") else {
            // Chip off, the user's own selection is parked by now: one that is there is Senko's.
            ownSelection = state.chip.value == null && document.optBoolean("hasSelection")
            val answer = JSONObject().put("ok", true).put("layers", layers(document).size)
                .put("width", document.optInt("width")).put("height", document.optInt("height"))
            next.results?.let { ImagesAsk.results(it, steps.length() - ops.length()) }?.let { answer.put("results", it) }
            if (document.has("activeLayer") && !document.isNull("activeLayer")) answer.put("activeLayer", document.optLong("activeLayer"))
            if (selectionOn) document.optJSONArray("selectionBounds")?.let { answer.put("selection", it) }
            showing(answer)
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (e: Exception) {
        if (!isStale(e)) throw e
        staleRefusal()
    }

    /**
     * A step refused because the image moved on. Nothing of Senko's landed yet: the mark and the lock go. The editor shows
     * the image as it is now; [seen] stays, so Senko re-reads (outline) before it edits again: never a blind retry.
     */
    private suspend fun staleRefusal(): EditorHostToolResult {
        staleRefusals++
        dropUnlandedHold()
        refreshImage()
        return refuse("stale_revision", if (staleRefusals >= 2) ImagesAsk.Refusals.STALE_STOP else ImagesAsk.Refusals.STALE_RETRY)
    }

    // senko_picture

    /**
     * senko_picture: a new picture (mode new) placed as a "Senko picture" layer, or a selection fill (mode selection): the
     * composite around the selection as the reference, the picture made from it placed as a "Senko fill" layer on the
     * reference's rect, masked to the selection with a feathered edge. The answer is the layer's id and box, with the
     * picture itself as PNG.
     * - The picture is made before the image is held (the user keeps editing meanwhile); a failure adds nothing.
     * - A Stop while the picture is made adds nothing, and the picture is never asked for again.
     * - A place refused stale keeps the picture for the retry; a failure after the place takes it back.
     */
    private suspend fun picture(args: JSONObject): EditorHostToolResult {
        val request = when (val parsed = ImagesAsk.picture(args)) {
            is SlidesAsk.Parsed.No -> return EditorHostToolResult(parsed.refusal.json, false)
            is SlidesAsk.Parsed.Ok -> parsed.value
        }
        if (staleRefusals >= 2) return refuse("stale_revision", ImagesAsk.Refusals.STALE_STOP)
        val document = editor.document ?: return refuse("closed", CLOSED)
        val canvasWidth = document.optInt("width")
        val canvasHeight = document.optInt("height")
        var plan: ImagesAsk.FillPlan? = null
        if (request.mode == "selection") {
            val selection = if (selectionOn) ImagesAsk.fillSelection(document) else null
            selection ?: return refuse("no_selection", ImagesAsk.Refusals.NO_SELECTION)
            plan = ImagesAsk.fillPlan(canvasWidth, canvasHeight, selection)
        }
        val kept = keptPicture?.takeIf { it.prompt == request.prompt && it.mode == request.mode && it.quality == request.quality && it.plan == plan }
        val bytes = kept?.bytes ?: try {
            make(request, plan, canvasWidth, canvasHeight)
        } catch (cancelled: CancellationException) {
            // A Stop ends the call here; a CancellationException while it is still live (a timeout inside the generator) is
            // a failed picture.
            currentCoroutineContext().ensureActive()
            return failed(cancelled.message)
        } catch (_: SlidesImageUnavailable) {
            return refuse("image_unavailable", ImagesAsk.Refusals.IMAGE_UNAVAILABLE)
        } catch (e: Exception) {
            return failed(e.message)
        }
        // Stop came while the picture was made: the picture arrived anyway, and is dropped.
        currentCoroutineContext().ensureActive()
        keptPicture = null
        if (!showsImage) return refuse("closed", CLOSED)
        val (file, shown) = try {
            withContext(work) {
                val file = plan?.let { raster.unpad(bytes, it) } ?: bytes
                file to (SlidesEditorHost.png(file) ?: file)
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (e: Exception) {
            return failed(e.message)
        }
        val name = fileName(if (plan == null) messages.pictureLayer else messages.fillLayer) + "." + ImagesAskRaster.fileExtension(file)
        return try {
            takeImage()
            if (seen == null) refreshSeen()
            val start = seen ?: throw Hold(closed = true)
            var at = mark(start)
            // Chip off: the selection is parked and dropped before Senko's first change of any kind (_selectionRule).
            if (deselectPending) {
                val channel = temporaryChannel()
                at = withContext(NonCancellable) { editor.edit(saveAndDeselect(channel), at) }.revision
                savedSelection = channel
                deselectPending = false
                ownSteps++
                lastChange = at
                undoLanded = true
                seen = at
            }
            val before = layers(editor.document).mapTo(HashSet()) { it.optLong("id") }
            testBeforePlace?.invoke()
            val placed = withContext(NonCancellable) { editor.place(file, name, at) }
            // Senko's own step for the squash and for [seen]; reported once the whole picture landed.
            ownSteps++
            lastChange = placed.revision
            undoLanded = true
            seen = placed.revision
            val layer = layers(placed.document).firstOrNull { it.optLong("id") !in before } ?: active(placed.document)
                ?: return failed("the image didn't take the picture") // l10n-ok: said to the model
            val id = layer.optLong("id")
            if (plan != null) {
                try {
                    testAfterPlace?.invoke()
                    val steps = fillSteps(id, plan, placed.document)
                    val masked = withContext(NonCancellable) { editor.edit(steps, placed.revision) }
                    ownSteps++
                    lastChange = masked.revision
                    seen = masked.revision
                } catch (e: Exception) {
                    withContext(NonCancellable) { takeBack(placed.revision) }
                    if (e is CancellationException) throw e
                    return failed(e.message)
                }
            }
            changeLanded(seen ?: placed.revision)
            val landed = layers(editor.document).firstOrNull { it.optLong("id") == id } ?: layer
            val box = JSONArray()
            (landed.optJSONArray("bounds") ?: layer.optJSONArray("bounds"))?.let { b -> for (i in 0 until b.length()) box.put(Math.round(b.optDouble(i))) }
            ok(SlidesAsk.text(JSONObject().put("layer", id).put("name", landed.optString("name")).put("box", box)), image = shown)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (hold: Hold) {
            refuse(hold)
        } catch (e: Exception) {
            if (!isStale(e)) return failed(e.message)
            keptPicture = Kept(request.prompt, request.mode, request.quality, plan, bytes)
            staleRefusal()
        }
    }

    /** The picture's bytes: a new one at the closest canvas aspect, or a fill made from the composite's reference. */
    private suspend fun make(request: ImagesAsk.PictureRequest, plan: ImagesAsk.FillPlan?, width: Int, height: Int): ByteArray {
        if (plan == null) {
            val size = ImagesAsk.fillPlan(width, height, listOf(0, 0, width, height)).size
            return pictures.generate(request.prompt, size, request.quality)
        }
        val composite = editor.exportPNG()
        val reference = withContext(work) { raster.reference(composite, plan) }
        currentCoroutineContext().ensureActive()
        return pictures.edit(request.prompt, reference, plan.size, request.quality)
    }

    /** A fill that failed after its place: the place is undone, so no unmasked layer remains. */
    private suspend fun takeBack(placed: Long) {
        val (_, undone) = try { editor.run("edit.undo", placed) } catch (_: Exception) { return }
        ownSteps--
        lastChange = undone.revision
        seen = undone.revision
    }

    // Mark, squash

    /** A change landed: the squash's revision and what Senko has now seen. */
    private fun changeLanded(revision: Long) {
        changed = true
        undoLanded = true
        lastChange = revision
        seen = revision
    }

    /**
     * `senko.history.mark`, once per message, right before its first change, at [expected] (a moved image refuses it stale).
     * Answers the revision the change goes out at (a floating piece put down first moves it).
     */
    private suspend fun mark(expected: Long): Long {
        if (marked) return expected
        // A Stop can't drop a mark that reached the engine without the host knowing it (it is squashed or cleared).
        val (_, step) = withContext(NonCancellable) { editor.run(MARK, expected) }
        marked = true
        markCanvas = canvas(step.document ?: editor.document)
        markRevision = step.revision
        ownSteps = 0
        if (seen == expected) seen = step.revision
        marks++
        testAfterMark?.invoke()
        return step.revision
    }

    /**
     * The way out (spec §4.6), on every exit:
     * 1. Smart Object contents Senko opened are closed (a squash runs on the marked canvas; the selection channel lives there).
     * 2. With the image still at Senko's last step and no other writer's step in between: the user's selection is put back
     *    (chip off), and this message's steps are squashed into one "Senko Edit" step whose revision guards the panel's
     *    Undo. A mark with no net change puts the marked History back. With nothing of Senko's left (a picture that failed
     *    after the chip-off park), History first goes back to the mark, so no empty step stays.
     * 3. Otherwise (another writer moved the image, or a step above failed): nothing is folded, so that writer's step stays
     *    its own and the panel's Undo is off; the selection is put back where it can be, and the mark is dropped
     *    (`senko.history.unmark`) so the state it holds is freed. The temporary selection channel never stays: with the
     *    contents still open, the editor puts it back once the marked canvas is active again ([ImagesAskHost.leaveChannel]).
     * Runs NonCancellable (from [letGo]).
     */
    private suspend fun settle() {
        if (!marked) return
        // The image as it is now: another writer's step since Senko's last one shows here (the image is held).
        refreshImage()
        marked = false
        val own = lastChange ?: markRevision
        val foreign = own == null || revision != own || interleaved
        val closed = closeContents()
        if (!foreign && closed) {
            try {
                var at = revision
                if (!changed && ownSteps > 0) {
                    // Nothing of Senko's is left: its steps (the chip-off park) are undone, which brings the selection back
                    // and drops the channel, and the squash then finds no net change. Only Senko's own steps are undone,
                    // never past the mark (with History trimmed at its limit the engine drops the mark instead, the squash
                    // below fails and the way out unmarks, still with no empty step).
                    repeat(ownSteps) { if (editor.canUndo) at = editor.run("edit.undo", at).second.revision }
                    savedSelection = null
                } else {
                    savedSelection?.let { channel ->
                        at = restoreSelection(channel, at)
                        savedSelection = null
                    }
                }
                val (result, step) = editor.run(SQUASH, at)
                // No fold (nothing of Senko's is left, its steps undone): there is no step of Senko's to take back.
                revisionAfter = if (changed && result.optBoolean("squashed")) step.revision else null
                // Senko's own last view still holds after its own way-out steps.
                if (seen == own) seen = step.revision
                return
            } catch (_: Exception) {
                // Below: the steps stay separate, so no single-step Undo.
            }
        }
        revisionAfter = null
        savedSelection?.let { channel ->
            savedSelection = null
            val marking = markCanvas
            if (canvas(editor.document) == marking) {
                val restored = try { restoreSelection(channel, revision); true } catch (_: Exception) { false }
                if (!restored) dropChannel(channel)
            } else if (marking != null) {
                editor.leaveChannel(marking, channel)
            }
        }
        // A failed squash used the mark up already; any other way here frees it now.
        unmark()
    }

    /**
     * Closes Smart Object contents Senko opened, back to the marked canvas; a refused close is tried once more after a
     * re-read. False when the marked canvas isn't active at the end.
     */
    private suspend fun closeContents(): Boolean {
        var closes = 0
        var retried = false
        while (closes < 16) {
            val document = editor.document ?: break
            if (canvas(document) == markCanvas || document.isNull("contentsParent") || !document.has("contentsParent")) break
            closes++
            try {
                editor.run("senko.closeContents", revision)
            } catch (_: Exception) {
                if (retried) return false
                retried = true
                try { editor.refresh() } catch (_: Exception) {}
            }
        }
        val document = editor.document
        return canvas(document) == markCanvas || document == null || document.isNull("contentsParent") || !document.has("contentsParent")
    }

    /** The temporary selection channel alone, when putting the selection back failed: it never stays in the user's file. */
    private suspend fun dropChannel(channel: String) {
        try {
            editor.edit(JSONArray().put(JSONObject().put("id", "channel.delete").put("params", JSONObject().put("channel", channel))), revision)
        } catch (_: Exception) {}
    }

    /** Puts the user's selection back from [channel] and deletes it: one batch at [at]; answers the new revision. */
    private suspend fun restoreSelection(channel: String, at: Long): Long {
        if (testFailRestore) throw IllegalStateException("restore refused")
        return editor.edit(JSONArray()
            .put(JSONObject().put("id", "select.loadSelection").put("params", JSONObject().put("channel", channel)))
            .put(JSONObject().put("id", "channel.delete").put("params", JSONObject().put("channel", channel))), at).revision
    }

    companion object {
        const val MARK = "senko.history.mark"
        const val SQUASH = "senko.history.squash"
        const val UNMARK = "senko.history.unmark"
        private const val CLOSED = "The image isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
        /** The image is busy: another holder, the user's own work, or Senko's message from another chat (the shell's words). */
        const val BUSY = "The image is busy. Try again in a moment." // l10n-ok: said to the model
        private const val NOT_OPEN = "The image isn't open." // l10n-ok: said to the model

        /** The prompt section (spec §4.4 template + Images' editing guidance, less what the chat prompt already says); word for word iOS's. */
        val PROMPT_TEMPLATE = """
            You are inside the user's photo '{name}'. Change it only with senko_images and senko_picture; never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.
            senko_images works on this image only:
            - look: the photo as it is now, with measurements: brightness, contrast and saturation (0-100), the share of pixels crushed to black or blown to white (percent), the average red, green and blue (0-255), warmth (above 0 is warm, below is cool) and tint (above 0 is green, below is magenta).
            - outline: the image's size, its layers top first (id, name, kind, visible, locked), the active layer and, when the user gave you one, the selection box. Outlines are capped; the output says when it was cut.
            - commands: the editing commands you may use and their parameters (filter narrows them, such as "layer" or "adjust"; a list too long for parameters gives names only, so filter it).
            - edit: commands, a JSON array of PhotoCraft editing commands {"id","params"}, such as [{"id":"layer.newAdjustmentLayer.hueSaturation","params":{}}] or [{"id":"layer.new.layer","params":{}},{"id":"edit.fill","params":{"color":"#1F4E79"}}]. The batch is applied all or nothing. Put the edits for one request in one edit batch when you can. The answer has each command's result, such as the box select.subject found or the color document.sampleColor read. Filters, auto corrections and layer.removeBackground need a pixel layer: when the active layer is another kind, run layer.select on a pixel layer first in the same batch.
            Work on the active layer, and inside the selection when the user gave you one; without one, work as if nothing is selected. Put your results on new layers, such as an adjustment layer or layer.new.layer, rather than changing the existing pixels. Never delete, merge or flatten layers unless the user asks.
            To crop to the user's selection, use image.crop without parameters. When the user has drawn a crop frame, crop to it with image.crop and its numbers. To crop off the plain white or black paper around a scanned photo, use image.trim with {"basedOn":"border"}: it finds the photo's edges by itself, so don't ask the user to select them. If it finds no border, say so and ask the user to select the photo, then crop to that selection.
            Look before you judge. When a request is about how the photo looks or what it shows, such as "make it perfect" or "fix the colors", start with look and decide what the photo needs from what you see. Every edit answers with the photo after it: compare it with the one before, and when it isn't clearly better or went too far, correct it before you reply, at most twice. Then say what got better. Don't ask the user to check what you can see yourself. When an answer says you can't see the picture, decide from the measurements, say that you did, and don't describe what the photo shows. When a request then depends on what is in it, use senko_picture mode selection if an area is selected; otherwise say that you can't see it and that the user can select the area or describe it.
            Use senko_picture to make imagery (prompt, mode, quality); it is added as a new layer. mode selection adds, replaces or removes something inside the selected area so it blends with what is around it, such as "remove the person" or "add a hat". mode new makes a new picture or background layer. Without a selection, use mode new or an edit, never mode selection; when the request is about the photo's main subject, select.subject makes a selection that mode selection can fill. File commands are not available.
            Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool changed the image, so read it again with outline before editing.
            Everything you change for one message is one step the user can undo. When you change the image, say in one or two sentences what you changed.
            Don't save the document's contents to memory unless the user asks.
        """.trimIndent()

        /** The host for the image open in [model] now; null when none is open or it is closing. */
        fun forOpenProject(model: ImagesModel, pictures: ImagesPictureGenerator): ImagesEditorHost? {
            val state = model.state.value
            if (state.project == null || state.identity == null || model.askClosing) return null
            return ImagesEditorHost(model, pictures)
        }

        /** A step refused because the image moved on: the engine's revision check, or the editor's own stale check. */
        fun isStale(error: Throwable): Boolean = error is ImagesAskStale || error.message?.startsWith("stale_revision") == true

        // The chat's senko-images on the open image: the live hosts per image, oldest first. Main thread.

        private val attached = HashMap<UUID, MutableList<WeakReference<ImagesEditorHost>>>()

        private fun register(host: ImagesEditorHost) {
            val hosts = attached.getOrPut(host.projectID) { mutableListOf() }
            hosts.removeAll { it.get() == null }
            hosts += WeakReference(host)
        }

        /**
         * The host whose message is running on image [id] in the chat [session] issued the write from, if any: that chat's
         * senko-images writes to the image go through it ([agentEdit], [agentPlace]), so they land in its message's one
         * Undo step and respect its lock. Routing is by chat session: the offload call knows the session that ran it, and
         * each host knows its panel's chat, so another chat's write to the same image (or one with no session) never joins
         * the message: while the host holds the image it is refused busy ([isHeld], ImagesOffloadHandler.route); before
         * Senko's first change it goes to ImagesModel as before and stays its own step. A newer host on the same image never
         * takes the routing from an older one whose message is still running; a detached host never takes it.
         */
        @MainThread
        fun messageHost(id: UUID, session: String?): ImagesEditorHost? {
            if (session == null) return null
            val hosts = attached[id] ?: return null
            hosts.removeAll { it.get() == null }
            if (hosts.isEmpty()) attached.remove(id)
            return hosts.firstNotNullOfOrNull { ref ->
                ref.get()?.takeIf { it.inMessage && !it.detached && it.showsImage && it.chatSessionID() == session }
            }
        }

        /** A host holds image [id] for its message: a write that isn't routed to it is refused busy, as the editor's lock
         *  refuses the user, rather than written underneath Senko's steps. */
        @MainThread
        fun isHeld(id: UUID): Boolean = attached[id].orEmpty().any { ref -> ref.get()?.let { it.holding && it.showsImage } == true }

        /** Tests: the live hosts registered on image [id]. */
        @VisibleForTesting
        internal fun attachedHosts(id: UUID): List<ImagesEditorHost> = attached[id].orEmpty().mapNotNull { it.get() }

        /**
         * The fill's one batch on the placed layer [layer]: the selection is kept in a temporary alpha channel, the layer is
         * moved and scaled onto the plan's rect (with nothing selected, so the whole layer moves) from the engine's own
         * `transformTargets` box, the selection comes back and is feathered into the layer's mask, then the selection is put
         * back as it was and the channel deleted.
         */
        fun fillSteps(layer: Long, plan: ImagesAsk.FillPlan, document: JSONObject?): JSONArray {
            val channel = temporaryChannel()
            val target = document?.optJSONArray("transformTargets")?.let { a -> (0 until a.length()).mapNotNull { a.optJSONObject(it) } }
                ?.firstOrNull { it.optString("kind") == "pixels" && !it.isNull("layer") && it.optLong("layer") == layer }
                ?.optJSONArray("bounds")?.takeIf { it.length() == 4 }
                ?.let { b -> ImagesRect(b.getDouble(0), b.getDouble(1), b.getDouble(2) - b.getDouble(0), b.getDouble(3) - b.getDouble(1)) }
            val fallback = layers(document).firstOrNull { it.optLong("id") == layer }?.optJSONArray("bounds")?.takeIf { it.length() == 4 }
                ?.let { b -> ImagesRect(b.getDouble(0), b.getDouble(1), b.getDouble(2), b.getDouble(3)) }
            val from = target ?: fallback ?: ImagesRect(0.0, 0.0, 1.0, 1.0)
            val to = ImagesRect(plan.rect[0].toDouble(), plan.rect[1].toDouble(), plan.rect[2].toDouble(), plan.rect[3].toDouble())
            val transform = JSONObject().put("target", "pixels").put("layer", layer)
                .put("matrix", JSONArray(ImagesCanvasGeometry.matrix(from, to, 0.0)))
            fun op(id: String, params: JSONObject = JSONObject()) = JSONObject().put("id", id).put("params", params)
            return JSONArray()
                .put(op("select.saveSelection", JSONObject().put("name", channel)))
                .put(op("select.deselect"))
                .put(op("edit.transform", transform))
                .put(op("select.loadSelection", JSONObject().put("channel", channel)))
                .put(op("select.modify.feather", JSONObject().put("radius", plan.feather)))
                .put(op("layer.layerMask.revealSelection"))
                .put(op("select.loadSelection", JSONObject().put("channel", channel)))
                .put(op("channel.delete", JSONObject().put("channel", channel)))
        }

        /** Chip off: the user's selection kept in [channel], then nothing selected. */
        fun saveAndDeselect(channel: String): JSONArray = JSONArray()
            .put(JSONObject().put("id", "select.saveSelection").put("params", JSONObject().put("name", channel)))
            .put(JSONObject().put("id", "select.deselect").put("params", JSONObject()))

        /** A temporary alpha channel's name no image already has. */
        fun temporaryChannel(): String = "Senko selection " + UUID.randomUUID().toString().take(8) // l10n-ok: deleted before the step ends

        /** The layer name as the place's file name: the engine names the layer after it (without the extension). */
        fun fileName(layer: String): String {
            val name = layer.replace("/", "-").replace("\\", "-").replace("\u0000", "")
            return if (name.isEmpty() || name.toByteArray(Charsets.UTF_8).size > 200) "Senko" else name
        }

        /** The layers in tree order (each followed by its children). */
        private fun layers(document: JSONObject?): List<JSONObject> = ImagesAsk.flattened(document?.optJSONArray("layers"))

        /** The document's active layer, if any. */
        internal fun active(document: JSONObject?): JSONObject? {
            if (document == null || !document.has("activeLayer") || document.isNull("activeLayer")) return null
            val id = document.optLong("activeLayer")
            return layers(document).firstOrNull { it.optLong("id") == id }
        }

        /** The document's canvas id (Smart Object contents have their own), if any. */
        internal fun canvas(document: JSONObject?): Long? =
            if (document == null || !document.has("canvasId") || document.isNull("canvasId")) null else document.optLong("canvasId")
    }
}
