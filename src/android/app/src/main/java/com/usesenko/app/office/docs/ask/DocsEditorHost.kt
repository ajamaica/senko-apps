package com.usesenko.app.office.docs.ask

import android.content.Context
import androidx.annotation.MainThread
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import androidx.annotation.VisibleForTesting
import androidx.compose.runtime.snapshotFlow
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.office.core.DocsAgentWriteException
import com.usesenko.app.office.core.DocsCoreException
import com.usesenko.app.office.core.DocsCoreSession
import com.usesenko.app.office.core.DocsOpenDocument
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.docs.editor.DocsStory
import com.usesenko.app.office.editor.OfficeEditorModel
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.offload.DocsOffloadHandler
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorAskHost
import com.usesenko.app.ui.editor.panel.EditorPanelChip
import com.usesenko.app.ui.editor.panel.EditorPanelState
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.io.File
import java.lang.ref.WeakReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.takeWhile
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * What Ask Senko needs from the Docs editor: [ModelDocsAskHost] over OfficeEditorModel and its WordCraft session in the
 * app, a fake in the JVM tests. Main thread. The plain members read the editor now; the suspend ones run on WordCraft's
 * queue, after everything queued before them (the user's typing included). Refusals are [DocsCoreException] (`busy` for a
 * step whose owner doesn't hold the document, the engine's codes otherwise); a failed file write is
 * [DocsAgentWriteException].
 */
interface DocsAskHost {
    /** The document's file now (the editor's session target: a rename moves it). */
    val file: File
    /** The document's title (its file name without the extension). */
    val title: String
    /** The editor shows the document the host was made for, WordCraft has it open, and the editor hasn't closed. */
    val isOpen: Boolean
    /** WordCraft's revision: every change moves it. A reload starts it over at 1. */
    val revision: Long
    /** How many times the editor opened the file again (an outside change, Use the File's Version): a revision is only
     *  comparable within one count. */
    val reloads: Long
    val canUndo: Boolean
    /** The editor takes the user's edits now: open, and Ask Senko doesn't hold it. */
    val acceptsInput: Boolean
    /** The file changed on disk since the editor last read or wrote it (another app wrote it). */
    val fileChangedOutside: Boolean
    /** The editor's own `senko-docs` surface (reads and exports; its writes refuse busy while held). */
    val coreSession: DocsCoreSession?
    /** The body's word count, as Document Info counts. */
    fun words(): Int
    /**
     * [owner] holds the document for its message: the editor lock (typing, formatting, paste, Undo and Redo refused;
     * selecting, scrolling, zooming and find allowed) and the autosave hold. What the user was composing is committed
     * first. False once the editor closed, or while another owner holds it. Only [owner]'s steps and [release] count.
     */
    fun hold(owner: Any): Boolean
    /** [owner]'s hold ends (after its squash and WordCraft's queue): the document saves once, and a deferred check runs. */
    fun release(owner: Any)
    /** Senko found the file changed outside: the editor checks it now, or once the hold ends (fix round 2). */
    fun outsideChangeNoticed()
    /** WD_OUTLINE: `{"blocks":[{id,type,style?,list?,text}],"plainText"}`. */
    suspend fun outline(): String
    /** WD_READ_BLOCKS: `{"format","content","ids","next"?}`. */
    suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String
    /** The top-level body block the cursor is in; null when it is outside the body (a header, a footnote). */
    suspend fun cursorBlock(): Int?
    /** The text selection; null for a caret. */
    suspend fun selection(): DocsAskSelection?
    /** WD_HISTORY_MARK, as [owner]. */
    suspend fun mark(owner: Any)
    /** WD_HISTORY_SQUASH at the current revision, as [owner]: the revision after it. */
    suspend fun squash(owner: Any): Long
    /** WD_HISTORY_UNMARK for [owner]: also once its hold is gone; nothing while another owner holds the document. */
    suspend fun unmark(owner: Any)
    /**
     * An edit batch as one queued step, as [owner]: prepare, write the prepared `.docx` ([write], else the editor's own
     * atomic write that keeps the stable id), commit as one undo step and redraw; the editor takes the file as saved. No
     * banner. The engine's summary JSON (`{"revision","blocks","plainText","changed"}`).
     */
    suspend fun apply(owner: Any, ops: ByteArray, write: ((ByteArray) -> Unit)?): String
    /** `append` as one queued step, as [apply]. */
    suspend fun append(owner: Any, markdown: String, write: ((ByteArray) -> Unit)?): String
    /** The panel's Undo: one `edit.undo` while the document is still at [expected]; true when it ran. */
    suspend fun undoSenkoStep(expected: Long): Boolean
    /** Waits for WordCraft's queue (its `.docx` handed over). */
    suspend fun idle()
}

/**
 * [DocsAskHost] over the Docs editor's model, pinned to the WordCraft session open when it was made: once the editor
 * shows another session (a reload) or closes, [isOpen] is false and the host refuses `closed`.
 */
class ModelDocsAskHost(val model: OfficeEditorModel) : DocsAskHost {
    private val canvas: DocsCanvasSession? = model.wordcraft

    private fun canvas(): DocsCanvasSession = canvas?.takeIf { isOpen } ?: throw DocsCoreException("closed", DocsAsk.Refusal.CLOSED)

    override val file: File get() = model.session.target
    override val title: String get() = model.title
    override val isOpen: Boolean get() = canvas != null && !model.isClosed && model.wordcraft === canvas && canvas.isOpen
    override val revision: Long get() = canvas?.revision ?: -1
    override val reloads: Long get() = canvas?.reloads ?: 0
    override val canUndo: Boolean get() = canvas?.canUndo == true
    override val acceptsInput: Boolean get() = isOpen && model.acceptsInput
    override val fileChangedOutside: Boolean get() = model.session.fileChangedOutside
    override val coreSession: DocsCoreSession? get() = model.coreSession
    override fun words(): Int = model.documentInfo().words
    override fun hold(owner: Any): Boolean = isOpen && model.holdForAsk(owner)
    override fun release(owner: Any) = model.releaseAsk(owner)
    override fun outsideChangeNoticed() = model.outsideChangeNoticed()

    override suspend fun outline(): String = engine { canvas().queued { it.outline().text() } }

    override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String =
        engine { canvas().queued { it.readBlocks(format, blocks, from).text() } }

    override suspend fun cursorBlock(): Int? {
        val canvas = canvas()
        canvas.idle()
        val focus = canvas.focus
        return focus.path.firstOrNull()?.takeIf { focus.story == DocsStory.Body }
    }

    override suspend fun selection(): DocsAskSelection? {
        val canvas = canvas()
        canvas.idle()
        if (canvas.isCollapsed) return null
        val start = canvas.selectionStart
        val end = canvas.selectionEnd
        val index = canvas.textIndex
        val text = index.text(index.offset(start), index.offset(end))
        if (text.isBlank()) return null
        val first = start.path.firstOrNull() ?: 0
        return DocsAskSelection(text, first, maxOf(first, end.path.firstOrNull() ?: first))
    }

    override suspend fun mark(owner: Any) = engine { model.askStep(owner) { it.historyMark() }; Unit }

    override suspend fun squash(owner: Any): Long = engine { model.askStep(owner) { it.historySquash() } }

    /**
     * Not through [OfficeEditorModel.askStep] (final review M3): the unmark also runs once the hold is gone (after
     * [DocsEditorHost.abandon], or a release out of the host's queue), where a step would be refused busy and leave the
     * mark in WordCraft. Only while another owner holds the document is the mark left alone. iOS: canvas.historyUnmark().
     */
    override suspend fun unmark(owner: Any) = engine {
        val canvas = canvas?.takeIf { isOpen } ?: return@engine
        if (model.askHeldByAnother(owner)) return@engine
        canvas.historyUnmark()
    }

    override suspend fun apply(owner: Any, ops: ByteArray, write: ((ByteArray) -> Unit)?): String = change(owner, write) { canvas, writing ->
        canvas.agentApply(ops, owner = true, beforeWrite = { model.session.holdAutosave() }, write = writing)
    }

    override suspend fun append(owner: Any, markdown: String, write: ((ByteArray) -> Unit)?): String = change(owner, write) { canvas, writing ->
        canvas.agentAppend(markdown, owner = true, beforeWrite = { model.session.holdAutosave() }, write = writing)
    }

    /** Senko's change on WordCraft's queue, as the holder; the file it wrote is the editor's saved file (no banner). */
    private suspend fun change(
        owner: Any, write: ((ByteArray) -> Unit)?, step: suspend (DocsCanvasSession, (ByteArray) -> Unit) -> String,
    ): String = engine {
        val target = file
        val writing: (ByteArray) -> Unit = { bytes ->
            try {
                if (write != null) write(bytes) else DocsDocumentId.write(bytes, target)
            } catch (e: DocsAgentWriteException) {
                throw e
            } catch (e: Exception) {
                throw DocsAgentWriteException(e)
            }
        }
        model.askStep(owner) { canvas -> step(canvas, writing) }.also { model.askEditLanded() }
    }

    override suspend fun undoSenkoStep(expected: Long): Boolean = engine { canvas().undoSenkoStep(expected) }

    override suspend fun idle() {
        canvas?.idle()
    }

    /** WordCraft's refusals as the host's. */
    private suspend fun <T> engine(work: suspend () -> T): T = try {
        work()
    } catch (e: DocsEngine.BridgeException) {
        throw DocsCoreException(e.code.ifEmpty { "engine" }, e.message.orEmpty(), e.ids)
    }
}

/**
 * Ask Senko in Docs on the chat engine (spec 2026-11-16 §4.4, §4.6, §4.8; phase 5 plan Task 5): the open document as a
 * [com.usesenko.app.ui.editor.host.ChatEditorHost]. The chat runs the turns; this host offers `senko_docs_edit`, the
 * prompt section, the per-request note (name, word count, the cursor's block and the chip), and runs each call on the
 * editor's own WordCraft session through [DocsAskHost] (the surface `senko-docs` uses on an open document: read, outline,
 * edit, append), so reads see what the user sees and edits land live.
 *
 * One message is one Undo step: Senko's first change (an edit, an append, or the chat's own `senko-docs` write to this
 * document) holds the document ([DocsAskHost.hold], this host as the owner: the editor lock, the autosave held) and sends
 * `WD_HISTORY_MARK`; [endMessage] squashes everything since into one "Senko Edit" step (`WD_HISTORY_SQUASH`), saves once,
 * lets the document go and sets the panel's Undo, for every outcome. A message that marked but changed nothing unmarks.
 * Reads never mark or hold. The user's typing before the first change lands ahead of the mark; an edit at ids read before
 * it is refused `stale_ids` and Senko is told to read again. The panel's Undo is guarded by the squash's revision.
 *
 * Every tool call, routed `senko-docs` write, [beginMessage] and [endMessage] runs strictly in order, one at a time: the
 * chat runs a turn's tool calls in parallel, so the host queues its own work on [scope]. Main thread. The chat keeps only
 * a weak reference to its host: the editor's panel holds this host for as long as it can use it, and calls [abandon] when
 * it lets go. iOS twin: Office/Docs/Ask/DocsEditorHost.swift.
 */
class DocsEditorHost(
    private val editor: DocsAskHost,
    /** The document's stable id (DocsDocumentId, xattr `user.senko.doc.id`), as a UUID string. */
    val documentId: String,
    /** Runs the host's queue: the editor screen's scope (the main thread) in the app. */
    private val scope: CoroutineScope,
    private val messages: Messages = Messages(),
    /** Whether the "Documents" permission lets Senko edit (not Not Allowed); Ask asks no prompt, as the old Draft. */
    private val editAllowed: () -> Boolean = {
        OffloadPermissionManager.getLevel(DocsOffloadHandler.PERMISSION_TOOL) != OffloadPermissionManager.PermissionLevel.NOT_ALLOWED
    },
) : EditorAskHost, DocsOpenDocument {
    /** The panel's and the chip's texts; the app passes them from the resources ([from]), the tests keep English. */
    class Messages(
        val changedSince: String = "The document changed since, so Undo is off.",
        val words: (Int) -> String = { "$it words" }, // l10n-ok: the app passes its plural resource
        val chip: (Int) -> String = { "Selection · $it words" }, // l10n-ok: the app passes its plural resource
    ) {
        companion object {
            /** The texts in the app's language: the context line's "N words" and the chip's "Selection · N words" are plurals. */
            fun from(context: Context): Messages {
                val localized = LocaleWrap.localized(context)
                val resources = localized.resources
                return Messages(
                    changedSince = localized.getString(R.string.office_ask_undo_changed),
                    words = { resources.getQuantityString(R.plurals.office_card_words, it, it) },
                    chip = { resources.getQuantityString(R.plurals.office_ask_selection_words, it, it) },
                )
            }
        }
    }

    /** What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo. */
    val state = EditorPanelState()

    /**
     * The chat session this host's panel is attached to: the chat's `senko-docs` writes to this document are routed here
     * only when they come from it ([messageHost]). The panel sets it. Main thread.
     */
    var chatSessionID: () -> String? = { null }

    /** The chip's selection (an entry point with a text selection); the note names it while the chip shows its label. */
    var selection: DocsSelectionChip? = null
        private set

    /** The document's name, kept for when the editor has closed. Read from any thread ([documentRef], [promptSection]). */
    @Volatile private var name: String = editor.title

    // Per message.
    /** A user message is running (between [beginMessage] and [endMessage]), as the chat sees it: [messageHost] routes by it. */
    private var inMessage = false
    /**
     * A message is running as the host's queue sees it (from its start to its end in the queue). Senko's first change takes
     * the lock only then (iOS review Important 1): a routed write that found the host while the message ran but reached
     * the queue after its end would otherwise hold the document with nothing left to let go.
     */
    private var messageActive = false
    /** This host holds the document ([DocsAskHost.hold]) for the running message. */
    override var holding = false
        private set
    /** [abandon] let this host go: it never holds the document again, and the chat's writes no longer come here. */
    override var detached = false
        private set
    /** `WD_HISTORY_MARK` was sent for this message. */
    private var marked = false
    /** Senko's changes that added an undo step in this message (its edits and appends, routed `senko-docs` writes). */
    private var steps = 0
    /** The previous message's Undo (revision, squash failed) while the lock is held but nothing has landed yet. */
    private var undoBeforeHold: Pair<Long?, Boolean>? = null
    /** The host's queue: the last queued item. Each item starts after the one before has finished. */
    private var tail: Job? = null

    // Across messages.
    /** The document's revision after the latest squash: the panel's Undo works while the document is still at it. */
    var revisionAfter: Long? = null
        private set
    /**
     * The latest message's squash failed with more than one step of Senko's: WordCraft's Undo would take back only the last
     * one, so the panel's Undo stays off rather than claim the whole message.
     */
    private var squashFailed = false
    /**
     * The editor's reload count [revisionAfter] belongs to (final review I1). A reload starts the revision over at 1, so
     * the user's typing after it can bring the revision back to [revisionAfter]: the panel's Undo would then undo that
     * typing. Any reload since drops the message's Undo ([forgetUndoAfterReload]).
     */
    private var undoReloads = editor.reloads

    /** The editor-state observer [observe] started for this host; [abandon] cancels it. */
    private var observer: Job? = null

    /** Tests: WD_HISTORY_MARK, hold, WD_HISTORY_SQUASH (landed) and WD_HISTORY_UNMARK calls this host made. */
    var marks = 0
        private set
    var holds = 0
        private set
    var squashes = 0
        private set
    var unmarks = 0
        private set

    init {
        state.onRemoveChip = { setChip(null as DocsSelectionChip?) }
        state.onUndo = { enqueue { undo() } }
        register(this)
        documentChanged()
    }

    /** The editor still shows this host's document and hasn't closed it. */
    private val showsDocument: Boolean get() = editor.isOpen

    /**
     * The chip for the next message: the editor's text selection now (an entry point with a selection), or none (the top
     * bar, the chip's ✕). The selection is read on WordCraft's queue, in this host's queue. The caller must not call this
     * while the chat is answering, or the running message's note would change under it.
     */
    @MainThread
    override fun setChip(withSelection: Boolean) {
        if (!withSelection || !showsDocument) {
            setChip(null as DocsSelectionChip?)
            return
        }
        enqueue { setChip(selectionChip()) }
    }

    @MainThread
    fun setChip(selection: DocsSelectionChip?) {
        this.selection = selection
        state.chip.value = selection?.let { EditorPanelChip(it.label) }
    }

    /** The editor's text selection as a chip: its text and the ids of the body blocks it touches; null for a caret. */
    private suspend fun selectionChip(): DocsSelectionChip? {
        if (!showsDocument) return null
        val selected = runCatching { editor.selection() }.getOrNull() ?: return null
        val ids = runCatching { outlineBlocks() }.getOrDefault(emptyList()).map { it.optString("id") }
        val last = minOf(selected.lastBlock, ids.size - 1)
        val touched = if (selected.firstBlock in ids.indices) ids.subList(selected.firstBlock, last + 1) else emptyList()
        return DocsSelectionChip.make(selected.text, touched, messages.chip)
    }

    /** The panel's Undo: WordCraft's Undo of the message's one step, while nothing changed the document since the squash. */
    val canUndo: Boolean
        get() {
            forgetUndoAfterReload()
            val at = revisionAfter ?: return false
            return showsDocument && !holding && !squashFailed && editor.revision == at && editor.canUndo && editor.acceptsInput
        }

    suspend fun undo() {
        val at = revisionAfter
        if (!canUndo || at == null) { updateUndo(); return }
        val undone = try {
            editor.undoSenkoStep(at)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            false
        }
        if (undone) revisionAfter = null
        updateUndo()
    }

    /**
     * The editor closes, or the panel lets this host go, while it may still hold the document (a call that outlives Stop
     * keeps the message from ending): the message's changes are squashed into their one step now, out of turn, saved, and
     * the document is let go, so the close goes ahead. From here the host never holds the document again, its own late
     * [endMessage] finds nothing to squash or release, and the owner check keeps its late steps off any later holder's.
     */
    @MainThread
    override suspend fun abandon() {
        detached = true
        // The editor's observer goes with it (review I1): nothing keeps a let-go host alive.
        observer?.cancel()
        observer = null
        if (!holding) return
        withContext(NonCancellable) { finishMessage() }
    }

    /** Waits until everything queued so far (the last [endMessage]'s squash and release included) has run. */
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

    // ChatEditorHost

    override val documentRef: DocumentRef get() = DocumentRef("docs", documentId, name)

    override val tools: List<AgentToolDefinition> = listOf(DocsAsk.TOOL)

    override val promptSection: String get() = DocsAsk.promptSection(name)

    /**
     * "Document: Q3 Report", the word count, the cursor's block and style, and the chip. Said to the model in the
     * agent-prompts.json wording, so not localized (the chip's label is the user's); built fresh for every request and
     * never saved.
     */
    override suspend fun contextNote(): String {
        val document = SlidesAsk.fill(DocsAsk.Note.DOCUMENT, mapOf("name" to name))
        if (!showsDocument) return document + "\n" + DocsAsk.Note.CLOSED
        val lines = mutableListOf(document, SlidesAsk.fill(DocsAsk.Note.WORDS, mapOf("words" to editor.words().toString())))
        val blocks = runCatching { outlineBlocks() }.getOrNull()
        val index = runCatching { editor.cursorBlock() }.getOrNull()
        if (blocks != null && index != null && index in blocks.indices) {
            val block = blocks[index]
            val style = block.optString("style").ifEmpty { "Normal" }
            lines += SlidesAsk.fill(DocsAsk.Note.CURSOR, mapOf("id" to block.optString("id"), "style" to style))
        }
        val selection = selection
        if (selection != null && state.chip.value?.label == selection.label) {
            lines += SlidesAsk.fill(
                DocsAsk.Note.SELECTION,
                mapOf("label" to selection.label, "ids" to selection.blockIds.joinToString(", "), "text" to selection.text),
            )
        }
        return lines.joinToString("\n")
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

    /** Squashes the message's changes into one step, saves, lets the document go and sets the panel's Undo, for every outcome. */
    override fun endMessage(outcome: EditorMessageOutcome) {
        inMessage = false
        enqueue { withContext(NonCancellable) { finishMessage() } }
    }

    // Message lifecycle

    private fun resetMessage() {
        messageActive = true
        marked = false
        steps = 0
        undoBeforeHold = null
    }

    /** The way out of a message: the squash (or the unmark), WordCraft's queue, the release (one save) and the panel's Undo. */
    private suspend fun finishMessage() {
        messageActive = false
        val held = holding
        if (marked) {
            if (steps > 0) squash() else unmark()
        }
        if (holding) {
            // The squash moved the revision: WordCraft hands its .docx over once its queue is done, then the release writes it, once.
            editor.idle()
            holding = false
            editor.release(this)
        }
        state.senkoEditing.value = false
        // Nothing of Senko's landed: the previous message's Undo stands (off if the document moved since).
        if (held && steps == 0) undoBeforeHold?.let { (after, failed) -> revisionAfter = after; squashFailed = failed }
        steps = 0
        undoBeforeHold = null
        updateUndo()
    }

    /**
     * Senko's first change in this message: the document is held (the user's edits are refused from here until
     * [endMessage]; what they asked for before runs first, ahead of the mark), then the history is marked.
     */
    private suspend fun takeDocument() {
        if (!holding) {
            if (detached || !showsDocument) throw DocsCoreException("closed", DocsAsk.Refusal.CLOSED)
            // A reload since the last message: its Undo can't come back if this one changes nothing.
            forgetUndoAfterReload()
            // No message is running in the queue: nothing would squash or let go of the hold.
            if (!messageActive) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
            if (!editor.hold(this)) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
            holding = true
            holds++
            // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
            undoBeforeHold = revisionAfter to squashFailed
            revisionAfter = null
            squashFailed = false
            state.undo.value = EditorPanelUndo.None
            state.senkoEditing.value = true
        }
        if (marked) return
        try {
            withContext(NonCancellable) { editor.mark(this@DocsEditorHost) }
        } catch (e: Exception) {
            letGoIfNothingLanded()
            throw e
        }
        marked = true
        marks++
    }

    /**
     * The way out (spec §4.6): every change since the mark becomes one "Senko Edit" step, and its revision guards the
     * panel's Undo. A refused squash leaves the steps apart: the panel's Undo then covers a lone step only.
     */
    private suspend fun squash() {
        marked = false
        try {
            // The engine's own label, "Senko Edit" (EDIT_LABEL), as every agent edit's step.
            revisionAfter = editor.squash(this)
            squashes++
        } catch (_: Exception) {
            runCatching { editor.unmark(this) }
            if (steps == 1) revisionAfter = editor.revision else squashFailed = true
        }
    }

    private suspend fun unmark() {
        marked = false
        runCatching { editor.unmark(this) }
        unmarks++
    }

    /**
     * A change refused before any of this message's changes landed: the document is let go, so the user isn't locked out
     * by a change that never happened, and the previous message's Undo comes back.
     */
    private fun letGoIfNothingLanded() {
        if (!holding || steps > 0) return
        holding = false
        editor.release(this)
        state.senkoEditing.value = false
        undoBeforeHold?.let { (after, failed) -> revisionAfter = after; squashFailed = failed }
        undoBeforeHold = null
        updateUndo()
    }

    /** Nothing of Senko's landed in this message: the mark goes (it would fold nothing) and the document is let go. */
    private suspend fun dropUnlandedMark() = withContext(NonCancellable) {
        if (steps > 0) return@withContext
        if (marked) unmark()
        letGoIfNothingLanded()
    }

    // Panel state

    /** The document, its revision or the lock moved: the panel's context line and Undo follow it. Main thread. */
    @MainThread
    fun documentChanged() {
        if (showsDocument) {
            state.contextLine.value = messages.words(editor.words())
            name = editor.title
        }
        updateUndo()
    }

    private fun updateUndo() {
        if (holding) return
        forgetUndoAfterReload()
        if (squashFailed) { state.undo.value = EditorPanelUndo.Unavailable(messages.changedSince); return }
        val at = revisionAfter ?: run { state.undo.value = EditorPanelUndo.None; return }
        state.undo.value = if (showsDocument && editor.revision == at) EditorPanelUndo.Available
        else EditorPanelUndo.Unavailable(messages.changedSince)
    }

    /** The editor opened the file again since [revisionAfter] was taken: the message's Undo (and its failed squash) goes. */
    private fun forgetUndoAfterReload() {
        val reloads = editor.reloads
        if (reloads == undoReloads) return
        undoReloads = reloads
        revisionAfter = null
        squashFailed = false
    }

    // Changes

    /**
     * One change of Senko's on the document (an edit batch or an append, the tool's or a routed `senko-docs` write's): the
     * lock and the mark first, then the change on WordCraft's queue (prepare, write the prepared `.docx`, commit as one
     * undo step). The editor takes the written file as saved; no banner (the panel's Undo covers it). [write] is the file
     * write: the editor's own (atomic, the id kept) unless the routed command brings its own. Refusals are the engine's,
     * as they are.
     */
    private suspend fun change(write: ((ByteArray) -> Unit)?, work: suspend (Any, ((ByteArray) -> Unit)?) -> String): String {
        currentCoroutineContext().ensureActive()
        if (!editAllowed()) throw DocsCoreException("permission", DocsAsk.Refusal.PERMISSION)
        // Review M1: another app wrote the file meanwhile. Writing now would replace its version without a word; the
        // conflict is the user's to resolve. The editor checks the file now, or once the hold ends (fix round 2).
        if (editor.fileChangedOutside) {
            editor.outsideChangeNoticed()
            dropUnlandedMark()
            throw DocsCoreException("conflict", DocsAsk.Refusal.CHANGED_OUTSIDE)
        }
        takeDocument()
        val summary = try {
            withContext(NonCancellable) { work(this@DocsEditorHost, write) }
        } catch (e: Exception) {
            dropUnlandedMark()
            throw e
        }
        // A batch that changed nothing adds no undo step.
        val changed = runCatching { JSONObject(summary).optJSONArray("changed") }.getOrNull()
        if (changed != null && changed.length() == 0) dropUnlandedMark() else steps++
        return summary
    }

    /** `senko-docs edit` from this host's chat during its message ([DocsHostCore]): in the message's step, under its lock. */
    internal suspend fun routedEdit(ops: ByteArray, write: (ByteArray) -> Unit): String =
        routed(write) { owner, writing -> editor.apply(owner, ops, writing) }

    /** `senko-docs append` from this host's chat during its message. */
    internal suspend fun routedAppend(markdown: String, write: (ByteArray) -> Unit): String =
        routed(write) { owner, writing -> editor.append(owner, markdown, writing) }

    /**
     * A routed write is refused busy once its message has ended, and never takes the document: nothing would release it.
     * The check is at enqueue ([endMessage] clears [inMessage] as it queues the way out, so a write queued before it runs
     * inside the message) and again in the queued step ([messageActive], iOS review Important 1).
     */
    private suspend fun routed(write: (ByteArray) -> Unit, work: suspend (Any, ((ByteArray) -> Unit)?) -> String): String {
        if (!inMessage || detached) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
        val writing: (ByteArray) -> Unit = { bytes ->
            try {
                write(bytes)
            } catch (e: Exception) {
                throw DocsAgentWriteException(e)
            }
        }
        val task = enqueue {
            try {
                if (!showsDocument || detached) throw DocsCoreException("io_error", "The editor closed.") // l10n-ok: said to the model
                // The message it was routed to has ended (Stop) since messageHost found it: refused, nothing held.
                if (!messageActive) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
                Result.success(change(writing, work))
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                Result.failure(e)
            }
        }
        return try {
            task.await().getOrThrow()
        } catch (cancelled: CancellationException) {
            task.cancel()
            throw cancelled
        }
    }

    // DocsOpenDocument: senko-docs through the host

    /** The hold commits the user's composition; find stays open under the lock. */
    override fun prepareForAgent() {}

    /** What `senko-docs` from this host's chat runs on while its message is going: reads on the editor, writes through the host. */
    override val coreSession: DocsCoreSession?
        get() = editor.coreSession?.let { DocsHostCore(this, it) }

    // Tools

    private fun refuse(code: String, message: String) = EditorHostToolResult(DocsAsk.error(code, message), false)

    private fun ok(answer: JSONObject) = EditorHostToolResult(answer.toString(), true)

    private suspend fun run(name: String, argumentsJson: String): EditorHostToolResult {
        if (name != DocsAsk.TOOL_NAME) return refuse("invalid", DocsAsk.Refusal.UNKNOWN_TOOL)
        if (!showsDocument || detached) return refuse("closed", DocsAsk.Refusal.CLOSED)
        val args = try { JSONObject(argumentsJson) } catch (_: Exception) { JSONObject() }
        return try {
            when (val request = DocsAsk.request(args)) {
                DocsAsk.Request.Outline -> ok(JSONObject().put("title", this.name).put("blocks", JSONArray(outlineBlocks())))
                is DocsAsk.Request.Read -> {
                    val read = JSONObject(editor.readBlocks(request.format, request.blocks, request.from))
                    val answer = JSONObject().put("title", this.name).put("format", if (request.format == "json") "blocks" else "markdown")
                        .put("content", read.opt("content") ?: "")
                    if (read.has("next") && !read.isNull("next")) answer.put("next", read.get("next"))
                    ok(answer)
                }
                is DocsAsk.Request.Edit -> ok(changed(change(null) { owner, write -> editor.apply(owner, request.ops, write) }))
                is DocsAsk.Request.Append -> ok(changed(change(null) { owner, write -> editor.append(owner, request.markdown, write) }))
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (e: DocsCoreException) {
            refuse(e.code, coreMessage(e))
        } catch (e: DocsAgentWriteException) {
            refuse("io_error", "Couldn't write the document.") // l10n-ok: said to the model
        } catch (e: Exception) {
            refuse("engine", e.message.orEmpty())
        }
    }

    /** An edit's answer: how many blocks the body has now and which changed. */
    private fun changed(summary: String): JSONObject {
        val obj = runCatching { JSONObject(summary) }.getOrDefault(JSONObject())
        return JSONObject().put("ok", true).put("blocks", obj.opt("blocks") ?: JSONObject.NULL).put("changed", obj.optJSONArray("changed") ?: JSONArray())
    }

    /** WD_OUTLINE's blocks, after the queued edits. */
    private suspend fun outlineBlocks(): List<JSONObject> {
        val blocks = JSONObject(editor.outline()).optJSONArray("blocks") ?: return emptyList()
        return List(blocks.length()) { blocks.getJSONObject(it) }
    }

    companion object {
        /** The engine's refusal as the tool's: `stale_ids` names the ids and says to read again; the rest keep their message. */
        fun coreMessage(e: DocsCoreException): String =
            if (e.code == "stale_ids") "${e.message}: ${e.ids.joinToString(", ")}. ${DocsAsk.Refusal.STALE_IDS}" else e.message.orEmpty()

        /** The live hosts, oldest first. A host is added when it is made and dropped once it goes away. Main thread. */
        private val attached = mutableListOf<WeakReference<DocsEditorHost>>()

        private fun register(host: DocsEditorHost) {
            attached.removeAll { it.get() == null }
            attached += WeakReference(host)
        }

        private fun key(file: File): String = runCatching { file.canonicalPath }.getOrDefault(file.absolutePath)

        private fun live(on: File): List<DocsEditorHost> {
            attached.removeAll { it.get() == null }
            val wanted = key(on)
            return attached.mapNotNull { it.get() }.filter { it.showsDocument && key(it.editor.file) == wanted }
        }

        /**
         * The host whose message is running on the document at [file] in the chat [session] the write came from, if any: that
         * chat's `senko-docs` writes go through it (DocsOffloadHandler's `openDocument`), so they land in its message's one
         * Undo step, respect its lock, and raise no "Updated by Senko" banner. Another chat's write (or one with no session)
         * never joins the message: while a host holds the document it is refused busy (the editor's coreSession); before
         * Senko's first change it goes to the editor as before and stays its own step. A newer host never takes the routing
         * from an older one whose message is still running; a detached host never takes it.
         */
        @MainThread
        fun messageHost(file: File, session: String?): DocsEditorHost? {
            if (session == null) return null
            return live(file).firstOrNull { it.inMessage && !it.detached && it.chatSessionID() == session }
        }

        /** A host holds the document at [file] for its message. */
        @MainThread
        fun isHeld(file: File): Boolean = live(file).any { it.holding }

        /** Tests: the live hosts on [file]. */
        @VisibleForTesting
        internal fun attachedHosts(file: File): List<DocsEditorHost> = live(file)

        /**
         * The host for the document open in [model] now; null when WordCraft hasn't opened it or the editor closed. Its
         * context line and Undo follow the editor's state (a snapshot observer on [scope]). Reading the id touches the
         * file's attributes: the caller may read it off the main thread and pass it in ([documentId]).
         */
        @MainThread
        fun forOpenDocument(
            model: OfficeEditorModel,
            scope: CoroutineScope,
            documentId: String = DocsDocumentId.id(model.session.target),
            messages: Messages = Messages(),
            editAllowed: (() -> Boolean)? = null,
        ): DocsEditorHost? {
            val canvas = model.wordcraft
            if (model.isClosed || canvas == null || !canvas.isOpen) return null
            val host = if (editAllowed == null) DocsEditorHost(ModelDocsAskHost(model), documentId, scope, messages)
            else DocsEditorHost(ModelDocsAskHost(model), documentId, scope, messages, editAllowed)
            // A host that went away while holding (its panel's chat dropped mid-message) is let go first (review M3).
            scope.launch { model.releaseOrphanedAsk() }
            observe(host, scope, snapshotFlow { listOf(model.revision, model.canUndo, model.askHolding, model.title, model.state) })
            return host
        }

        /**
         * Follows [changes] (the editor's state) into [host]'s context line and Undo, on [scope], until the host is let go
         * ([abandon] cancels it) or goes away. Review I1: the collector holds the host only weakly, so a host dropped without
         * [abandon] (its panel's chat gone mid-message) can be collected, the editor's weak owner clears, and
         * OfficeEditorModel.releaseOrphanedAsk lets its hold go. It stops at the first change after the host is gone or
         * detached.
         */
        internal fun observe(host: DocsEditorHost, scope: CoroutineScope, changes: Flow<*>): Job {
            val ref = WeakReference(host)
            return scope.launch {
                changes.takeWhile { notify(ref) }.collect()
            }.also { host.observer = it }
        }

        /** One change for the host behind [ref]: false (stop) once it is gone or detached. Not inlined, so no frame keeps it. */
        private fun notify(ref: WeakReference<DocsEditorHost>): Boolean {
            val host = ref.get() ?: return false
            if (host.detached) return false
            host.documentChanged()
            return true
        }

        /** The document carrying [id] in [folder] (an Ask Senko chat reopening its document), or null. */
        fun fileFor(id: String, folder: File): File? = DocsDocumentId.fileFor(id, folder)
    }
}

/**
 * `senko-docs` on a document whose Ask Senko message is running in the same chat: reads and exports go to the editor's
 * own session, `edit` and `append` become the message's own changes ([DocsEditorHost.routedEdit]/[routedAppend]).
 */
private class DocsHostCore(host: DocsEditorHost, private val reads: DocsCoreSession) : DocsCoreSession {
    private val host = WeakReference(host)

    private fun current(): DocsEditorHost = host.get() ?: throw DocsCoreException("io_error", "The editor closed.") // l10n-ok: said to the model

    override suspend fun applyAgentEdit(ops: ByteArray, write: (ByteArray) -> Unit): String = current().routedEdit(ops, write)

    override suspend fun appendAgentMarkdown(markdown: String, write: (ByteArray) -> Unit): String = current().routedAppend(markdown, write)

    override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String = reads.readBlocks(format, blocks, from)

    override suspend fun outline(): String = reads.outline()

    /** Never on its own: [applyAgentEdit] keeps prepare, write and commit in one step. */
    override suspend fun prepareAgentEdit(ops: ByteArray): Pair<String, ByteArray> =
        throw DocsCoreException("unsupported", "Edit through applyAgentEdit.") // l10n-ok: said to the model

    override suspend fun commitEdit() = throw DocsCoreException("unsupported", "Edit through applyAgentEdit.") // l10n-ok: said to the model

    override suspend fun cancelEdit() {}
    override suspend fun markdown(): String = reads.markdown()
    override suspend fun setMarkdown(markdown: String) = reads.setMarkdown(markdown)
    override suspend fun docx(): ByteArray = reads.docx()
    override suspend fun pdf(): ByteArray = reads.pdf()
    override fun close() {}
}
