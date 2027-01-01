package com.usesenko.app.office.docs.editor

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.setValue
import android.graphics.Bitmap
import android.os.SystemClock
import android.util.Log
import com.usesenko.app.BuildConfig
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.docs.core.DocsEngine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.nio.ByteBuffer

/** What the canvas redraws after the session changed. */
class DocsCanvasUpdate(
    val invalidate: Pair<Int, Float>? = null,
    val pagesChanged: Boolean = false,
    val reveal: Boolean = false,
    /** Ask Senko's edit: the first and last changed blocks' first lines, for the page to show (not the caret's). */
    val revealEdit: Pair<DocsCaret, DocsCaret>? = null,
)

/**
 * One WordCraft document behind the canvas prototype (D2b; iOS: DocsCanvasSession.swift). Every engine call goes
 * through [DocsEngine]'s core thread (suspend), never the main thread; the session runs its own calls one after
 * another on the main thread's coroutine ([enqueue]), so each sees the revision the one before it left. The canvas
 * reads what it keeps (selection, carets, page sizes, the format) synchronously. Main thread only.
 */
class DocsCanvasSession(private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)) {
    var engine: DocsEngine? = null
        private set
    var loading = true
        private set
    var failure: String? = null
    var revision = 1L
        private set
    /**
     * How many times [reload] opened the file again in this session. A reload starts the revision over at 1, so a revision
     * read before it says nothing about the document after it (Ask Senko's panel Undo checks both).
     */
    var reloads = 0L
        private set
    var pages: List<Pair<Float, Float>> = emptyList()
        private set
    var column = 72f to 540f
        private set
    var margins = 72f to 720f
        private set
    var anchor = DocsPos(listOf(0), 0)
        private set
    var focus = DocsPos(listOf(0), 0)
        private set
    var anchorCaret: DocsCaret? = null
        private set
    var focusCaret: DocsCaret? = null
        private set
    /** The selection's rectangles from WordCraft (empty for a caret). */
    var selectionRects: List<Pair<Int, DocsRect>> = emptyList()
        private set
    /** The body as one text, for the IME and TalkBack (review I-7, I-8). */
    var textIndex = DocsTextIndex(null)
        private set
    val bodyText: String get() = textIndex.text

    /** A body paragraph for TalkBack: its text, heading level, and the carets at its start and end. */
    class Paragraph(
        val block: Int, val text: String, val heading: Int?, val first: DocsCaret, val last: DocsCaret,
        /** Its lines as WordCraft laid them out (review I-7): TalkBack reads and moves by line. */
        val lines: List<Line> = emptyList(),
    )

    /** One laid-out line of a paragraph: where it is (page points) and its text, by UTF-8 offsets in the paragraph. */
    data class Line(val page: Int, val rect: DocsRect, val start: Int, val end: Int, val text: String)

    /** Read only while [wantsParagraphs] (touch exploration is on): two carets per paragraph per refresh. */
    var paragraphs: List<Paragraph> = emptyList()
        private set
    var wantsParagraphs = false
        set(value) {
            val turnedOn = value && !field
            field = value
            if (turnedOn) enqueue { refresh() }
        }
    var bold = false
        private set
    var italic = false
        private set
    var underline = false
        private set
    var strike = false
        private set
    /** "superscript", "subscript" or null, as the Docs model names them. */
    var vertAlign: String? = null
        private set
    /** The font every selected character has (null: mixed). */
    var font: String? = null
        private set
    /** The size every selected character has, in half points as the Docs model counts (null: mixed). */
    var halfPoints: Int? = null
        private set
    /** The paragraph style's id ("Heading1"), as the Docs model names styles. */
    var styleId = "Normal"
        private set
    /** The caret paragraph's alignment in the Docs model's words ("left", "center", "right", "both"). */
    var align: String? = null
        private set
    /** The caret paragraph's list kind and level (null: not in a list). */
    var list: DocsListKind? = null
        private set
    var listLevel: Int? = null
        private set
    var canUndo = false
        private set
    var canRedo = false
        private set
    /**
     * What the contextual tools go by (the inspection's `editor` object): the story the caret is in, the view, the
     * content control, chart or diagram at the selection.
     */
    var context = DocsEditorContext()
        private set
    /** The page is drawn dark (WordCraft's Switch Modes, `view.darkMode`). */
    var dark = false
        private set
    /**
     * The page view's zoom over the fit (pinch to zoom, Make Larger and Make Smaller), kept while the document is open:
     * a canvas made again for it (a configuration change) starts there. Display only, never saved. Snapshot state: the
     * Document menu's Zoom row shows it.
     */
    var zoom by mutableFloatStateOf(1f)

    /**
     * Ask Senko holds the document (OfficeEditorModel.holdForAsk): every change the user starts is refused when it is
     * asked for (typing, delete, paste, cut, formatting, styles, pictures, replace, Undo and Redo), so none
     * lands inside the message's Undo step. Changes asked for before the lock still run, ahead of the history mark.
     * Selecting, moving the caret, find and the view's own state stay allowed. Ask Senko's own steps ([agentApply] and
     * [agentAppend] with `owner`, the history mark, squash and the panel's Undo) aren't the user's and go through.
     */
    var askLocked = false

    var onUpdate: ((DocsCanvasUpdate) -> Unit)? = null
    /** The document changed and was saved as `.docx` (after the last of a burst of calls): the model's DocumentSession writes it. */
    var onSaved: ((ByteArray) -> Unit)? = null
    /** Commits the view's IME composition (the view sets it): an agent edit first takes what the user sees (M-7). */
    var commitComposition: (() -> Unit)? = null
    /** WordCraft couldn't save the document as `.docx` (review I-1): the editor shows the failure. */
    var onSaveFailed: (() -> Unit)? = null
    /** The last change is saved (handed to [onSaved]). */
    val isSaved: Boolean get() = revision == savedRevision
    /** The document opened in WordCraft (after [open] ran). */
    val isOpen: Boolean get() = engine != null

    /** The revision of the last `.docx` handed to [onSaved]. */
    private var savedRevision = 1L
    /** Calls queued and not finished yet. */
    private var queued = 0
    /** The format or undo state may have changed (the Docs model mirrors it for its chrome). */
    var onState: (() -> Unit)? = null
    private var tail: Job? = null

    val isCollapsed: Boolean get() = anchor == focus
    /** The caret is in a table cell (its paragraph's path is `[block, row, cell, block…]`). */
    val inTable: Boolean get() = focus.path.size > 1
    val selectionStart: DocsPos get() = minOf(anchor, focus)
    val selectionEnd: DocsPos get() = maxOf(anchor, focus)

    fun open(name: String, bytes: ByteArray) = enqueue {
        val started = SystemClock.elapsedRealtime()
        try {
            val opened = DocsEngine.open(name, bytes)
            engine = opened
            revision = 1
            savedRevision = 1
            metric("open", SystemClock.elapsedRealtime() - started)
            if (dark) run("view.darkMode", JSONObject().put("value", true), refreshing = false)
            refresh(pagesChanged = true)
            // Fonts on demand (D2 gate a): the scripts this document needs that no fed font covers.
            if (opened.feedMissingFonts() != null) refresh(invalidate = 0 to 0f, pagesChanged = true)
        } catch (e: DocsEngine.BridgeException) {
            failure = e.message
        }
        loading = false
    }

    fun close() {
        engine?.close()
        engine = null
    }

    /** The file changed on disk and the user took its version: open it again in place of this one. */
    fun reload(name: String, bytes: ByteArray) {
        reloads++
        engine?.close()
        engine = null
        loading = true
        open(name, bytes)
    }

    fun tap(page: Int, x: Float, y: Float) = enqueue {
        val engine = engine ?: return@enqueue
        val answer = engine.hit(JSONObject().put("page", page).put("x", x.toDouble()).put("y", y.toDouble()).toString()).json()
        // A tap on a picture selects it (its U+FFFC), so Replace, Alt Text and Delete reach it (review I-9).
        val obj = answer.optJSONObject("object")
        val at = DocsPos.from(obj?.optJSONObject("pos"))
        // A chart or a diagram is selected the same way, for its contextual tools.
        if (obj != null && (obj.optString("kind") == "chart" || obj.optString("kind") == "diagram") && at != null) {
            run("select.range", JSONObject().put("anchor", at.json()).put("focus", DocsPos(at.path, at.off + 3, at.story).json()))
            return@enqueue
        }
        if (obj != null && obj.optString("kind") == "picture" && at != null) {
            val end = DocsPos(at.path, at.off + 3, at.story)
            run("select.range", JSONObject().put("anchor", at.json()).put("focus", end.json()), refreshing = false)
            refresh()
            selectedPicture = Picture(at, obj.optString("alt"), obj.optInt("page", page),
                DocsRect(obj.optDouble("x").toFloat(), obj.optDouble("y").toFloat(), obj.optDouble("width").toFloat(), obj.optDouble("height").toFloat()))
            onState?.invoke()
            return@enqueue
        }
        val pos = DocsPos.from(answer.optJSONObject("pos")) ?: return@enqueue
        run("caret.set", JSONObject().put("pos", pos.json()))
        // A tap on a form field fills it in (a check box flips, a list or a date asks).
        context.control?.let { onControlTap?.invoke(it) }
    }

    /** A tap put the caret in (or right beside) a content control. */
    var onControlTap: ((DocsEditorContext.Control) -> Unit)? = null

    /**
     * A tool's commands, one after another, as one step of the queue; then every page is read and drawn again (a view
     * change resizes the pages; an insert can move anything). A command WordCraft refuses ("already fits on one page")
     * ends the tool: [failed] gets its message, and the document shows what ran before it.
     */
    fun runTool(steps: List<DocsToolStep>, edits: Boolean, failed: (String) -> Unit = {}) {
        if (askLocked && edits) return
        enqueue {
            var message: String? = null
            try {
                // An insert with a chart or a diagram selected goes after it, not over it.
                val first = steps.firstOrNull()?.id.orEmpty()
                if ((context.chart != null || context.diagram != null) && (first.startsWith("insert.") || first.startsWith("developer."))) {
                    val end = if (focus.off >= anchor.off) focus else anchor
                    run("select.range", JSONObject().put("anchor", end.json()).put("focus", end.json()), refreshing = false)
                }
                for (step in steps) run(step.id, step.params, refreshing = false)
            } catch (e: DocsEngine.BridgeException) {
                message = e.message ?: e.code
            }
            refresh(invalidate = 0 to 0f, pagesChanged = true)
            onUpdate?.invoke(DocsCanvasUpdate(reveal = true))
            message?.let(failed)
        }
    }

    /** A picture the user selected by tapping it (review I-9): where it is, its alt text and its frame (page points). */
    data class Picture(val pos: DocsPos, val alt: String, val page: Int, val frame: DocsRect)

    /** The picture a tap selected; null once the selection is anything else. */
    var selectedPicture: Picture? = null
        private set

    /**
     * Resizes the selected picture to [width] points, keeping its proportions (WordCraft's `picture.size`, one undo
     * step), then reads its new frame (review I-9: the resize handle).
     */
    fun resizeSelectedPicture(width: Float) {
        if (askLocked) return
        val picture = selectedPicture ?: return
        enqueue {
            editing { run("picture.size", JSONObject().put("width", width.toDouble()).put("lockAspect", true), refreshing = false) }
            val engine = engine ?: return@enqueue
            val obj = engine.hit(JSONObject().put("page", picture.page).put("x", picture.frame.x + 1.0).put("y", picture.frame.y + 1.0)
                .toString()).json().optJSONObject("object")
            if (obj != null && DocsPos.from(obj.optJSONObject("pos")) == picture.pos) {
                selectedPicture = picture.copy(page = obj.optInt("page", picture.page), frame = DocsRect(obj.optDouble("x").toFloat(),
                    obj.optDouble("y").toFloat(), obj.optDouble("width").toFloat(), obj.optDouble("height").toFloat()))
                onUpdate?.invoke(DocsCanvasUpdate())
            }
        }
    }

    fun selectWord(page: Int, x: Float, y: Float) = enqueue {
        // On a table's column border it fits the column to its contents, as Word's double click does.
        if (!askLocked && textIndex.hasTable) {
            val fitted = try {
                run("table.fitColumn", JSONObject().put("page", page).put("x", x.toDouble()).put("y", y.toDouble()).put("reach", BORDER_REACH), refreshing = false)
                true
            } catch (e: DocsEngine.BridgeException) {
                false
            }
            if (fitted) {
                refresh(invalidate = 0 to 0f)
                return@enqueue
            }
        }
        val pos = hit(page, x, y) ?: return@enqueue
        run("caret.set", JSONObject().put("pos", pos.json()), refreshing = false)
        run("select.word", JSONObject())
    }

    private var dragPending = false

    /** Drag: from the drag's first point (the anchor) to this one. Drops points while one is pending. */
    fun drag(start: DocsPagePoint, end: DocsPagePoint) {
        if (dragPending) return
        dragPending = true
        enqueue {
            try {
                val a = hit(start.page, start.x, start.y) ?: return@enqueue
                val b = hit(end.page, end.x, end.y) ?: return@enqueue
                run("select.range", JSONObject().put("anchor", a.json()).put("focus", b.json()))
            } finally {
                dragPending = false
            }
        }
    }

    fun move(id: String, extend: Boolean) = enqueue { run(id, JSONObject().put("extend", extend)) }

    /** Selects the body text between two offsets of [textIndex] (the IME's setSelection, TalkBack's ACTION_SET_SELECTION). */
    fun selectOffsets(start: Int, end: Int) = select(textIndex.position(start), textIndex.position(end))

    /** Selects [anchor]..[focus] (tests; iOS: select(anchor:focus:)). */
    fun select(anchor: DocsPos, focus: DocsPos) = enqueue { run("select.range", JSONObject().put("anchor", anchor.json()).put("focus", focus.json())) }

    /** Typed or committed text: one `text.insert` per line, `text.newParagraph` between lines. */
    fun insert(text: String) {
        if (askLocked) return
        val typed = SystemClock.elapsedRealtime()
        enqueue {
            editing {
                text.split("\n").forEachIndexed { index, line ->
                    if (index > 0) run("text.newParagraph", JSONObject(), refreshing = false)
                    if (line.isNotEmpty()) run("text.insert", JSONObject().put("text", line), refreshing = false)
                }
            }
            metric("type", SystemClock.elapsedRealtime() - typed)
        }
    }

    fun backspace() {
        if (askLocked) return
        enqueue { editing { run("text.backspace", JSONObject(), refreshing = false) } }
    }

    fun canPerform(command: OfficeCommand): Boolean {
        if (engine == null || DocsWordCraftCommand.of(command) == null) return false
        return when (command) {
            OfficeCommand.UNDO -> canUndo
            OfficeCommand.REDO -> canRedo
            OfficeCommand.NEXT_CELL, OfficeCommand.PREVIOUS_CELL -> inTable
            else -> true
        }
    }

    fun perform(command: OfficeCommand) {
        DocsWordCraftCommand.of(command)?.let(::apply)
    }

    /**
     * Runs one WordCraft command after the queued ones: an edit redraws from the paragraph it touched; undo and redo
     * (which can change anything) redraw every page; the rest (select all) only move the selection.
     */
    fun apply(command: DocsWordCraftCommand) {
        if (askLocked && command.changesDocument) return
        enqueue { applyNow(command) }
    }

    private suspend fun applyNow(command: DocsWordCraftCommand) {
        when {
            command.edits -> editing { run(command.id, command.params, refreshing = false) }
            command.id == "edit.undo" || command.id == "edit.redo" -> {
                run(command.id, command.params, refreshing = false)
                refresh(invalidate = 0 to 0f)
            }
            else -> run(command.id, command.params)
        }
    }

    // Find and Replace (the editor's find bar, on WordCraft)

    /** The text WordCraft last searched for (`edit.find`); later steps use `edit.findNext`/`findPrevious`. */
    private var findText: String? = null
    private var findOptions = DocsFindOptions()

    /** Selects the next (or previous) match of [text] and reveals it; [done] gets (match number from 1, count). */
    fun find(text: String, forward: Boolean, options: DocsFindOptions = DocsFindOptions(), done: (Int, Int) -> Unit) = enqueue {
        var result: JSONObject?
        if (text != findText || options != findOptions) {
            findText = text
            findOptions = options
            result = run("edit.find", options.params(JSONObject().put("text", text)), refreshing = forward)
            if (!forward) result = run("edit.findPrevious", JSONObject())
        } else {
            result = run(if (forward) "edit.findNext" else "edit.findPrevious", JSONObject())
        }
        val count = result?.optInt("count") ?: 0
        val index = if (result?.has("index") == true) result.optInt("index") + 1 else if (count > 0) 1 else 0
        onUpdate?.invoke(DocsCanvasUpdate(reveal = true))
        done(index, count)
    }

    /** Replaces the selected match (when it is one) and goes to the next; [done] gets the matches left. */
    fun replace(text: String, with: String, options: DocsFindOptions = DocsFindOptions(), done: (Int) -> Unit) {
        if (!askLocked) enqueue { replaceNow(text, with, options, done) }
    }

    private suspend fun replaceNow(text: String, with: String, options: DocsFindOptions, done: (Int) -> Unit) {
        if (text != findText || options != findOptions) {
            findText = text
            findOptions = options
            run("edit.find", options.params(JSONObject().put("text", text)), refreshing = false)
        }
        var remaining = 0
        editing { remaining = run("edit.replace", options.params(JSONObject().put("text", text).put("with", with)), refreshing = false)?.optInt("remaining") ?: 0 }
        onUpdate?.invoke(DocsCanvasUpdate(reveal = true))
        done(remaining)
    }

    /** Replaces every match as one undo step; [done] gets how many. */
    fun replaceAll(text: String, with: String, options: DocsFindOptions = DocsFindOptions(), done: (Int) -> Unit) {
        if (askLocked) return
        enqueue { replaceAllNow(text, with, options, done) }
    }

    private suspend fun replaceAllNow(text: String, with: String, options: DocsFindOptions, done: (Int) -> Unit) {
        var replaced = 0
        editing { replaced = run("edit.replaceAll", options.params(JSONObject().put("text", text).put("with", with)), refreshing = false)?.optInt("replaced") ?: 0 }
        findText = null
        done(replaced)
    }

    /** A paragraph style by id (the Docs gallery's; null is Normal). */
    fun applyStyle(id: String?) = apply(DocsWordCraftCommand.style(id ?: "Normal"))

    /** Dark mode: WordCraft draws the page dark (lightness inverted, hues and pictures kept), so every tile again. */
    fun setDark(on: Boolean) {
        if (on == dark) return
        dark = on
        enqueue {
            run("view.darkMode", JSONObject().put("value", on), refreshing = false)
            refresh(invalidate = 0 to 0f)
        }
    }

    /** The document's plain text (tests). */
    suspend fun text(): String {
        val engine = engine ?: return ""
        val out = engine.run(JSONObject().put("id", "document.text").put("params", JSONObject()).toString(), revision).json()
        return out.optJSONObject("result")?.optString("text").orEmpty()
    }

    /** One tile at [scale] pixels per point. */
    suspend fun tile(key: DocsTileKey, area: DocsRect, scale: Float): Bitmap? {
        val engine = engine ?: return null
        val started = SystemClock.elapsedRealtime()
        val raster = engine.raster(key.page, area.x.toDouble(), area.y.toDouble(), area.w.toDouble(), area.h.toDouble(), scale.toDouble())
        metric("tile", SystemClock.elapsedRealtime() - started, raster.width.toLong() * raster.height)
        return withContext(Dispatchers.Default) {
            // Premultiplied RGBA is ARGB_8888's memory layout on Android (R, G, B, A bytes, premultiplied).
            Bitmap.createBitmap(raster.width, raster.height, Bitmap.Config.ARGB_8888).apply {
                copyPixelsFromBuffer(ByteBuffer.wrap(raster.pixels))
            }
        }
    }

    /**
     * Runs [work] after every call queued before it and returns its result; its error goes to the caller (not to
     * [failure]), so the caller decides what to show.
     */
    suspend fun <T> queued(work: suspend (DocsEngine) -> T): T {
        val result = CompletableDeferred<T>()
        enqueue {
            try {
                val engine = engine ?: throw DocsEngine.BridgeException(2, "", "The document is closed.")
                result.complete(work(engine))
            } catch (e: Throwable) {
                result.completeExceptionally(e)
            } finally {
                // The scope was cancelled before the work ran: the caller isn't left waiting.
                if (!result.isCompleted) result.completeExceptionally(IllegalStateException("The document is closed."))
            }
        }
        return result.await()
    }

    // D3's actions on the editor's session (the agent tool, Ask Senko).

    /** The agent's prepared edit on the editor's document: the summary and the `.docx` to persist, then [agentCommit]. */
    suspend fun agentPrepare(ops: ByteArray): DocsEngine.PreparedEdit = queued { engine ->
        refuseIfLocked(owner = false)
        engine.prepareAgentEdit(ops, revision)
    }

    /**
     * iOS review M2: an agent write that isn't Ask Senko's own ([owner]) is refused `busy` inside its queued step while the
     * document is held, so one checked before the hold and queued after the history mark never lands inside the message's
     * "Senko Edit" step.
     */
    private fun refuseIfLocked(owner: Boolean) {
        if (askLocked && !owner) throw com.usesenko.app.office.core.DocsCoreException("busy", com.usesenko.app.office.docs.ask.DocsAsk.Refusal.BUSY)
    }

    /** Keeps the prepared edit: one "Senko Edit" undo step; the canvas redraws every page. */
    suspend fun agentCommit() = queued { engine ->
        revision = engine.commitEdit(revision).revision
        savedRevision = revision
        refresh(invalidate = 0 to 0f, pagesChanged = true)
    }

    /**
     * The agent's edit as one queued step (review I-2): prepare, [beforeWrite] (the editor holds its autosave), [write]
     * the prepared .docx, commit as one "Senko Edit" undo step and redraw. Nothing queued after it (typing, taps) runs
     * in between, so no call meets the pending edit's `stale`.
     */
    suspend fun agentApply(ops: ByteArray, beforeWrite: () -> Unit, write: (ByteArray) -> Unit, owner: Boolean = false): String = queued { engine ->
        refuseIfLocked(owner)
        applyPrepared(engine, ops, beforeWrite, write, reveal = owner)
    }

    /**
     * `append`'s edit as one queued step: the last block's id is read in the same step as the edit, so typing into that
     * block meanwhile can't make the id stale (review I-2).
     */
    suspend fun agentAppend(markdown: String, beforeWrite: () -> Unit, write: (ByteArray) -> Unit, owner: Boolean = false): String = queued { engine ->
        refuseIfLocked(owner)
        val ids = engine.readBlocks("markdown", null).json().optJSONArray("ids")
        val last = if (ids == null || ids.length() == 0) "start" else ids.getString(ids.length() - 1)
        val ops = org.json.JSONArray().put(JSONObject().put("op", "insert_after").put("id", last).put("markdown", markdown))
        applyPrepared(engine, ops.toString().toByteArray(), beforeWrite, write, reveal = owner)
    }

    /**
     * Prepare, write, commit and redraw (inside a queued step). [reveal]: Ask Senko's own edit, which the page scrolls into
     * view above the panel (Task 7); another chat's write leaves the scroll alone.
     */
    private suspend fun applyPrepared(engine: DocsEngine, ops: ByteArray, beforeWrite: () -> Unit, write: (ByteArray) -> Unit, reveal: Boolean = false): String {
        val before = textIndex
        val prepared = engine.prepareAgentEdit(ops, revision)
        try {
            beforeWrite()
            write(prepared.docx)
        } catch (e: Exception) {
            runCatching { engine.cancelEdit() }
            throw e
        }
        revision = engine.commitEdit(revision).revision
        savedRevision = revision
        refresh(invalidate = 0 to 0f, pagesChanged = true, revealFrom = before.takeIf { reveal })
        return prepared.summary
    }

    suspend fun agentCancel() {
        runCatching { queued { engine -> engine.cancelEdit() } }
    }

    // Ask Senko's one Undo per message (WD_HISTORY_MARK/SQUASH/UNMARK, phase 5 Task 1)

    /** Marks where the undo history stands (Senko's first change of a message), after the queued calls. */
    suspend fun historyMark(): Long = queued { engine -> engine.historyMark() }

    /**
     * Folds every change since the mark into one undo step at the current revision, then reads the undo state again.
     * Returns the revision after it (the panel Undo's guard).
     */
    suspend fun historySquash(label: String = "Senko Edit"): Long = queued { engine ->
        revision = engine.historySquash(revision, label)
        refresh()
        revision
    }

    /** Drops the mark (nothing changed, or the message ended without folding). */
    suspend fun historyUnmark() = queued { engine -> engine.historyUnmark() }

    /**
     * Ask Senko's panel Undo: one `edit.undo` while the document is still at [expected] (the squash's revision), then every
     * page redraws. False, with nothing undone, when anything changed the document since.
     */
    suspend fun undoSenkoStep(expected: Long): Boolean = queued { _ ->
        if (revision != expected || !canUndo) return@queued false
        run("edit.undo", JSONObject(), refreshing = false)
        refresh(invalidate = 0 to 0f)
        revision != expected
    }

    // Clipboard (review C-1): WordCraft's edit.copy, edit.cut, edit.paste and edit.pasteSpecial.

    /**
     * What a paste brings from the system clipboard: HTML from another app (kept formatted by WordCraft's importer),
     * else plain text. WordCraft's own copy keeps its formatting when the clipboard's text is still that copy's.
     */
    data class Clipboard(val html: String? = null, val text: String? = null) {
        val isEmpty: Boolean get() = html == null && text == null
    }

    /** The selection's text for the system clipboard (WordCraft keeps the formatted copy); null for a caret. */
    suspend fun copySelection(): String? = queued { _ ->
        // A caret copies nothing (WordCraft refuses the command without a selection).
        if (isCollapsed) return@queued null
        run("edit.copy", JSONObject(), refreshing = false)?.optString("text")?.takeIf { it.isNotEmpty() }
    }

    /** Copies the selection, then deletes it (one undo step); its text for the system clipboard. */
    suspend fun cutSelection(): String? = if (askLocked) null else queued { _ ->
        if (isCollapsed) return@queued null
        var text: String? = null
        editing { text = run("edit.cut", JSONObject(), refreshing = false)?.optString("text") }
        text?.takeIf { it.isNotEmpty() }
    }

    /** Pastes at the selection: HTML, else plain text (one undo step). */
    fun paste(clipboard: Clipboard) {
        if (clipboard.isEmpty || askLocked) return
        enqueue {
            editing {
                val html = clipboard.html
                val text = clipboard.text
                if (html != null) {
                    val params = JSONObject().put("as", "html").put("html", html)
                    if (text != null) params.put("text", text)
                    run("edit.pasteSpecial", params, refreshing = false)
                } else if (text != null) {
                    run("edit.paste", JSONObject().put("text", text), refreshing = false)
                }
            }
        }
    }

    /** Waits for every queued call (tests). */
    suspend fun idle() {
        while (true) {
            val current = tail ?: return
            current.join()
            if (tail === current) return
        }
    }

    private fun enqueue(work: suspend () -> Unit) {
        val previous = tail
        queued += 1
        tail = scope.launch {
            previous?.join()
            try {
                work()
            } catch (e: DocsEngine.BridgeException) {
                failure = e.message
                Log.w(TAG, "WordCraft: ${e.code} ${e.message}")
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                // Review I-6: a malformed answer (JSON) is reported, never a crash, and later saves still run.
                failure = e.message ?: e.javaClass.simpleName
                Log.w(TAG, "WordCraft: ${e.javaClass.simpleName} ${e.message}")
            } finally {
                queued -= 1
            }
            if (queued == 0) {
                // An edit whose read was folded into a later one, with no later read: read now (review I-4).
                if (pendingInvalidate != null) {
                    try {
                        refresh()
                    } catch (e: kotlinx.coroutines.CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        failure = e.message ?: e.javaClass.simpleName
                    }
                }
                // The last of a burst: hand the changed document over to be written.
                saveIfChanged()
            }
        }
    }

    private suspend fun saveIfChanged() {
        val engine = engine ?: return
        val callback = onSaved ?: return
        if (revision == savedRevision) return
        val at = revision
        try {
            val saved = engine.save("docx")
            savedRevision = at
            callback(saved.bytes)
        } catch (e: DocsEngine.BridgeException) {
            failure = e.message
            onSaveFailed?.invoke()
        }
    }

    private suspend fun hit(page: Int, x: Float, y: Float): DocsPos? {
        val engine = engine ?: return null
        val out = engine.hit(JSONObject().put("page", page).put("x", x.toDouble()).put("y", y.toDouble()).toString()).json()
        return DocsPos.from(out.optJSONObject("pos"))
    }

    private suspend fun caret(pos: DocsPos, hint: Int?): DocsCaret? {
        val engine = engine ?: return null
        val request = JSONObject().put("pos", pos.json())
        if (hint != null) request.put("pageHint", hint)
        return DocsCaret.from(engine.hit(request.toString()).json().optJSONObject("caret"))
    }

    /** Runs one command at the current revision and takes its revision and selection; returns its result. */
    private suspend fun run(id: String, params: JSONObject, refreshing: Boolean = true): JSONObject? {
        val engine = engine ?: return null
        val answer = engine.run(JSONObject().put("id", id).put("params", params).toString(), revision).json()
        if (answer.has("revision")) revision = answer.getLong("revision")
        answer.optJSONObject("result")?.let { result ->
            val a = DocsPos.from(result.optJSONObject("anchor"))
            val f = DocsPos.from(result.optJSONObject("focus"))
            if (a != null && f != null) { anchor = a; focus = f }
        }
        if (refreshing) refresh()
        return answer.optJSONObject("result")
    }

    /** An edit: the paragraph tops before and after it bound what must be drawn again. */
    /** Where a folded edit's redraw starts (review I-4); the next read takes it. */
    private var pendingInvalidate: Pair<Int, Float>? = null

    private fun earlier(a: Pair<Int, Float>?, b: Pair<Int, Float>?): Pair<Int, Float>? = when {
        a == null -> b
        b == null -> a
        else -> minOf(a, b, compareBy({ it.first }, { it.second }))
    }

    private suspend fun editing(work: suspend () -> Unit) {
        val before = paragraphTop(selectionStart)
        work()
        // Review I-4: with more calls waiting (a typing burst), this edit's read is folded into the next one: only where
        // its redraw starts is kept, so the document is read once per burst, not once per keystroke.
        if (queued > 1) {
            pendingInvalidate = earlier(pendingInvalidate, before?.let { it.page to it.top } ?: (0 to 0f))
            return
        }
        val after = paragraphTop(selectionStart)
        val top = listOfNotNull(before, after).minWithOrNull(compareBy({ it.page }, { it.top }))
        refresh(invalidate = top?.let { it.page to it.top } ?: (0 to 0f))
    }

    private suspend fun paragraphTop(pos: DocsPos) = caret(DocsPos(pos.path, 0, pos.story), focusCaret?.page)

    private suspend fun refresh(invalidate: Pair<Int, Float>? = null, pagesChanged: Boolean = false, revealFrom: DocsTextIndex? = null) {
        val engine = engine ?: return
        @Suppress("NAME_SHADOWING") val invalidate = earlier(invalidate, pendingInvalidate)
        pendingInvalidate = null
        val output = engine.inspect()
        // The answer grows with the document: parse it off the main thread.
        val (inspected, index) = withContext(Dispatchers.Default) {
            val json = output.json()
            json to DocsTextIndex(json.optJSONObject("document")?.optJSONArray("blocks"))
        }
        val document = inspected.optJSONObject("document") ?: JSONObject()
        val blocks = document.optJSONArray("blocks")
        textIndex = index
        canUndo = document.optBoolean("canUndo")
        canRedo = document.optBoolean("canRedo")
        context = DocsEditorContext.from(inspected.optJSONObject("editor"))
        inspected.optJSONObject("selection")?.let { s ->
            val a = DocsPos.from(s.optJSONObject("anchor"))
            val f = DocsPos.from(s.optJSONObject("focus"))
            if (a != null && f != null) { anchor = a; focus = f }
        }
        selectedPicture?.let { picture ->
            if (minOf(anchor, focus) != picture.pos || maxOf(anchor, focus).off != picture.pos.off + 3) selectedPicture = null
        }
        document.optJSONArray("sections")?.optJSONObject(0)?.optJSONObject("props")?.let { p ->
            val width = p.optDouble("pageW", 612.0).toFloat()
            val left = p.optDouble("marginLeft", 72.0).toFloat()
            val right = p.optDouble("marginRight", 72.0).toFloat()
            if (width - right > left) column = left to width - right
            val height = p.optDouble("pageH", 792.0).toFloat()
            margins = p.optDouble("marginTop", 72.0).toFloat() to height - p.optDouble("marginBottom", 72.0).toFloat()
        }
        val count = inspected.optInt("pages", pages.size)
        var changed = pagesChanged
        if (count != pages.size || pagesChanged) {
            pages = (0 until count).map { index ->
                if (!pagesChanged && index < pages.size) pages[index]
                else engine.page(index).json().let { it.optDouble("width", 612.0).toFloat() to it.optDouble("height", 792.0).toFloat() }
            }
            changed = true
        }
        paragraphs = if (wantsParagraphs && blocks != null) readParagraphs(blocks) else emptyList()
        focusCaret = caret(focus, focusCaret?.page)
        anchorCaret = if (anchor == focus) focusCaret else caret(anchor, anchorCaret?.page)
        selectionRects = if (anchor == focus) emptyList() else {
            val request = JSONObject().put("anchor", anchor.json()).put("focus", focus.json())
                .put("pageHint", minOf(anchorCaret?.page ?: 0, focusCaret?.page ?: 0))
            DocsSelectionRects.parse(engine.hit(request.toString()).json())
        }
        engine.run("""{"id":"format.state","params":{}}""", revision).json().optJSONObject("result")?.let { r ->
            bold = r.optBoolean("bold")
            italic = r.optBoolean("italic")
            underline = r.optBoolean("underline")
            styleId = r.optString("style", "Normal")
            strike = r.optBoolean("strike")
            vertAlign = DocsParagraphState.vertAlign(r.optBoolean("superscript"), r.optBoolean("subscript"))
            font = r.optString("font").takeIf { r.has("font") && !r.isNull("font") && it.isNotEmpty() }
            halfPoints = DocsParagraphState.halfPoints(if (r.has("size") && !r.isNull("size")) r.optDouble("size") else null)
        }
        // The caret paragraph's alignment and list (WordCraft's resolved paragraph properties).
        val story = focus.json().get("story")
        val paragraph = engine.run(JSONObject().put("id", "document.paragraph")
            .put("params", JSONObject().put("path", org.json.JSONArray(focus.path)).put("story", story)).toString(), revision).json()
        val resolved = paragraph.optJSONObject("result")?.optJSONObject("resolved")
        align = DocsParagraphState.align(resolved?.optString("align")?.takeIf { it.isNotEmpty() })
        val numbering = resolved?.optJSONObject("numbering")
        val num = numbering?.optInt("num") ?: 0
        if (num != 0) {
            val level = numbering?.optInt("level") ?: 0
            val levels = runCatching {
                engine.run(JSONObject().put("id", "list.get").put("params", JSONObject().put("num", num)).toString(), revision)
                    .json().optJSONObject("result")?.optJSONArray("levels")
            }.getOrNull()
            list = DocsParagraphState.listKind(levels?.optJSONObject(level)?.optString("format")?.takeIf { it.isNotEmpty() })
            listLevel = level
        } else {
            list = null
            listLevel = null
        }
        val revealEdit = revealFrom?.let { index.changedBlocks(it) }?.let { blocks ->
            val first = caret(DocsPos(listOf(blocks.first), 0), null)
            val last = if (blocks.last == blocks.first) first else caret(DocsPos(listOf(blocks.last), 0), first?.page)
            if (first != null && last != null) first to last else null
        }
        onUpdate?.invoke(DocsCanvasUpdate(invalidate, changed, revealEdit = revealEdit))
        onState?.invoke()
    }

    private suspend fun readParagraphs(blocks: org.json.JSONArray): List<Paragraph> {
        val out = mutableListOf<Paragraph>()
        for (i in 0 until blocks.length()) {
            if (out.size >= MAX_ACCESSIBLE_PARAGRAPHS) break
            val block = blocks.optJSONObject(i) ?: continue
            val text = block.optString("text")
            // Empty paragraphs have nothing to read.
            if (block.optString("type") != "paragraph" || text.isEmpty()) continue
            val index = block.optInt("index", i)
            val first = caret(DocsPos(listOf(index), 0), out.lastOrNull()?.last?.page) ?: continue
            val length = block.optInt("len")
            val last = caret(DocsPos(listOf(index), length), first.page) ?: continue
            out += Paragraph(index, text, DocsAccessibility.headingLevel(block.optString("style").ifEmpty { null }), first, last,
                readLines(index, text, length, first.page))
        }
        return out
    }

    /**
     * A paragraph's lines (review I-7): WordCraft's selection rectangles over the whole paragraph are its lines; a point
     * hit at each end gives the line's text.
     */
    private suspend fun readLines(block: Int, text: String, length: Int, page: Int): List<Line> {
        val engine = engine ?: return emptyList()
        val request = JSONObject().put("anchor", DocsPos(listOf(block), 0).json()).put("focus", DocsPos(listOf(block), length).json())
            .put("pageHint", page)
        val rects = DocsSelectionRects.parse(engine.hit(request.toString()).json())
        val bytes = text.toByteArray(Charsets.UTF_8)
        suspend fun offset(on: Int, x: Float, y: Float): Int? {
            val pos = DocsPos.from(engine.hit(JSONObject().put("page", on).put("x", x.toDouble()).put("y", y.toDouble()).toString())
                .json().optJSONObject("pos")) ?: return null
            return if (pos.path == listOf(block)) minOf(pos.off, bytes.size) else null
        }
        // Each line starts where a point hit at its left edge lands; it ends where the next one starts, so the spaces a line
        // wraps at stay with it and the lines together are the paragraph.
        val starts = mutableListOf<Int>()
        rects.forEachIndexed { i, (on, rect) ->
            if (i == 0) {
                starts += 0
            } else {
                val start = offset(on, rect.x + 0.5f, rect.y + rect.h / 2) ?: starts[i - 1]
                starts += maxOf(starts[i - 1], start)
            }
        }
        return rects.mapIndexed { i, (on, rect) ->
            val start = starts[i]
            val end = if (i + 1 < starts.size) starts[i + 1] else bytes.size
            Line(on, rect, start, end, String(bytes, start, end - start, Charsets.UTF_8))
        }
    }

    /** TalkBack activated a line: the caret goes to [offset] (UTF-8) in paragraph [block]. */
    fun placeCaret(block: Int, offset: Int) = enqueue { run("caret.set", JSONObject().put("pos", DocsPos(listOf(block), offset).json())) }

    /** TalkBack activated a paragraph: the caret goes to its start. */
    fun placeCaret(block: Int) = enqueue { run("caret.set", JSONObject().put("pos", DocsPos(listOf(block), 0).json())) }

    private fun metric(kind: String, ms: Long, pixels: Long = 0) {
        if (BuildConfig.DEBUG) Log.i(TAG, "metric $kind $ms ms $pixels px")
    }

    companion object {
        private const val TAG = "DocsCanvas"
        /** Most paragraphs TalkBack gets nodes for. */
        const val MAX_ACCESSIBLE_PARAGRAPHS = 400
        /** How near a table border (page points) a double tap must be to fit its column. */
        const val BORDER_REACH = 6.0
    }
}
