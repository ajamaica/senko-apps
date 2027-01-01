package com.usesenko.app.office.editor

import android.icu.text.BreakIterator
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.office.core.DocAutosaveScheduler
import com.usesenko.app.office.core.DocScheduledWork
import com.usesenko.app.office.core.DocsCoreException
import com.usesenko.app.office.core.DocsCoreSession
import com.usesenko.app.office.core.DocsOpenDocument
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.core.OfficeLayout
import com.usesenko.app.office.docs.editor.DocsCanvasCore
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.docs.editor.DocsEditorContext
import com.usesenko.app.office.docs.editor.DocsFindOptions
import com.usesenko.app.office.docs.editor.DocsEditorTool
import com.usesenko.app.office.docs.editor.DocsToolForm
import com.usesenko.app.office.docs.editor.DocsToolGroup
import com.usesenko.app.office.docs.editor.DocsToolStep
import com.usesenko.app.office.docs.editor.DocsTools
import com.usesenko.app.office.docs.editor.DocsListKind
import com.usesenko.app.office.docs.editor.DocsWordCraftCommand
import com.usesenko.app.office.docs.ask.DocsAsk
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.roundToLong

/** Autosave on the main thread's looper (design spec §9). iOS mirror: TaskAutosaveScheduler. */
class HandlerAutosaveScheduler(private val handler: Handler = Handler(Looper.getMainLooper())) : DocAutosaveScheduler {
    override fun schedule(delayMs: Long, work: () -> Unit): DocScheduledWork {
        val runnable = Runnable(work)
        handler.postDelayed(runnable, delayMs)
        return DocScheduledWork { handler.removeCallbacks(runnable) }
    }

    companion object {
        /** The editor screen's scheduler; tests put in one whose timer they control (review M7). */
        @androidx.annotation.VisibleForTesting
        internal var forScreen: () -> DocAutosaveScheduler = { HandlerAutosaveScheduler() }
    }
}

/**
 * The Android editor for one document (design spec §5–6). WordCraft edits the document ([DocsCanvasSession], attached
 * with [attachWordCraft], drawn by `DocsCanvasView`); this model holds what the chrome shows (the format at the
 * selection, undo, find, the banner, Ask Senko's requests, the sheets and pickers), runs the chrome's commands on WordCraft, and hands
 * WordCraft's `.docx` to the autosaving session. Main thread only. iOS mirror: OfficeEditorModel.swift.
 */
class OfficeEditorModel(
    val session: DocumentSession,
    private val store: DocumentStore,
    /** Where exports go, each in its own folder; the app passes [OfficeExport.root]. */
    private val exportRoot: File,
) : DocsOpenDocument {
    enum class Trait { BOLD, ITALIC, UNDERLINE, STRIKE }

    /**
     * What the formatting sheet shows: each value is the one shared by the whole selection (or at the caret), as
     * WordCraft reports it, or null when it is the default or mixed.
     */
    data class SelectionFormat(
        val traits: Set<Trait> = emptySet(),
        val font: String? = null,
        val size: Int? = null,
        val color: String? = null,
        val highlight: String? = null,
        val vertAlign: String? = null,
        val align: String? = null,
        val style: String? = null,
        val indent: Int? = null,
        /** The touched paragraphs have different styles (Normal included), so no style or style size applies to all. */
        val stylesMixed: Boolean = false,
        /** The caret paragraph's list kind, and its level. */
        val list: DocsListKind? = null,
        val listLevel: Int? = null,
    )

    var format by mutableStateOf(SelectionFormat())
        private set

    /**
     * The page the page view lays out (SPEC "Wide layout, ribbon, shortcuts and pointer" 2), in twips: WordCraft's first
     * page and text column; a Letter page until WordCraft has laid it out. iOS mirror: page.
     */
    var page by mutableStateOf(OfficeLayout.LETTER_PAGE)
        private set

    /** The body's text width in twips (SPEC "Section width"), which sizes the page column. */
    val textWidth: Int get() = (page.width - page.left - page.right).toInt()

    /** SystemClock.uptimeMillis() of the last agent edit while its "Updated by Senko" banner shows (SPEC F.4). */
    var agentUpdate by mutableStateOf<Long?>(null)
        private set

    /** The WordCraft session editing the document; null only until [attachWordCraft] runs (right after opening). */
    var wordcraft: DocsCanvasSession? = null
        private set

    fun attachWordCraft(session: DocsCanvasSession) {
        wordcraft = session
        // WordCraft's `.docx` is what the DocumentSession writes (autosave, Done, backgrounding, rename).
        session.onSaved = { bytes ->
            this.session.externalEdit(bytes)
            refreshState()
        }
        // A failed WordCraft save shows as the session's failure (review I-1), never as "Saved".
        session.onSaveFailed = {
            this.session.externalSaveFailed()
            refreshState()
        }
        session.onControlTap = ::tapped
        session.onState = {
            val traits = buildSet {
                if (session.bold) add(Trait.BOLD)
                if (session.italic) add(Trait.ITALIC)
                if (session.underline) add(Trait.UNDERLINE)
                if (session.strike) add(Trait.STRIKE)
            }
            val next = SelectionFormat(
                traits = traits, style = session.styleId.takeIf { it != "Normal" }, font = session.font, size = session.halfPoints,
                vertAlign = session.vertAlign, align = session.align, list = session.list, listLevel = session.listLevel,
            )
            if (format != next) format = next
            canUndo = session.canUndo
            canRedo = session.canRedo
            if (revision != session.revision) revision = session.revision
            // The "Updated by Senko" banner hides on the next local edit (SPEC F.4): the document moved on from the agent's.
            if (agentUpdate != null && session.revision != agentRevision) agentUpdate = null
            inTable = session.inTable
            val input = DocsTools.Input(session.context, !session.isCollapsed, session.inTable)
            if (toolInput != input) toolInput = input
            pageOf(session)?.let { if (it != page) page = it }
            // A picture WordCraft has selected gets the picture actions (review I-9).
            selectedPicture = session.selectedPicture != null
        }
    }

    /** WordCraft's first page and text column as the page view's page, or null before WordCraft laid it out. */
    private fun pageOf(session: DocsCanvasSession): OfficeLayout.Page? {
        val (width, _) = session.pages.firstOrNull() ?: return null
        if (width <= 0f) return null
        val left = (session.column.first * 20).roundToLong()
        val right = ((width - session.column.second) * 20).roundToLong()
        val twips = (width * 20).roundToLong()
        if (left < 0 || right < 0 || twips - left - right <= 0) return null
        return OfficeLayout.Page(twips, left, right)
    }

    /**
     * The agent tool's view of this document: the editor's own WordCraft session ([DocsOpenDocument.coreSession]). While
     * Ask Senko holds the document, a write through it is refused busy (reads go on): the holder's own chat writes through
     * the host instead (DocsEditorHost.messageHost, DocsOffloadHandler).
     */
    override val coreSession: DocsCoreSession?
        get() = wordcraft?.let { canvas ->
            DocsCanvasCore(
                canvas, prepare = { prepareForAgent() }, beforeWrite = { session.holdAutosave() },
                canWrite = { if (askHolding) DocsCoreException("busy", DocsAsk.Refusal.BUSY) else null },
            ) { agentEdited() }
        }

    /**
     * The agent's edit was written to the file and kept on WordCraft: the session takes the file as saved, and the banner
     * shows, unless Ask Senko holds the document (its writes are the panel's, with its own Undo).
     */
    private fun agentEdited() {
        session.adoptWrittenFile()
        refreshState()
        if (askHolding) return
        agentRevision = wordcraft?.revision
        agentUpdate = SystemClock.uptimeMillis()
    }

    /** WordCraft's revision, as the chrome last saw it (Ask Senko's panel follows it). */
    var revision by mutableLongStateOf(1L)
        private set

    /** WordCraft's revision right after the agent's edit: a later one is a local edit. */
    private var agentRevision: Long? = null

    /** WordCraft's caret is in a table cell (the ribbon shows its Table tab). */
    var inTable by mutableStateOf(false)
        private set

    /** The ribbon's Table tab shows while WordCraft's caret is in a table. */
    val tableTabAvailable: Boolean get() = inTable
    /** The traits on at the caret or across the whole selection. */
    val traits: Set<Trait> get() = format.traits
    var canUndo by mutableStateOf(false)
        private set
    var canRedo by mutableStateOf(false)
        private set
    var state by mutableStateOf(session.state)
        private set
    var errorMessage by mutableStateOf<String?>(null)
    var title by mutableStateOf(session.target.nameWithoutExtension)
        private set

    /** What the Insert tab or a picture's actions ask the screen to present (pictures section). */
    var pictureRequest by mutableStateOf<PictureRequest?>(null)
    /** WordCraft has a picture selected: the picture actions show. */
    var selectedPicture by mutableStateOf(false)
        private set

    /** The top bar, the keyboard bar or the format sheet asked for Ask Senko's panel (the screen opens it). */
    var askRequested by mutableStateOf(false)
    /** The request puts the editor's selection on the panel's chip (the keyboard bar, the format sheet). */
    var askWithSelection = false
        private set

    /**
     * Set once [deleteDocument] succeeds. The file is gone, so nothing may write, reload or report a conflict for it
     * again. This state is terminal.
     */
    var deleted = false
        private set

    /** The point size the selection shows: its own, or its paragraph style's; null when styles differ. */
    val displayedPoints: Int?
        get() {
            format.size?.let { return it / 2 }
            if (format.stylesMixed) return null
            return OfficeLooks.look(format.style).points.toInt()
        }

    // Formatting

    /** Setting a family; Default (null) removes it. */
    fun setFont(family: String?) {
        DocsWordCraftCommand.font(family)?.let(::apply)
    }

    /** [halfPoints] as Word counts them; null is the style's size. */
    fun setSize(halfPoints: Int?) {
        DocsWordCraftCommand.size(halfPoints)?.let(::apply)
    }

    /** A hex color such as "C00000"; null is automatic. */
    fun setColor(hex: String?) = apply(DocsWordCraftCommand.color(hex))

    /** A highlight name such as "yellow"; null removes it. */
    fun setHighlight(name: String?) = apply(DocsWordCraftCommand.highlight(name))

    /** Word's Clear Formatting. */
    fun clearFormatting() = apply(DocsWordCraftCommand.CLEAR_FORMATTING)

    /** A paragraph style id such as "Heading1"; null is Normal. */
    fun applyStyle(id: String?) {
        if (!editable) return
        wordcraft?.applyStyle(id)
    }

    /** The gallery styles: WordCraft knows Word's built-in styles by name (`para.style`), whatever the file defines. */
    val availableStyles: List<Pair<String?, String>> get() = GALLERY_STYLES

    private fun apply(command: DocsWordCraftCommand) {
        if (!editable) return
        wordcraft?.apply(command)
    }

    // Tables (WordCraft's `table.*`). iOS mirror: TableCommand, canRun, run.

    enum class TableCommand {
        INSERT_ROW_ABOVE, INSERT_ROW_BELOW, INSERT_COLUMN_LEFT, INSERT_COLUMN_RIGHT, DELETE_ROW, DELETE_COLUMN, DELETE_TABLE;

        val isColumnCommand: Boolean get() = this == INSERT_COLUMN_LEFT || this == INSERT_COLUMN_RIGHT || this == DELETE_COLUMN
    }

    /** Whether [command] can run now: the caret is in a table. */
    fun canRun(command: TableCommand): Boolean = editable && inTable

    fun run(command: TableCommand) {
        if (!canRun(command)) return
        apply(DocsWordCraftCommand.table(command))
    }

    /** Insert › Table: a new [rows] × [columns] table at the caret. */
    fun insertTable(rows: Int, columns: Int) = apply(DocsWordCraftCommand.table(rows, columns))

    // Tools (Review, Layout, View, the contextual tab, and the extra ones of Home and Insert). iOS mirror: the same.

    /** What the tools are built from, as of WordCraft's last read. */
    var toolInput by mutableStateOf(DocsTools.Input())
        private set
    /** A tool's form to show; the screen shows it and clears it. */
    var formRequest by mutableStateOf<DocsToolForm?>(null)

    fun tools(group: DocsToolGroup): List<DocsEditorTool> = DocsTools.tools(group, toolInput)

    /** The contextual tab's title (Chart, Diagram, Form Field, Header & Footer, WordArt); 0 when there is none. */
    val contextTitle: Int get() = DocsTools.contextTitle(toolInput.context)

    /** Whether [tool] can run now: one that changes the document waits while Ask Senko holds it. */
    fun canRun(tool: DocsEditorTool): Boolean = !deleted && wordcraft?.isOpen == true && (!tool.edits || editable)

    /** A tool's button: its commands run, or its form opens. (A menu's entries come here one by one.) */
    fun run(tool: DocsEditorTool) {
        if (!canRun(tool)) return
        if (tool.form != null) formRequest = tool.form else if (tool.steps.isNotEmpty()) run(tool.steps, tool.edits)
    }

    /** A form's Done: false (the form stays) when what was typed can't be used. */
    fun submit(form: DocsToolForm, values: Map<String, String>): Boolean {
        val steps = form.steps(values) ?: return false
        run(steps, edits = true)
        return true
    }

    private fun run(steps: List<DocsToolStep>, edits: Boolean) {
        if (edits && !editable) return
        wordcraft?.runTool(steps, edits) { errorMessage = it }
    }

    /**
     * A tap on a form field fills it in: a check box flips, a drop-down list offers its entries and a date asks for the
     * day. The others (text, a combo box) take typing.
     */
    private fun tapped(control: DocsEditorContext.Control) {
        if (!editable) return
        when (control.type) {
            "checkBox" -> DocsTools.controlTools(control).firstOrNull()?.let(::run)
            "dropDown" -> if (control.items.isNotEmpty()) formRequest = DocsTools.chooseForm(control)
            "date" -> run(DocsTools.dateForm(control))
        }
    }

    // Find and replace: WordCraft's own search selects each match; the bar's count follows its answers.

    /** Match Case, Whole Words and Wildcards (WordCraft's own search options); a change starts the search over. */
    var findOptions by mutableStateOf(DocsFindOptions())
        private set

    fun changeFindOptions(options: DocsFindOptions) {
        if (options == findOptions) return
        findOptions = options
        findTotal = 0
        findCurrent = null
        // The matches are counted again right away: the bar's arrows wait for a count.
        findNext()
    }

    private var findShown by mutableStateOf(false)
    private var query by mutableStateOf("")

    /** The find bar is open. */
    var showingFind: Boolean
        get() = findShown
        set(value) {
            if (value == findShown) return
            findShown = value
            findTotal = 0
            findCurrent = null
        }

    /** What find looks for, ignoring case; a new query has no current match. */
    var findQuery: String
        get() = query
        set(value) {
            if (value == query) return
            query = value
            findTotal = 0
            findCurrent = null
        }

    /** How many matches there are, and which is current (null: none), for the bar's "n of m". */
    var findTotal by mutableStateOf(0)
        private set
    var findCurrent by mutableStateOf<Int?>(null)
        private set

    fun findNext() = find(forward = true)
    fun findPrevious() = find(forward = false)

    private fun find(forward: Boolean) {
        val canvas = wordcraft ?: return
        if (query.isEmpty() || deleted) return
        val asked = query
        canvas.find(asked, forward, findOptions) { index, count ->
            if (query == asked) {
                findTotal = count
                findCurrent = if (count > 0) index - 1 else null
            }
        }
    }

    /** Done in the find bar. */
    fun closeFind() {
        findShown = false
        findQuery = ""
    }

    /** Replaces the current match and goes to the next one. */
    fun replaceCurrent(with: String) {
        val canvas = wordcraft ?: return
        if (query.isEmpty() || !editable) return
        val asked = query
        canvas.replace(asked, with, findOptions) { remaining -> if (query == asked) { findTotal = remaining; findCurrent = null } }
    }

    /** Replaces every match of the bar's query as one undo step. The count arrives later (WordCraft runs off the main thread). */
    fun replaceAll(with: String) {
        val canvas = wordcraft ?: return
        if (query.isEmpty() || !editable) return
        canvas.replaceAll(query, with, findOptions) { findTotal = 0; findCurrent = null }
    }

    // Pictures and page breaks (spec §6 "Insert" tab and "Image editing"). iOS mirror: the same commands.

    enum class PictureSource { PHOTOS, CAMERA, FILES }

    /** What the Insert tab or a picture's actions ask the screen to present; the screen clears it once it has it. */
    sealed interface PictureRequest {
        data class Insert(val source: PictureSource) : PictureRequest
        /** The alt text of the picture WordCraft has selected. */
        data object AltText : PictureRequest
        /** Replace the picture WordCraft has selected: the new one goes in over the selection. */
        data class Replace(val source: PictureSource) : PictureRequest
    }

    /** Inserts a picture at the caret (or in place of the selection, the selected picture included) as one undo step. */
    suspend fun insertImage(data: ByteArray) = insertImage { data }

    /**
     * Reads ([load]) and prepares the picture on [Dispatchers.IO] (DocImageImport); WordCraft inserts it.
     * [reencode] is for a camera capture, which has no format to keep.
     */
    suspend fun insertImage(reencode: Boolean = false, load: () -> ByteArray?) {
        if (!editable) return
        val prepared = withContext(Dispatchers.IO) { runCatching { load()?.let { DocImageImport.prepare(it, reencode) } }.getOrNull() }
        if (deleted) return
        if (prepared == null) {
            errorMessage = PICTURE_UNREADABLE
            return
        }
        apply(DocsWordCraftCommand.picture(prepared.data, OfficeLooks.pictureWidth(prepared.pixelWidth)))
    }

    /** Word's Insert › Page Break. */
    fun insertPageBreak() = apply(DocsWordCraftCommand.PAGE_BREAK)

    /** The alt text of the picture WordCraft has selected. */
    fun altText(): String = wordcraft?.selectedPicture?.alt.orEmpty()

    /** Blank removes the alt text. One undo step. */
    fun setAltText(alt: String) = apply(DocsWordCraftCommand("picture.altText", org.json.JSONObject().put("text", alt)))

    /** Deletes the picture WordCraft has selected. */
    fun deleteImage() {
        if (!editable) return
        selectedPicture = false
        wordcraft?.backspace()
    }

    // The page view's zoom (SPEC "Wide layout, ribbon, shortcuts and pointer" 3–4; plan rulings 1 and 5)

    private var zoomState by mutableStateOf(1f)
    /** The page view's zoom: 1 in the phone layout. Display only: no edit, nothing saved. */
    val pageZoom: Float get() = zoomState

    fun setPageZoom(zoom: Float) {
        if (deleted) return
        zoomState = zoom
    }

    // Commands (plan ruling 8): the format sheet, the ribbon, the keyboard bar, the top bar and the shortcuts run these.

    /** Set by [perform] (Find); the screen opens the find bar and clears it. */
    var findRequested by mutableStateOf(false)

    /** Whether [command]'s button is enabled (and offered) now; a refused command does nothing and records nothing. */
    fun canPerform(command: OfficeCommand): Boolean {
        if (deleted) return false
        if (command == OfficeCommand.FIND) return true
        // Ask Senko holds the document: only what leaves it as it is (select all, previous cell) still runs.
        if (askHolding && DocsWordCraftCommand.of(command)?.changesDocument != false) return false
        return wordcraft?.canPerform(command) ?: false
    }

    /** Runs [command] as its button does (one undo step), or nothing when [canPerform] is false. iOS mirror: perform(_:). */
    fun perform(command: OfficeCommand) {
        if (!canPerform(command)) return
        if (command == OfficeCommand.FIND) {
            findRequested = true
            return
        }
        wordcraft?.perform(command)
    }

    fun undo() = perform(OfficeCommand.UNDO)
    fun redo() = perform(OfficeCommand.REDO)

    private fun refreshState() {
        state = session.state
    }

    // File

    /** Counts the names that couldn't be given, so the Document menu's field goes back to the document's own. */
    var renamesRefused by mutableIntStateOf(0)
        private set

    /** Rename from the Document menu; the session keeps saving to the new name. */
    fun rename(newTitle: String) {
        // Ask Senko's message holds the document (final review I2): the close would save mid-message and the move would
        // pull the file out from under Senko's queued steps. Stop it first, as Delete.
        if (askHolding) {
            errorMessage = ASK_BUSY_MESSAGE
            renamesRefused++
            return
        }
        if (!session.close()) {
            errorMessage = SAVE_FIRST_MESSAGE
            renamesRefused++
            refreshState()
            return
        }
        try {
            val renamed = store.rename(session.target, newTitle)
            session.relocate(renamed)
            title = renamed.nameWithoutExtension
        } catch (e: Exception) {
            errorMessage = RENAME_FAILED_MESSAGE
            renamesRefused++
        }
        refreshState()
    }

    /** The name of the copy [duplicate] made, until the screen has said so. */
    var copied by mutableStateOf<String?>(null)

    /** Copy: the saved file duplicated beside the original as "‹name› copy". The original stays open. */
    suspend fun duplicate(): File? {
        if (deleted) return null
        if (askHolding) {
            errorMessage = ASK_BUSY_MESSAGE
            return null
        }
        wordcraft?.idle()
        if (!close()) {
            errorMessage = SAVE_FIRST_COPY_MESSAGE
            return null
        }
        return try {
            val file = session.target
            withContext(Dispatchers.IO) { store.duplicate(file) }.also { copied = it.nameWithoutExtension }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            errorMessage = COPY_FAILED_MESSAGE
            null
        }
    }

    /** Back in the app: WordCraft opens the file again when it changed and we had no edits. */
    fun checkForExternalChange() {
        if (deleted) return
        // Ask Senko holds the document: the check waits for the hold to end (iOS review M1). A reload would replace
        // WordCraft's document, and its history mark, under the message; checked then, an outside change meets the
        // message's save as a conflict, so neither the user's nor Senko's text is lost.
        if (askHolding) {
            externalCheckPending = true
            return
        }
        if (session.checkForExternalChange() == DocumentSession.ExternalChange.RELOADED) reloadWordCraft()
        refreshState()
    }

    /** The file on disk replaced the document (an outside change, Use the File's Version): WordCraft opens it again. */
    private fun reloadWordCraft() {
        val canvas = wordcraft ?: return
        val bytes = runCatching { com.usesenko.app.office.core.DocumentStore.readInPlace(session.target) }.getOrNull() ?: return
        canvas.reload(session.target.name, bytes)
    }

    fun keepMine() {
        if (deleted) return
        if (!session.keepMine()) errorMessage = SAVE_FAILED_MESSAGE
        refreshState()
    }

    fun takeTheirs() {
        if (deleted) return
        // Not while Ask Senko holds the document (iOS review M1): the conflict stays until the message ends.
        if (askHolding) {
            errorMessage = ASK_BUSY_MESSAGE
            return
        }
        session.takeTheirs()
        reloadWordCraft()
        refreshState()
    }

    /** What the Document menu's Info shows. */
    data class DocumentInfo(val words: Int, val characters: Int, val paragraphs: Int, val modifiedMs: Long?, val bytes: Long?)

    /** The counts of WordCraft's text (D2 review C-2). */
    fun documentInfo(): DocumentInfo {
        val paragraphs = wordcraft?.bodyText.orEmpty().split('\n').filter { it != OBJECT.toString() }
        val string = paragraphs.joinToString("\n")
        val file = session.target
        return DocumentInfo(countWords(string), string.codePoints().filter { it != '\n'.code && it != OBJECT.code }.count().toInt(),
            paragraphs.count { it.isNotEmpty() }, file.lastModified().takeIf { file.exists() }, file.length().takeIf { file.exists() })
    }

    /** Word-like segments only, as iOS's byWords: not spaces or punctuation. */
    private fun countWords(string: String): Int {
        val iterator = BreakIterator.getWordInstance()
        iterator.setText(string)
        var words = 0
        while (iterator.next() != BreakIterator.DONE) {
            if (iterator.ruleStatus >= BreakIterator.WORD_NONE_LIMIT) words++
        }
        return words
    }

    /** The saved `.docx`, for sharing, after WordCraft's queued edits. Null (with a message) when it couldn't be saved. */
    suspend fun exportDocx(): File? {
        if (deleted) return null
        wordcraft?.idle()
        if (!close()) {
            errorMessage = SAVE_FIRST_SHARE_MESSAGE
            return null
        }
        return try {
            OfficeExport.copy(session.target, exportRoot)
        } catch (e: Exception) {
            errorMessage = exportFailed(e.localizedMessage ?: e.javaClass.simpleName)
            null
        }
    }

    /** WordCraft's own Markdown of what the editor shows (WD_MARKDOWN), after its queued edits. */
    suspend fun exportMarkdown(): File? {
        val canvas = wordcraft ?: return null
        return wordcraftExport("md") { canvas.queued { engine -> engine.markdown().toByteArray(Charsets.UTF_8) } }
    }

    /** WordCraft's PDF of what the editor shows (WD_SAVE_AS pdf), after its queued edits. */
    suspend fun exportPDF(): File? {
        val canvas = wordcraft ?: return null
        return wordcraftExport("pdf") { canvas.queued { engine -> engine.save("pdf").bytes } }
    }

    /** One of WordCraft's exports (`md`, `pdf`) as a file to share; null, with the message, when it fails. */
    private suspend fun wordcraftExport(ext: String, bytes: suspend () -> ByteArray): File? = try {
        OfficeExport.file(bytes(), title, ext, exportRoot)
    } catch (e: Exception) {
        errorMessage = exportFailed(e.localizedMessage ?: e.javaClass.simpleName)
        null
    }

    /** Deletes the file after the user confirmed; nothing pending is saved afterwards. */
    fun deleteDocument(): Boolean = if (askHolding) {
        // Ask Senko's message holds the document: its host would write the file again (iOS review M4). Stop it first.
        errorMessage = ASK_BUSY_MESSAGE
        false
    } else try {
        store.delete(session.target)
        session.discard()
        deleted = true
        // Its WordCraft session goes now (D2 review M-8).
        wordcraft?.close()
        // A document being deleted is not open (SPEC F.6): the agent can't reach it through this editor.
        com.usesenko.app.office.OfficeOpenDocuments.unregister(this)
        refreshState()
        true
    } catch (e: Exception) {
        errorMessage = e.localizedMessage ?: DELETE_FAILED_MESSAGE
        false
    }

    /** Done and leaving the app: save now. False when something is left unsaved (a failed WordCraft save too, D2 review I-1). */
    fun close(): Boolean {
        if (deleted) return true
        // Ask Senko's message still holds the document: its squash needs WordCraft ([closeStoppingAsk] lets it go first).
        // Its own release saves once.
        if (askHolding) return false
        wordcraft?.let { if (!it.isSaved) return false }
        return session.close().also { refreshState() }
    }

    /** The editor is going away for good (Done, or its Activity finishing): WordCraft's session goes, after its queue. */
    fun release() {
        closed = true
        closeWordCraftWhenIdle()
    }

    /**
     * Closes WordCraft's session once every queued edit has run and been saved, whatever closes the editor (Done, Back,
     * the Activity finishing); a queued edit is never dropped (D2 review I-5). Idempotent.
     */
    fun closeWordCraftWhenIdle() {
        val canvas = wordcraft ?: return
        androidx.lifecycle.ProcessLifecycleOwner.get().lifecycleScope.launch(Dispatchers.Main.immediate) {
            canvas.idle()
            if (!deleted && canvas.isOpen) session.close()
            canvas.close()
        }
    }

    /** Call after the autosave timer fires so the title shows "Saved". */
    fun syncState() = refreshState()

    // Agent edits (SPEC.md "Agent tool and Draft with Senko" F).

    /** The banner ran out: it ends only the update it was started for. */
    fun agentUpdateExpired(update: Long) {
        if (agentUpdate == update) agentUpdate = null
    }

    /** The banner's Undo. While it shows, the agent's step is the latest one, so this is the editor's Undo. */
    fun undoAgentEdit() {
        if (agentUpdate == null || !editable) return
        agentUpdate = null
        wordcraft?.perform(OfficeCommand.UNDO)
    }

    /** SPEC F.2 (D2 review M-7): the canvas's composition is committed and find closes, so the edit is computed on what the user sees. */
    override fun prepareForAgent() {
        if (deleted) return
        wordcraft?.commitComposition?.invoke()
        if (showingFind) closeFind()
    }

    // Ask Senko's editor lock (phase 5 plan, editor lock). iOS mirror: OfficeEditorModel.swift's.

    /**
     * Ask Senko holds the document from Senko's first change in a message until the message ends: typing, formatting,
     * paste, the ribbon and format sheet, keyboard-bar edits, Undo and Redo are refused (WordCraft's own lock,
     * [DocsCanvasSession.askLocked], refuses them at the canvas too). Scrolling, selecting, zooming and find stay allowed.
     * The autosave is held; the document saves once when the hold ends. The holder's steps go through [askStep].
     */
    var askHolding by mutableStateOf(false)
        private set
    /** The Ask Senko host holding the document now (weakly: one that goes away while holding is let go, review M3). */
    private var askHolder: java.lang.ref.WeakReference<Any>? = null
    /** An outside-change check asked for while Ask Senko held the document. */
    private var externalCheckPending = false
    /** The editor went away for good ([release]): Ask Senko's host no longer shows it. */
    private var closed = false

    /** The editor is closed (Done, its Activity finishing, or the document deleted). */
    val isClosed: Boolean get() = deleted || closed

    /** The editor takes the user's edits now: WordCraft has the document open, it hasn't closed, and Ask Senko doesn't hold it. */
    val acceptsInput: Boolean get() = !isClosed && !askHolding && wordcraft?.isOpen == true

    /** The user's edits go through: the document isn't deleted and Ask Senko doesn't hold it. */
    private val editable: Boolean get() = !deleted && !askHolding

    /** "Updated by Senko" shows for an agent write the editor didn't ask for, never while Ask Senko holds the document. */
    val showsAgentBanner: Boolean get() = agentUpdate != null && !askHolding

    /**
     * [owner] (the Ask Senko host) holds the document: false once it closed or while another host holds it. What the user
     * was composing is committed first (find stays open: it is allowed under the lock), and an "Updated by Senko" banner
     * goes (its Undo would reach into the message's step).
     */
    fun holdForAsk(owner: Any): Boolean {
        val canvas = wordcraft
        if (isClosed || askHolding || canvas == null || !canvas.isOpen) return false
        canvas.commitComposition?.invoke()
        askHolding = true
        askHolder = java.lang.ref.WeakReference(owner)
        canvas.askLocked = true
        session.holdsAutosave = true
        agentUpdate = null
        return true
    }

    /** [owner]'s hold is over (after its squash). Nothing when another host holds the document. The document saves once. */
    fun releaseAsk(owner: Any) {
        if (!askHolding || askHolder?.get() !== owner) return
        endAskHold()
    }

    /** The hold ends: the lock and the autosave hold go, the document saves once, and a deferred outside-change check runs. */
    private fun endAskHold() {
        askHolding = false
        askHolder = null
        wordcraft?.askLocked = false
        session.holdsAutosave = false
        if (session.state == DocumentSession.SaveState.Dirty) session.save()
        refreshState()
        if (externalCheckPending) {
            externalCheckPending = false
            checkForExternalChange()
        }
    }

    /**
     * The host holding the document went away without letting go (review M3): what it changed since its mark is folded
     * into one step (a squash without a mark is refused and changes nothing), and the lock and the autosave hold go, so the
     * editor never stays locked. Nothing while a live host holds it.
     */
    suspend fun releaseOrphanedAsk() {
        if (!askHolding || askHolder?.get() != null) return
        val canvas = wordcraft
        if (canvas != null) {
            runCatching { canvas.historySquash() }
            canvas.idle()
        }
        if (askHolding && askHolder?.get() == null) endAskHold()
    }

    /** Another owner (or one that went away) holds the document now: [owner]'s history mark is no longer its to drop. */
    fun askHeldByAnother(owner: Any): Boolean = askHolding && askHolder?.get() !== owner

    /** One Ask Senko step while [owner] holds the document: [work] runs on WordCraft. Errors go back to the host. */
    suspend fun <T> askStep(owner: Any, work: suspend (DocsCanvasSession) -> T): T {
        val canvas = wordcraft
        if (!askHolding || askHolder?.get() !== owner || canvas == null) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
        return work(canvas)
    }

    /** Ask Senko's change was written to the file and kept on WordCraft: the session takes the file as saved (no banner). */
    fun askEditLanded() {
        session.adoptWrittenFile()
        refreshState()
    }

    /**
     * Ask Senko found the file changed outside Senko (iOS fix round 2): the check runs now, or once the hold ends, so the
     * user gets the reload (nothing unsaved) or the conflict banner (unsaved edits) instead of Senko being refused for good
     * until the next resume.
     */
    fun outsideChangeNoticed() {
        if (askHolding) externalCheckPending = true else checkForExternalChange()
    }

    /**
     * Done or close while Ask Senko holds the document: the message gets [boundMs] to end on its own (its squash and
     * release), then the host squashes what landed and lets go now ([EditorAskHost.abandon]), and the editor closes as
     * [close] does. False when something is left unsaved.
     */
    suspend fun closeStoppingAsk(boundMs: Long = 3_000): Boolean {
        val end = SystemClock.uptimeMillis() + boundMs
        while (askHolding && SystemClock.uptimeMillis() < end) kotlinx.coroutines.delay(30)
        if (askHolding) (askHolder?.get() as? com.usesenko.app.ui.editor.panel.EditorAskHost)?.abandon()
        releaseOrphanedAsk()
        wordcraft?.idle()
        return close()
    }

    // Ask Senko (phase 5): the entry points ask the screen for the panel.

    /** The entry points work: the document wasn't deleted. */
    val askEnabled: Boolean get() = !deleted

    /** Asks the screen for Ask Senko's panel, with the selection on its chip when [withSelection]. */
    fun requestAsk(withSelection: Boolean) {
        if (!askEnabled) return
        askWithSelection = withSelection
        askRequested = true
    }

    companion object {
        /** An object's character in WordCraft's text (a picture, a table). */
        const val OBJECT = '￼'

        /** The paragraph styles of the Styles gallery, in order; null is Normal. */
        val GALLERY_STYLES: List<Pair<String?, String>> = listOf(
            "Title" to "Title", "Subtitle" to "Subtitle", "Heading1" to "Heading 1", "Heading2" to "Heading 2",
            "Heading3" to "Heading 3", null to "Normal", "Quote" to "Quote",
        )

        const val PICTURE_UNREADABLE = "This picture can't be read."
        /** An export that failed: this prefix and the system's own text (OfficeMessages translates the prefix). */
        const val EXPORT_FAILED_PREFIX = "Couldn't export: "

        fun exportFailed(detail: String): String = EXPORT_FAILED_PREFIX + detail

        /** How long the "Updated by Senko" banner shows (SPEC F.4). */
        const val AGENT_BANNER_MS = 6_000L
        const val SAVE_FIRST_MESSAGE = "Save or resolve the changes before renaming."
        const val RENAME_FAILED_MESSAGE = "Couldn't rename the document."
        const val SAVE_FAILED_MESSAGE = "Couldn't save your version. Try again."
        const val SAVE_FIRST_SHARE_MESSAGE = "Save or resolve the changes before sharing."
        const val SAVE_FIRST_COPY_MESSAGE = "Save or resolve the changes before copying."
        const val COPY_FAILED_MESSAGE = "Couldn't save a copy"
        const val DELETE_FAILED_MESSAGE = "Couldn't delete the document."
        /** Why Delete or Use the File's Version waits: Ask Senko holds the document. */
        const val ASK_BUSY_MESSAGE = "Senko is changing this document. Try again when it's done."

        /** The editor's model for [file]; WordCraft attaches next. Autosaves report back to the model, so the title row shows "Saved". */
        fun open(file: File, store: DocumentStore, scheduler: DocAutosaveScheduler, exportRoot: File): OfficeEditorModel {
            var model: OfficeEditorModel? = null
            val reporting = DocAutosaveScheduler { delayMs, work -> scheduler.schedule(delayMs) { work(); model?.syncState() } }
            return OfficeEditorModel(DocumentSession(file, reporting, store::overwrite), store, exportRoot).also { model = it }
        }
    }
}
