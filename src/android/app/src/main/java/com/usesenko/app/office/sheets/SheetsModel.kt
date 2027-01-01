package com.usesenko.app.office.sheets

import android.util.Log
import androidx.annotation.StringRes
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.referentialEqualityPolicy
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.R
import com.usesenko.app.decks.AskHold
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.sheets.agent.SheetsAgent
import com.usesenko.app.office.sheets.agent.SheetsAgentEditor
import com.usesenko.app.office.sheets.agent.SheetsAgentEdits
import com.usesenko.app.office.sheets.agent.SheetsAgentFailure
import com.usesenko.app.office.sheets.ask.SheetsDocumentId
import com.usesenko.app.office.sheets.charts.ChartCache
import com.usesenko.app.office.sheets.charts.ChartDisplay
import com.usesenko.app.office.sheets.charts.SheetChart
import com.usesenko.app.office.sheets.core.SheetInfo
import com.usesenko.app.office.sheets.core.SheetLayout
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.sheets.core.SheetsLocale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale

/** The system clipboard as the Sheets screen uses it: one item with plain text and, when there is some, HTML. */
interface SheetClipboardAccess {
    fun put(clip: SheetClipboard.Clip)
    fun read(): SheetClipboard.Clip?

    /** Whether the clipboard holds text to paste (without reading it: Android shows a notice on each read). */
    fun hasText(): Boolean = read() != null

    companion object {
        /** Holds the clip in memory (JVM tests, previews). */
        fun memory(): SheetClipboardAccess = object : SheetClipboardAccess {
            var held: SheetClipboard.Clip? = null
            override fun put(clip: SheetClipboard.Clip) { held = clip }
            override fun read(): SheetClipboard.Clip? = held
        }
    }
}

/**
 * One open spreadsheet on the Sheets screen: the engine session, the sheet shown, its geometry, the cells
 * read so far, the selection, the formula bar's edit and the editing commands (R3 Part 1). Touched on the main
 * thread only; the engine work itself runs on the engine's core thread. iOS mirror: SheetsDocumentModel.swift.
 *
 * **One lane.** Every engine call goes through [lane], a fair Mutex, in the order the user acted, and reads
 * the revision inside it, so a read never goes out at a revision an earlier edit is about to replace and a
 * fast `5⏎6⏎` applies both. Changes (commits, commands, undo, redo) and saves run in [saveScope], which outlives
 * the screen, so an edit queued before Back is never cancelled; reads (cells, the formula bar, Find, the
 * selection mirror) run in [scope], the screen's. A move after Return is decided when Return is pressed.
 *
 * **The shown sheet is GridCraft's active sheet.** Sort, Filter and the commands without a `sheet` act on the
 * active sheet, so showing a sheet activates it (`sheet.activate`), and so does every change, in the same lane
 * hold (a no-op when it already is). Activating is view state: its new revision is taken in without a save.
 *
 * **U-3, warn once, then edit.** A file whose open dropped content ([dropped] not empty) asks before its first
 * content-changing action ([ask]): Keep Editing applies it and never asks again in this open; Edit a Copy
 * ([editCopy]) opens a copy instead; Cancel applies nothing.
 *
 * Every change is one GridCraft command (one undo step) through `SS_RUN`; after it the layout, the cells and
 * `SS_COMMANDS` are read again. A change saves [SheetSaver.DEFAULT_DELAY_MS] later, when the screen goes to the
 * background, and when it closes: [close] waits for every queued change, saves, and only then closes the
 * session; a final save that fails is reported through [onCloseFailed], since the screen is gone by then.
 */
class SheetsModel(
    opened: File,
    private val store: DocumentStore,
    private val scope: CoroutineScope,
    private val saveScope: CoroutineScope,
    private val openElsewhere: Boolean = false,
    private val open: suspend (String, ByteArray) -> SheetsSession = { name, bytes -> EngineSession.open(name, bytes) },
    private val localeJson: () -> String = { SheetsLocale.json() },
    private val onCloseFailed: (File) -> Unit = {},
    /** A note that must outlive the screen (it came while closing): the system toast. */
    private val onNote: (Int) -> Unit = {},
    private val clipboard: SheetClipboardAccess = SheetClipboardAccess.memory(),
    /** `SS_FORMAT` (stateless number formatting) for the Number tab's examples; run in the lane like every call. */
    private val formatter: suspend (String) -> String = { SheetsEngine.format(it).text() },
    /** The device locale, for the currency and accounting codes. */
    private val locale: () -> Locale = { Locale.getDefault() },
    /** The sheet to show first, by name (a chat card's Open); null: the workbook's active sheet. */
    private val startSheet: String? = null,
    /** How an agent edit's bytes reach the file (atomically); tests make it fail. */
    private val agentWrite: (File, ByteArray) -> Unit = { f, bytes -> SheetsDocumentId.keeping(f) { store.overwrite(f, bytes) } },
    /** R5 wave 2: an `.xls` saved its first edit as a new `.xlsx` ([file] moved there); the screen re-registers it. */
    private val onFileMoved: (old: File, new: File) -> Unit = { _, _ -> },
) : SheetsAgentEditor {
    /**
     * The file this screen edits. An `.xls` or `.xlt` is never written: its first save creates "‹stem›.xlsx" beside it
     * (unique), and from then on this is that file (R5 wave 2, warnings.md `xls_saved_as_xlsx`).
     */
    override var file: File by mutableStateOf(opened)
        private set

    /** The `.xls` this screen opened, while it hasn't saved yet (its notice says what saving does). */
    val xlsSource: File? get() = file.takeIf { SheetFiles.isXls(it.name) }

    /** The `.xlsx` this `.xls`'s first save creates beside it: "‹stem›.xlsx", or "‹stem› 2.xlsx" when that name is taken (R5e M7). */
    fun xlsxName(): String? = xlsSource?.let { store.uniqueFile(SheetFiles.xlsxTitle(it), extension = "xlsx").name }

    sealed interface Phase {
        data object Loading : Phase
        data object Ready : Phase
        /** [detail]: the engine's own reason, shown under the message (a refused `.xls`). */
        data class Failed(@StringRes val message: Int, val detail: String? = null) : Phase
    }

    /**
     * A short alert: [title], and the engine's own words when it gave some, or a save's warnings by effect. [detailRes]:
     * the app's own words for an engine `reason` (R5 wave 2), shown before [detail].
     */
    data class Alert(@StringRes val title: Int, val detail: String?, val warnings: SheetFiles.Summary? = null, @StringRes val detailRes: Int? = null)

    /**
     * A refused sheet name: GridCraft's [reason] code (null: none) and its English [message]; [failed] when the
     * rename couldn't run at all (the session closed).
     */
    data class NameRefusal(val reason: String?, val message: String, val failed: Boolean = false)

    enum class Move(val rows: Int, val cols: Int) { NONE(0, 0), DOWN(1, 0), UP(-1, 0), RIGHT(0, 1), LEFT(0, -1) }

    var phase by mutableStateOf<Phase>(Phase.Loading)
        private set
    var sheets by mutableStateOf<List<SheetInfo>>(emptyList())
        private set

    /** The workbook index of the sheet shown. */
    var sheet by mutableIntStateOf(0)
        private set

    /** Hidden sheets the user chose to look at (by name); shown as tabs until the screen closes. */
    var revealed by mutableStateOf<Set<String>>(emptySet())
        private set
    var layout by mutableStateOf<SheetLayout?>(null)
        private set
    var rows by mutableStateOf(SheetAxis(DEFAULT_ROW_HEIGHT, emptyList(), SheetAxis.MAX_ROWS))
        private set
    var cols by mutableStateOf(SheetAxis(DEFAULT_COL_WIDTH, emptyList(), SheetAxis.MAX_COLS))
        private set
    var cells by mutableStateOf(SheetCells.EMPTY)
        private set

    /** The selection: a range, merges whole, with its active cell. */
    var selection by mutableStateOf(SheetSelection.cell(0, 0))
        private set

    /** The active cell (a merge's top-left cell when it is in one). */
    val row: Int get() = selection.row
    val col: Int get() = selection.col

    /** The active cell's raw content: its formula or what was typed. */
    var content by mutableStateOf("")
        private set
    var editing by mutableStateOf(false)
        private set
    var draft by mutableStateOf(TextFieldValue(""))
    var readOnly by mutableStateOf<SheetFiles.ReadOnly?>(null)
        private set

    /** The open's warnings by effect, shown once in the notice. */
    var warnings by mutableStateOf(SheetFiles.Summary.EMPTY)
        private set

    /** U-3: what saving this file removes. Empty: it edits without asking. */
    var dropped by mutableStateOf<List<SheetFiles.Listed>>(emptyList())
        private set

    /** U-3: the prompt is showing, holding the action that asked. */
    var prompting by mutableStateOf(false)
        private set
    var noticeDismissed by mutableStateOf(false)

    /** `SS_COMMANDS` as of the last action. */
    var commands by mutableStateOf(SheetCommands.NONE)
        private set
    val canUndo: Boolean get() = commands.enabled("edit.undo")
    val canRedo: Boolean get() = commands.enabled("edit.redo")
    var alert by mutableStateOf<Alert?>(null)
    var saveFailed by mutableStateOf(false)
        private set

    /** An edit waits for its save. */
    var unsaved by mutableStateOf(false)
        private set

    /** A passing note on the screen (4 s, as iOS's toast). */
    var toast by mutableStateOf<Int?>(null)

    /**
     * R4: the agent edited the sheet ("Senko edited this sheet", with Undo). [SenkoEdit.id] counts the edits of this
     * open, so a second one shows the note again; dismissed by setting null.
     */
    data class SenkoEdit(val id: Int, val revision: Long, val lines: List<String>)

    var senkoEdit by mutableStateOf<SenkoEdit?>(null)
    private var senkoEdits = 0

    /** The context menu is open over the selection. Opening it checks the system clipboard again (Paste). */
    private var menuShown by mutableStateOf(false)
    var menuOpen: Boolean
        get() = menuShown
        set(value) {
            if (value && !menuShown) refreshClipboard()
            menuShown = value
        }

    /** The system clipboard holds text: Paste is offered only then (in the menu, the ribbon and Ctrl+V). */
    var clipboardHasText by mutableStateOf(false)
        private set

    /** Reads whether the system clipboard holds text: when the menu opens, the window gains focus, a copy is made. */
    fun refreshClipboard() {
        clipboardHasText = runCatching { clipboard.hasText() }.getOrDefault(false)
    }

    /** Fill mode (the Fill item): the bottom-right handle fills; one fill, or a tap elsewhere, ends it. */
    var filling by mutableStateOf(false)
        private set

    /** The range a fill-handle drag would fill, drawn dashed. */
    var fillPreview by mutableStateOf<SheetRange?>(null)

    // R3 Part 2: formatting

    /** The active cell's format from `cell.get` (its colours come from the viewport: [format]). */
    private var cellFormat by mutableStateOf(SheetCellFormat.DEFAULT)

    /** The active cell's value from `cell.get`, for the Number examples: a Double, a String, or null (empty). */
    var cellValue by mutableStateOf<Any?>(null)
        private set

    /** The tool group open in the Office shell's panel (the dock, the context menu's Format…); null: none. */
    var toolGroup by mutableStateOf<String?>(null)

    /** Phones show Format… in the context menu (wide windows have the ribbon). Set by the screen. */
    var formatInMenu by mutableStateOf(false)

    /** "Merging keeps only the upper-left value.": the merge waits for Merge or Cancel. */
    var merging by mutableStateOf(false)
        private set

    /** Each number category's example from the active cell (`SS_FORMAT`); empty for an empty cell. */
    var numberExamples by mutableStateOf<Map<SheetNumberFormats.Category, String>>(emptyMap())
        private set

    /** A refused Custom code: the engine's words ("" when it gave none), shown under the field. Null: none. */
    var customError by mutableStateOf<String?>(null)
        private set

    /** R5 wave 2: the refused code's `reason` (`unclosed_quote`, …), shown as the app's own short message. */
    var customReason by mutableStateOf<String?>(null)
        private set

    /**
     * How many Custom codes GridCraft has taken in this open: bumped only when the command succeeded, after the U-3
     * prompt and the lane, so the ribbon's Custom… dialog closes on the real result (review I1), never on a timer.
     */
    var customApplied by mutableIntStateOf(0)
        private set

    /**
     * The ribbon's Custom… dialog waits for a code it applied: [customApplied] as it was at Apply, or null. Kept here,
     * not in the dialog, so a configuration change while the command is in flight loses nothing (re-review minor 3).
     */
    var customAwaiting by mutableStateOf<Int?>(null)

    /** The awaited Custom code was taken: the ribbon's dialog closes. */
    val customDone: Boolean get() = customAwaiting?.let { customApplied > it } == true

    /**
     * The ribbon's Custom… dialog opens, or goes with the ribbon (the window narrowed): nothing is awaited any more, so
     * a code taken elsewhere meanwhile (the phone sheet's Custom field) can't close the next dialog at once.
     */
    fun resetCustom() {
        customAwaiting = null
        customError = null
        customReason = null
    }

    /** Custom code fields on screen (the phone's Number tab, the ribbon's dialog): a refusal shows under them, else as an alert. */
    private var customFields = 0
    private var examplesJob: Job? = null

    /** The copied or cut range (the marching ants), and the sheet it is on. */
    private var copiedRange by mutableStateOf<SheetRange?>(null)
    private var copiedSheet by mutableStateOf<String?>(null)

    /** Bumped when the shown sheet changes, so the grid resets its scroll. */
    var sheetGeneration by mutableIntStateOf(0)
        private set

    /** The engine session; read and written only while holding [lane]. */
    private var session: SheetsSession? = null

    /**
     * The workbook's revision; read and written only while holding [lane]. Published as state ([revisionNow]) so the
     * grid draws the charts again after any edit that changes the workbook, not only after a layout change (R5e I1).
     */
    private var revision by mutableLongStateOf(0L)

    /** The workbook's revision as the screen sees it: it moves with every change, undo and agent edit. */
    val revisionNow: Long get() = revision

    /** Every write of the file, and the revision whose bytes are on it (final review I1). */
    private val fileLock = Mutex()
    private var diskRevision = 0L
    private val lane = Mutex()
    private val tiles = SheetTiles()
    private val saver = SheetSaver(saveScope, onDirty = { unsaved = it }) { writeFile() }
    private var window = Window(0..0, 0..0, 0, 0)
    private var fetching: Job? = null
    private var contentJob: Job? = null
    private var mirrorJob: Job? = null
    private var coveredKeys: List<SheetTiles.Key> = emptyList()
    private var coveredGeneration = -1L

    /** Each sheet's selection, by name (indices move when sheets do). */
    private val selections = HashMap<String, SheetSelection>()
    private var closed = false
    private var closing = false
    private var openSheetWarnings: List<SheetWarning> = emptyList()

    /** U-3: Keep Editing was chosen in this open; the action waiting for the answer. */
    private var consented = false
    private var pending: (() -> Unit)? = null

    /** Save warnings already shown (each once per screen, by code and part), and whether the CSV formula note has been. */
    private val shownSaveWarnings = HashSet<Pair<String, String?>>()
    private var csvNoteShown = false

    /** The visible cells of the scrolling pane, and the frozen lines that are always visible. */
    data class Window(val rows: IntRange, val cols: IntRange, val frozenRows: Int, val frozenCols: Int)

    /**
     * The user may change the workbook: it is open, writable, and Ask Senko doesn't hold it ([askHolding]). Every user
     * edit checks it (the menus, the ribbon, the formula bar, Undo and Redo); reads, Copy, Share, PDF, selecting and other
     * `senko-sheets` calls don't.
     */
    val editable: Boolean get() = canAsk && !askHolding

    /** Open and writable, held or not: Ask Senko's buttons (the panel stays reachable while Senko edits). */
    val canAsk: Boolean get() = phase == Phase.Ready && readOnly == null && !closed

    /** The workbook is open: not loading, closing or closed. Being held by Ask Senko doesn't change it. */
    val isOpen: Boolean get() = phase == Phase.Ready && !closed && !closing

    /** Ask Senko's hold, with its owner token: from Senko's first edit in a message until the message ends. */
    private val askLock = AskHold()

    /** Ask Senko holds the workbook: the user's edits wait ([editable] is false). */
    var askHolding by mutableStateOf(false)
        private set

    /** [owner] holds the workbook for Ask Senko; false when it isn't open and writable, or someone else holds it. */
    fun holdForAsk(owner: Any): Boolean {
        if (!isOpen || readOnly != null || !askLock.take(owner)) return false
        askHolding = true
        return true
    }

    /** [owner] lets the workbook go; another owner's release changes nothing. */
    fun releaseAsk(owner: Any) {
        if (askLock.release(owner)) askHolding = false
    }

    /** User changes started ([change]) and not yet done: Ask Senko's first edit waits for them before it holds. */
    private var queuedChanges by mutableIntStateOf(0)
    val hasQueuedChanges: Boolean get() = queuedChanges > 0

    val csv: Boolean get() = SheetFiles.isCsv(file)

    /** The marching ants' range when it is on the sheet shown. */
    val copied: SheetRange? get() = copiedRange?.takeIf { copiedSheet == sheets.getOrNull(sheet)?.name }

    /** The selected merge, when the selection is exactly one. */
    val selectedMerge: SheetRange?
        get() = cells.mergeAt(row, col)?.takeIf { it == selection.range }

    /** What the name box shows: the active cell, a merge's range, or the selected range. */
    val nameBox: String
        get() = when {
            selection.isSingleCell -> cellName(row, col)
            selectedMerge != null -> SheetSelection.a1(selection.range)
            selection.kind == SheetSelection.Kind.ROWS -> selection.rowsSpec
            selection.kind == SheetSelection.Kind.COLUMNS -> selection.colsSpec
            else -> selection.a1
        }

    /** The tabs: visible sheets and the hidden ones revealed; never very hidden ones. */
    val tabs: List<Int>
        get() = sheets.indices.filter { sheets[it].visibility == SheetInfo.Visibility.VISIBLE || sheets[it].name in revealed }

    val hiddenSheets: List<Int>
        get() = SheetTabRules.hidden(sheets)

    /** The context menu's items for the selection (Format… on phones). */
    val menuItems: List<SheetMenu.Item> get() =
        SheetMenu.items(selection, commands, editable, format = formatInMenu, canPaste = clipboardHasText, ask = true, pivot = activePivot != null, askEnabled = canAsk)

    /** Ask Senko was asked for (the context menu, the ribbon); the screen opens the panel and clears it. */
    var askRequested by mutableStateOf(false)
    /** The request puts the selection on the panel's chip: the cell menu's does, the ribbon's doesn't. */
    var askWithSelection = false
        private set

    fun requestAsk(withSelection: Boolean = true) {
        if (!canAsk) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        askWithSelection = withSelection
        askRequested = true
    }

    /** The active cell's format: GridCraft's style, with the colours the viewport resolved. */
    val format: SheetCellFormat get() = cellFormat.withColors(cells.at(row, col)?.style)

    /** The device locale's currency, for Currency and Accounting. */
    val money: SheetNumberFormats.Money get() = SheetNumberFormats.money(locale())

    /** The active row's height and column's width, in points. */
    val rowHeightPoints: Double get() = rows.size(row)
    val columnWidthPoints: Double get() = cols.size(col)

    private val sheetName: String? get() = sheets.getOrNull(sheet)?.name

    /** Runs [block] with the session, alone and in call order; null once the session is closed. */
    private suspend fun <T> engine(block: suspend (SheetsSession) -> T): T? = lane.withLock {
        val s = session ?: return@withLock null
        block(s)
    }

    /** A read for the screen: starts queueing for the lane at once, so the lane keeps the call order. */
    private fun read(block: suspend CoroutineScope.() -> Unit): Job = scope.launch(start = CoroutineStart.UNDISPATCHED, block = block)

    /** A change: queued at once like [read], but in [saveScope], so leaving the screen never cancels it. */
    private fun change(block: suspend CoroutineScope.() -> Unit): Job {
        queuedChanges++
        return saveScope.launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                block()
            } finally {
                queuedChanges--
            }
        }
    }

    /**
     * Opens the file once no save or headless edit holds it (SheetsSaves). A cancelled load (the screen went while it
     * waited) is a cancellation, never a failed open (R4f review M8): the phase stays as it was, and a workbook opened
     * but not yet taken in is closed.
     */
    suspend fun load() {
        var opening: SheetsSession? = null
        try {
            SheetsSaves.await(file)
            // Read inside the pinned folder, never through a link (a linked Documents folder fails the open).
            val bytes = withContext(Dispatchers.IO) { com.usesenko.app.office.core.DocumentStore.readInPlace(file) }
            val opened = open(file.name, bytes)
            opening = opened
            lane.withLock {
                if (closed) {
                    opened.close()
                    return
                }
                session = opened
                runCatching { opened.setLocale(localeJson()) }
                revision = opened.revision()
            }
            saver.opened(revision)
            diskRevision = revision
            openSheetWarnings = opened.openWarnings
            warnings = SheetFiles.summary(openSheetWarnings)
            dropped = SheetFiles.droppedList(openSheetWarnings, SheetFiles.saveFormat(file))
            readOnly = SheetFiles.readOnly(openElsewhere)
            val list = engine { it.sheets() } ?: return
            sheets = list.sheets
            val asked = startSheet?.let { name -> list.sheets.indexOfFirst { it.name == name && it.visibility != SheetInfo.Visibility.VERY_HIDDEN } }
                ?.takeIf { it >= 0 }
            asked?.let { i -> if (list.sheets[i].visibility != SheetInfo.Visibility.VISIBLE) revealed = revealed + list.sheets[i].name }
            val start = asked ?: list.active.takeIf { list.sheets.getOrNull(it)?.visibility == SheetInfo.Visibility.VISIBLE }
                ?: list.sheets.indexOfFirst { it.visibility == SheetInfo.Visibility.VISIBLE }.coerceAtLeast(0)
            showSheet(start)
            engine { refreshCommands(it) }
            phase = Phase.Ready
        } catch (e: CancellationException) {
            opening?.takeIf { it !== session }?.close()
            throw e
        } catch (e: SheetsEngine.BridgeException) {
            Log.w(TAG, "open failed: status ${e.status}, code ${e.code}")
            phase = Phase.Failed(
                when (e.code) {
                    "limit" -> R.string.sheets_open_limit
                    "encrypted" -> R.string.sheets_open_encrypted
                    else -> R.string.sheets_open_failed
                },
                // An .xls the pre-scan refused says why, in the engine's words (R5 wave 2).
                detail = e.message?.takeIf { it.isNotBlank() && SheetFiles.isXls(file.name) },
            )
        } catch (e: OutOfMemoryError) {
            phase = Phase.Failed(R.string.sheets_open_limit)
        } catch (e: Exception) {
            Log.w(TAG, "open failed: ${e.javaClass.simpleName}")
            phase = Phase.Failed(R.string.sheets_open_failed)
        }
    }

    // U-3: warn once, then edit

    /**
     * Runs a content-changing [action] now, or, on a file whose open dropped content and that hasn't been
     * agreed to in this open, after the prompt's Keep Editing. Nothing runs on a read-only file.
     */
    fun ask(action: () -> Unit) {
        if (!editable) return
        if (dropped.isEmpty() || consented) {
            action()
            return
        }
        menuOpen = false
        pending = action
        prompting = true
    }

    /** Keep Editing: the action goes ahead, autosave works as usual, and this open never asks again. */
    fun keepEditing() {
        consented = true
        prompting = false
        val action = pending
        pending = null
        action?.invoke()
    }

    /** Cancel: nothing is applied, and the original stays open. */
    fun cancelPrompt() {
        prompting = false
        pending = null
    }

    /**
     * Edit a Copy: the workbook saved beside the file as "‹name› copy" (the next free name) in the file's format
     * (a macro `.xlsx` as `.xlsm`), for the screen to open in place of this one. The action that asked is not
     * applied, and the original is never written. Null when it failed (an alert says so).
     */
    suspend fun editCopy(): File? {
        prompting = false
        pending = null
        return saveCopy()
    }

    // Sheets

    /** Shows the workbook's sheet [index] from its top-left, keeping each sheet's selection. */
    fun selectSheet(index: Int) {
        if (index == sheet || index !in sheets.indices) return
        if (editing) commit(Move.NONE)
        read { showSheet(index) }
    }

    fun reveal(index: Int) {
        sheets.getOrNull(index)?.let { revealed = revealed + it.name }
        selectSheet(index)
    }

    /**
     * Shows sheet [index]: GridCraft's active sheet from now on, its layout, and its own selection (or [select]);
     * the previous sheet's range, fill mode, menu and formula-bar content don't carry over. [remember] keeps the
     * previous sheet's selection for its return (off when the sheet list changed under it; the caller kept it).
     */
    private suspend fun showSheet(index: Int, select: SheetSelection? = null, remember: Boolean = true) {
        val next = engine { s ->
            try {
                activate(s, index)
            } catch (e: SheetsEngine.BridgeException) {
                // Shown (review M2): commands that act on the active sheet would otherwise go to another one; every
                // change activates the shown sheet again first, and fails visibly if it still can't.
                alert = Alert(R.string.sheets_error_activate, e.message?.takeIf { it.isNotBlank() })
            }
            refreshPivots(s)
            s.layout(index)
        } ?: return
        // Another sheet: its own charts (R5 wave 2).
        if (index != sheet) {
            chartDisplays = emptyMap()
            selectedChart = null
        }
        // A draft typed while this switch waited for the lane belongs to the sheet it was typed on: commit it
        // there (the edit carries the old sheet, row and column) before the sheet changes. iOS: showNow.
        if (editing) commit(Move.NONE)
        if (remember) sheetName?.let { selections[it] = selection }
        sheet = index
        filling = false
        fillPreview = null
        menuOpen = false
        applyLayout(next)
        selection = select ?: sheets.getOrNull(index)?.name?.let { selections[it] } ?: SheetSelection.cell(0, 0)
        content = ""
        cellFormat = SheetCellFormat.DEFAULT
        cellValue = null
        sheetGeneration++
        coveredKeys = emptyList()
        cells = SheetCells.EMPTY
        fetch()
        loadContent()
        mirror()
    }

    /** Makes [index] GridCraft's active sheet (a no-op when it is); view state, so no save. Holding the lane. */
    private suspend fun activate(s: SheetsSession, index: Int) {
        val output = s.run(command("sheet.activate", JSONObject().put("sheet", index)), revision)
        revision = runCatching { output.json().getLong("revision") }.getOrDefault(output.revision)
    }

    private fun applyLayout(next: SheetLayout) {
        layout = next
        rows = SheetAxis(next.defaultRowHeight, next.rowHeights, SheetAxis.MAX_ROWS)
        cols = SheetAxis(next.defaultColWidth, next.colWidths, SheetAxis.MAX_COLS)
    }

    /** The grid's visible cells changed: read the tiles they need. */
    fun show(window: Window) {
        if (window == this.window) return
        this.window = window
        fetch()
    }

    // Selection

    /** Selects a cell (a merge whole for any cell in it); an edit in progress commits first. */
    fun select(r: Int, c: Int) {
        if (editing) commit(Move.NONE)
        val target = SheetSelection.cell(r.coerceIn(0, SheetAxis.MAX_ROWS - 1), c.coerceIn(0, SheetAxis.MAX_COLS - 1)).expanded(cells.merges)
        if (target == selection) return
        selection = target
        settle()
    }

    /** A range picked by handles or headers, while the finger is down: drawn now, sent when [settle]d. */
    fun drag(next: SheetSelection) {
        if (editing) commit(Move.NONE)
        selection = next.expanded(cells.merges)
    }

    /** The selection stopped moving: the formula bar reads the active cell, and GridCraft is told. */
    fun settle() {
        loadContent()
        mirror()
    }

    fun selectRows(from: Int, to: Int) = choose(SheetSelection.rows(from, to))
    fun selectColumns(from: Int, to: Int) = choose(SheetSelection.columns(from, to))
    fun selectAll() = choose(SheetSelection.all())

    private fun choose(next: SheetSelection) {
        if (editing) commit(Move.NONE)
        if (next == selection) return
        selection = next
        settle()
    }

    /** Moves the active cell one shown line, past a merge it starts in. */
    fun move(move: Move) {
        if (move == Move.NONE) return
        val merge = cells.mergeAt(row, col)
        var r = row
        var c = col
        if (move.rows > 0) r = rows.step(if (merge != null) merge.row + merge.rows - 1 else r, 1)
        if (move.rows < 0) r = rows.step(r, -1)
        if (move.cols > 0) c = cols.step(if (merge != null) merge.col + merge.cols - 1 else c, 1)
        if (move.cols < 0) c = cols.step(c, -1)
        select(r, c)
    }

    /**
     * Mirrors the selection to GridCraft (`selection.set`), for the agent. No command depends on it: one that needs
     * GridCraft's selection sets it itself in its own lane hold ([SheetsCommand.before]).
     */
    private fun mirror() {
        val sel = selection
        val s = sheet
        mirrorJob?.cancel()
        mirrorJob = read {
            engine { e ->
                if (s != sheet) return@engine
                try {
                    activate(e, s)
                } catch (x: SheetsEngine.BridgeException) {
                    alert = Alert(R.string.sheets_error_activate, x.message?.takeIf { it.isNotBlank() })
                    return@engine
                }
                // A pure mirror (for the agent): nothing depends on it, so a failure is only logged.
                try {
                    e.run(command("selection.set", JSONObject().put("range", sel.a1).put("active", sel.active)), revision)
                } catch (x: SheetsEngine.BridgeException) {
                    Log.w(TAG, "selection.set failed: ${x.code}")
                }
            }
        }
    }

    /** Reads the active cell's raw content for the formula bar, in the lane (after any queued edit). */
    private fun loadContent() {
        val r = row
        val c = col
        val s = sheet
        contentJob?.cancel()
        contentJob = read {
            val answer = try {
                engine { e -> e.run(command("cell.get", JSONObject().put("sheet", s).put("cell", cellName(r, c))), revision).json() }
            } catch (e: SheetsEngine.BridgeException) {
                Log.w(TAG, "cell.get failed: ${e.code}")
                return@read
            }
            if (answer != null && r == row && c == col && s == sheet) {
                val result = answer.optJSONObject("result")
                if (!editing) content = result?.let { it.optString("input").takeIf { _ -> !it.isNull("input") } }.orEmpty()
                cellFormat = SheetCellFormat.of(result, null, null)
                cellValue = result?.opt("value")?.let { v ->
                    when (v) {
                        is Number -> v.toDouble()
                        is String -> v
                        is Boolean -> v.toString().uppercase(Locale.ROOT)
                        else -> null
                    }
                }
            }
        }
    }

    // Editing the active cell

    /** Starts editing the active cell: with its content, or replaced by [typed] (typing on the grid). */
    fun beginEdit(typed: String? = null) {
        if (!editable || editing) return
        ask {
            val text = typed ?: content
            draft = TextFieldValue(text, TextRange(text.length))
            editing = true
            menuOpen = false
            filling = false
        }
    }

    /** Delete on a hardware keyboard, or Clear Contents: empties the selection (formats stay). */
    fun clear() {
        if (editing) return
        ask { send(SheetsCommand("edit.clearContents", JSONObject().put("range", commandA1()))) }
    }

    fun cancelEdit() {
        editing = false
    }

    /**
     * Sets the active cell to the draft through GridCraft's `cell.set`, queued in the lane, and moves now
     * from the committed cell (a tap elsewhere before the edit lands keeps its own selection).
     */
    fun commit(move: Move) {
        if (!editing) return
        editing = false
        val text = draft.text
        val r = row
        val c = col
        val s = sheet
        val changed = text != content
        if (changed) {
            content = text
            // Said once, at once (iOS: a toast at commit), not after the save: Back right after still shows it.
            if (csv && text.startsWith("=") && !csvNoteShown) {
                csvNoteShown = true
                note(R.string.sheets_csv_formula_note)
            }
            endMarker()
            change {
                applyChange(cellSet(s, r, c, text))
                // Still the active cell: its value and format (the Number examples, the controls) as the engine has them now.
                if (row == r && col == c && sheet == s && !editing) loadContent()
            }
        }
        move(move)
    }

    private fun note(@StringRes id: Int) {
        if (closing || closed) onNote(id) else toast = id
    }

    fun undo() = history("edit.undo")

    fun redo() = history("edit.redo")

    /**
     * Undo and Redo, queued like an edit. With nothing to undo (or redo) when it runs, it does nothing and
     * says nothing; any other engine error shows the same alert as a commit. A step that changed the sheets
     * (a sheet added, moved, deleted) shows the tabs again.
     */
    private fun history(id: String) {
        if (!editable) return
        if (editing) cancelEdit()
        menuOpen = false
        val side = if (id == "edit.undo") "undo" else "redo"
        change {
            val answer = applyChange(command(id, JSONObject()), activate = false) { s -> historyCount(s, side) == 0 }
            if (answer != null) reloadSheets()
            loadContent()
        }
    }

    /** How many steps `history.list` holds on [side] ("undo" or "redo"), or -1 when it can't tell. Holding the lane. */
    private suspend fun historyCount(s: SheetsSession, side: String): Int = try {
        s.run(command("history.list", JSONObject()), revision).json().optJSONObject("result")?.optJSONArray(side)?.length() ?: -1
    } catch (e: SheetsEngine.BridgeException) {
        -1
    }

    // The context menu's commands

    /**
     * One command for the selection (editing-commands.md), by id and params; [before], a view command (no undo
     * step), runs first in the same lane hold.
     */
    private class SheetsCommand(val id: String, val params: JSONObject, val before: String? = null)

    /** The range a command acts on, in A1: the selection, whole rows and columns cut to the used range. */
    private fun commandA1(): String = SheetSelection.a1(selection.commandRange(layout?.used))

    /** Sort and Filter: whole rows and columns cut at both ends to the used range, so the header row is the first used one. */
    private fun dataA1(): String = SheetSelection.a1(selection.dataRange(layout?.used))

    /** Runs a menu or key action ([SheetAction]). Insert and Delete on cells open their choice in the menu instead. */
    fun perform(action: SheetAction) {
        menuOpen = false
        when (action) {
            SheetAction.CUT -> copy(cut = true)
            SheetAction.COPY -> copy(cut = false)
            SheetAction.PASTE -> paste()
            SheetAction.PASTE_VALUES -> pasteValues()
            SheetAction.FILL -> startFill()
            SheetAction.FILL_DOWN -> ask { send(SheetsCommand("edit.fillDown", JSONObject().put("range", commandA1()))) }
            SheetAction.FILL_RIGHT -> ask { send(SheetsCommand("edit.fillRight", JSONObject().put("range", commandA1()))) }
            SheetAction.FILL_SERIES -> openSeries()
            SheetAction.CLEAR -> clear()
            SheetAction.INSERT_ROWS -> ask { send(SheetsCommand("home.insertRows", JSONObject().put("rows", selection.rowsSpec))) }
            SheetAction.INSERT_COLUMNS -> ask { send(SheetsCommand("home.insertColumns", JSONObject().put("cols", selection.colsSpec))) }
            SheetAction.DELETE_ROWS -> ask {
                send(SheetsCommand("home.deleteRows", JSONObject().put("rows", selection.rowsSpec))) { selection = SheetSelection.afterDelete(selection) }
            }
            SheetAction.DELETE_COLUMNS -> ask {
                send(SheetsCommand("home.deleteColumns", JSONObject().put("cols", selection.colsSpec))) { selection = SheetSelection.afterDelete(selection) }
            }
            SheetAction.SORT_ASCENDING -> ask { send(sort("data.sortAscending")) }
            SheetAction.SORT_DESCENDING -> ask { send(sort("data.sortDescending")) }
            SheetAction.FILTER -> ask { send(filter()) }
            SheetAction.FORMAT -> if (editable) toolGroup = SHEETS_FORMAT_GROUP
            SheetAction.ASK -> requestAsk()
            SheetAction.INSERT_CHART -> openInsertChart()
            SheetAction.INSERT_PIVOT -> insertPivot()
            SheetAction.PIVOT_FIELDS -> openPivotPanel()
            SheetAction.INSERT_CHOICE, SheetAction.DELETE_CHOICE -> {}
        }
    }

    /**
     * Sort on a range sorts that range by the active column. On one cell, Excel sorts the cell's current region,
     * which editing-commands.md doesn't spell out: the cell is set as GridCraft's selection (`selection.set`) in
     * the same lane hold, right before a sort without `range`, so GridCraft finds the region by its own rule and
     * nothing in between can move the selection (review I1). A failed `selection.set` cancels the sort.
     */
    private fun sort(id: String): SheetsCommand {
        val params = JSONObject().put("column", columnName(col))
        if (!selection.isSingleCell) return SheetsCommand(id, params.put("range", dataA1()))
        val cell = selection.active
        return SheetsCommand(id, params, before = command("selection.set", JSONObject().put("range", cell).put("active", cell)))
    }

    /**
     * Filter on a range filters that range (whole lines cut at both ends to the data). On one cell, Excel filters the
     * cell's current region (iOS parity): as for a one-cell sort, the cell is set as GridCraft's selection in the same
     * lane hold, right before a filter without `range`; a failed `selection.set` cancels the filter, and shows.
     */
    private fun filter(): SheetsCommand {
        if (!selection.isSingleCell) return SheetsCommand("data.filter", JSONObject().put("range", dataA1()))
        val cell = selection.active
        return SheetsCommand("data.filter", JSONObject(), before = command("selection.set", JSONObject().put("range", cell).put("active", cell)))
    }

    /**
     * Runs [cmd] as one change after the U-3 check (the caller [ask]ed); a new edit ends the copy marker. [after]
     * runs when it succeeded, with its result, before the selection is sent again.
     */
    private fun send(cmd: SheetsCommand, failed: ((SheetsEngine.BridgeException) -> Unit)? = null, after: ((JSONObject?) -> Unit)? = null) {
        if (editing) commit(Move.NONE)
        endMarker()
        change {
            val answer = applyChange(command(cmd.id, cmd.params), failure = R.string.sheets_error_action, before = cmd.before, failed = failed)
                ?: return@change
            after?.invoke(answer.optJSONObject("result"))
            settle()
        }
    }

    /** Hides the marching ants. */
    private fun dropMarker() {
        copiedRange = null
        copiedSheet = null
    }

    /**
     * A new edit ends the marching ants, and GridCraft's copy with them (Excel's rule). A failed clear is only
     * logged (a pure mirror); `SS_COMMANDS` is read again either way, so Paste Values tells the truth.
     */
    private fun endMarker() {
        if (copiedRange == null) return
        dropMarker()
        change {
            engine { s ->
                try {
                    s.run(command("edit.clearClipboard", JSONObject()), revision)
                } catch (e: SheetsEngine.BridgeException) {
                    Log.w(TAG, "edit.clearClipboard failed: ${e.code}")
                }
                refreshCommands(s)
            }
        }
    }

    /**
     * Copy and Cut: `edit.copy` or `edit.cut` with `html`, and the text and HTML on the system clipboard as one
     * item. The marching ants show until the paste or a new edit. Nothing moves until the paste.
     */
    fun copy(cut: Boolean) {
        if (phase != Phase.Ready || (cut && !editable)) return
        if (editing) commit(Move.NONE)
        menuOpen = false
        val range = selection.commandRange(layout?.used)
        val name = sheetName
        change {
            val answer = try {
                engine { s ->
                    activate(s, sheet)
                    val output = s.run(command(if (cut) "edit.cut" else "edit.copy", JSONObject().put("range", SheetSelection.a1(range)).put("html", true)), revision)
                    refreshCommands(s)
                    output.json()
                }
            } catch (e: SheetsEngine.BridgeException) {
                alert = Alert(R.string.sheets_error_copy_cells, e.message?.takeIf { it.isNotBlank() })
                null
            } ?: return@change
            val clip = SheetClipboard.fromCopy(answer.optJSONObject("result")) ?: return@change
            clipboard.put(clip)
            refreshClipboard()
            copiedRange = range
            copiedSheet = name
        }
    }

    /** Paste: the system clipboard's text and HTML at the active cell; the pasted range is selected. */
    fun paste() {
        ask {
            val clip = clipboard.read()
            val at = selection.active
            val r = row
            val c = col
            dropMarker()
            send(SheetsCommand("edit.paste", SheetClipboard.pasteParams(at, clip))) { result: JSONObject? ->
                SheetClipboard.pasted(result, r, c)?.let { selection = SheetSelection(it, it.row, it.col).expanded(cells.merges) }
            }
        }
    }

    /** Paste Values: GridCraft's own copy, values only (`edit.pasteSpecial`), at the active cell. */
    fun pasteValues() {
        ask {
            dropMarker()
            send(SheetsCommand("edit.pasteSpecial", JSONObject().put("what", "values").put("at", selection.active)))
        }
    }

    /** The Fill item: the bottom-right handle becomes a fill handle until one fill or a tap elsewhere. */
    fun startFill() {
        ask {
            if (editing) commit(Move.NONE)
            menuOpen = false
            filling = true
            fillPreview = null
        }
    }

    fun endFill() {
        filling = false
        fillPreview = null
    }

    /**
     * The fill handle was let go over [target]: `edit.autoFill` from the selection, as a series ([mode] `copy` with
     * Ctrl or Option held on the pointer's square handle); fill mode ends.
     */
    fun fill(target: SheetRange, mode: String = "series") {
        val source = selection.range
        endFill()
        if (target == source || !editable) return
        ask {
            val params = JSONObject().put("source", SheetSelection.a1(source)).put("target", SheetSelection.a1(target)).put("mode", mode)
            send(SheetsCommand("edit.autoFill", params)) { selection = SheetSelection(target, row, col) }
        }
    }

    // Fill › Series… (R5)

    /** The Series dialog is open (the context menu's Series…, the ribbon's Data tab). */
    var seriesOpen by mutableStateOf(false)

    /** For a series refused as too long: how many cells fit (the dialog says so). */
    var seriesLimit = 0
        private set

    /** The range a series fills: the selection, whole rows and columns cut to the used range. */
    val seriesRange: SheetRange get() = selection.commandRange(layout?.used)

    /** Opens the Series dialog, after U-3 (so nothing typed in it is lost to the prompt); an edit commits first. */
    fun openSeries() {
        if (!editable) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        ask { seriesOpen = true }
    }

    /**
     * Fills the selection as a series (`edit.fillSeries`, one undo step), or says why it can't ([SheetFillSeries.plan]).
     * A range one cell long in the series' direction needs a stop value: each lane's first value is read (`sheet.read`,
     * in the lane), the range grows to the longest lane's series, counted exactly as GridCraft fills it, and that range
     * is selected afterwards, exactly the cells filled.
     */
    suspend fun fillSeries(options: SheetFillSeries.Options): SheetFillSeries.Problem? {
        val range = seriesRange
        val s = sheet
        val length = if (options.direction == SheetFillSeries.Direction.ROWS) range.cols else range.rows
        // The lanes' first values: to grow one cell to its stop, and to keep any date series within the sheet's dates.
        val needed = (length == 1 && options.stop != null) || options.type == SheetFillSeries.Type.DATE
        val starts = if (needed) seriesStarts(s, range, options.direction) else emptyList()
        // Off the main thread, each distinct start counted once (R5c re-review N1: a count can walk 100,000 steps).
        val planned = withContext(Dispatchers.Default) { SheetFillSeries.plan(range, options, starts.distinct()) }
        return when (val plan = planned) {
            is SheetFillSeries.Plan.Refused -> {
                seriesLimit = plan.limit
                plan.problem
            }
            is SheetFillSeries.Plan.Fill -> {
                if (s != sheet) return null
                ask {
                    send(SheetsCommand("edit.fillSeries", plan.params)) {
                        if (plan.range != range) selection = SheetSelection(plan.range, plan.range.row, plan.range.col)
                    }
                }
                null
            }
        }
    }

    /**
     * The first value of each lane of [range] (a one-cell-long series): its columns for a series in columns, its rows for
     * one in rows, read raw (`sheet.read`), at most [MAX_SERIES_LANES]. A number per lane, or null where there is none.
     * When the read fails, the active cell's value stands for every lane.
     */
    private suspend fun seriesStarts(s: Int, range: SheetRange, direction: SheetFillSeries.Direction): List<Double?> {
        val first = if (direction == SheetFillSeries.Direction.ROWS) range.copy(cols = 1, rows = minOf(range.rows, MAX_SERIES_LANES))
        else range.copy(rows = 1, cols = minOf(range.cols, MAX_SERIES_LANES))
        val fallback = listOf(cellValue as? Double)
        val answer = try {
            engine { e -> e.run(command("sheet.read", JSONObject().put("sheet", s).put("range", SheetSelection.a1(first))), revision).json() }
        } catch (e: SheetsEngine.BridgeException) {
            null
        } ?: return fallback
        val rows = answer.optJSONObject("result")?.optJSONArray("values") ?: return fallback
        val out = ArrayList<Double?>()
        for (r in 0 until rows.length()) {
            val row = rows.optJSONArray(r) ?: continue
            for (c in 0 until row.length()) out += (row.opt(c) as? Number)?.toDouble()
        }
        return out
    }

    // Formatting (R3 Part 2): each one command (one undo step) on the selection, after the U-3 check.

    /** The range a format acts on: the selection as it is (whole rows and columns are line formats in GridCraft). */
    private fun formatA1(): String = selection.a1

    private fun format(
        build: () -> SheetFormatCommand,
        failed: ((SheetsEngine.BridgeException) -> Unit)? = null,
        after: ((JSONObject?) -> Unit)? = null,
    ) {
        ask {
            val cmd = build()
            send(SheetsCommand(cmd.id, cmd.params), failed = failed, after = after)
        }
    }

    /** Bold, italic, underline, strikethrough and wrap: the whole selection takes the opposite of the active cell's state. */
    fun toggle(toggle: SheetFormats.Toggle) = format({ SheetFormats.toggle(toggle, formatA1(), format) })

    fun align(align: SheetFormats.Align) = format({ SheetFormats.align(align, formatA1()) })

    /** [name] null: the workbook's default font. */
    fun setFont(name: String?) {
        val font = name ?: layout?.fontFamily ?: return
        format({ SheetFormats.fontName(formatA1(), font) })
    }

    /** [points] null: the workbook's default size. */
    fun setFontSize(points: Double?) {
        val size = points ?: layout?.fontSize ?: return
        format({ SheetFormats.fontSize(formatA1(), size) })
    }

    fun setFontColor(rgb: String?) = format({ SheetFormats.fontColor(formatA1(), rgb) })

    fun setFill(rgb: String?) = format({ SheetFormats.fillColor(formatA1(), rgb) })

    fun setBorders(border: SheetFormats.Border) = format({ SheetFormats.borders(formatA1(), border) })

    /** Merge works on a cell range of more than one cell. */
    val canMerge: Boolean get() = selection.kind == SheetSelection.Kind.CELLS && !selection.isSingleCell

    /** Unmerge: the selection holds or touches a merge. */
    val canUnmerge: Boolean get() = selectedMerge != null || cells.merges.any { SheetSelection.intersects(it, selection.range) }

    /**
     * Merge Cells. GridCraft keeps only the upper-left value and drops the others without asking, so when another
     * cell of the range holds a value (read from the viewport, in the lane) the screen asks first ([merging]):
     * Merge goes on ([confirmMerge]), Cancel does nothing.
     */
    fun merge() {
        if (!canMerge) return
        ask {
            val range = selection.range
            val used = layout?.used
            val s = sheet
            change {
                val loses = try {
                    engine { e ->
                        SheetMerge.reads(range, used).any { part ->
                            SheetMerge.losesValues(range, e.viewport(SheetViewport.Request(s, part.row, part.col, part.rows, part.cols)).cells)
                        }
                    }
                } catch (e: SheetsEngine.BridgeException) {
                    alert = Alert(R.string.sheets_error_action, e.message?.takeIf { it.isNotBlank() })
                    return@change
                } ?: return@change
                if (range != selection.range || s != sheet) return@change
                if (loses) merging = true else send(SheetsCommand("home.mergeCells", SheetFormats.merge(SheetSelection.a1(range)).params))
            }
        }
    }

    fun confirmMerge() {
        merging = false
        if (!canMerge) return
        val cmd = SheetFormats.merge(formatA1())
        send(SheetsCommand(cmd.id, cmd.params))
    }

    fun cancelMerge() {
        merging = false
    }

    fun unmerge() = format({ SheetFormats.unmerge(formatA1()) })

    /** The rows a row height acts on: the selection's, cut to the used range when whole columns or the sheet are selected. */
    private fun sizeRows(): String = when (selection.kind) {
        SheetSelection.Kind.COLUMNS, SheetSelection.Kind.ALL -> selection.copy(range = selection.commandRange(layout?.used), kind = SheetSelection.Kind.CELLS).rowsSpec
        else -> selection.rowsSpec
    }

    /** The columns a column width acts on: the selection's, cut to the used range when whole rows or the sheet are selected. */
    private fun sizeCols(): String = when (selection.kind) {
        SheetSelection.Kind.ROWS, SheetSelection.Kind.ALL -> selection.copy(range = selection.commandRange(layout?.used), kind = SheetSelection.Kind.CELLS).colsSpec
        else -> selection.colsSpec
    }

    /** Row height in points (sent as points × 4/3). */
    fun setRowHeight(points: Double) = format({ SheetFormats.rowHeight(sizeRows(), points) })

    fun setColumnWidth(points: Double) = format({ SheetFormats.columnWidth(sizeCols(), points) })

    fun autofitRows() = format({ SheetFormats.autofitRows(sizeRows()) })

    fun autofitColumns() = format({ SheetFormats.autofitColumns(sizeCols()) })

    /** A header border dragged with the pointer: [col] (all the selected columns when it is one of them) to [points]. */
    fun resizeColumn(col: Int, points: Double) {
        val spec = if (selection.kind == SheetSelection.Kind.COLUMNS && selection.contains(0, col)) selection.colsSpec
        else "${columnName(col)}:${columnName(col)}"
        format({ SheetFormats.columnWidth(spec, points) })
    }

    fun resizeRow(r: Int, points: Double) {
        val spec = if (selection.kind == SheetSelection.Kind.ROWS && selection.contains(r, 0)) selection.rowsSpec else "${r + 1}:${r + 1}"
        format({ SheetFormats.rowHeight(spec, points) })
    }

    /**
     * A number format for the selection: [category]'s named format, the device locale's currency or accounting code,
     * or Custom's [custom] code as typed, whose refusal shows under its field ([customError]).
     */
    fun setNumberFormat(category: SheetNumberFormats.Category, custom: String? = null) {
        customError = null
        customReason = null
        if (category == SheetNumberFormats.Category.CUSTOM && custom.isNullOrBlank()) return
        val money = money
        val isCustom = category == SheetNumberFormats.Category.CUSTOM
        format(
            { SheetFormatCommand("home.numberFormat", SheetNumberFormats.params(category, formatA1(), money, custom)) },
            // A refused code shows under the field that sent it; with no field on screen any more, as an alert.
            failed = if (isCustom) { e ->
                if (customFields > 0) {
                    customReason = e.reason
                    customError = e.message.orEmpty()
                } else {
                    alert = Alert(R.string.sheets_number_refused, e.message?.takeIf { it.isNotBlank() && SheetNumberFormats.refusal(e.reason) == null },
                        detailRes = SheetNumberFormats.refusal(e.reason))
                }
            } else null,
            after = if (isCustom) { _ -> customApplied++ } else null,
        )
    }

    /** A Custom code field came on screen ([shown]) or went away. */
    fun customField(shown: Boolean) {
        customFields = maxOf(0, customFields + if (shown) 1 else -1)
    }

    fun clearCustomError() {
        customError = null
        customReason = null
    }

    /** Clear Formats and Clear All (the ribbon's Clear menu), on the selection cut to the used range. */
    fun clearFormats() = ask { send(SheetsCommand("edit.clearFormats", JSONObject().put("range", commandA1()))) }

    fun clearAll() = ask { send(SheetsCommand("edit.clearAll", JSONObject().put("range", commandA1()))) }

    /**
     * Reads each number category's example for the active cell (`SS_FORMAT` in the lane, with the session locale's
     * conventions): numbers in every category; text in General, Text and Custom; nothing for an empty cell.
     */
    fun loadExamples() {
        val value = cellValue
        val current = format.numberCode
        val money = money
        examplesJob?.cancel()
        if (value == null) {
            numberExamples = emptyMap()
            return
        }
        val localeJson = localeJson()
        examplesJob = read {
            val out = LinkedHashMap<SheetNumberFormats.Category, String>()
            for (category in SheetNumberFormats.Category.entries) {
                val numeric = category != SheetNumberFormats.Category.GENERAL && category != SheetNumberFormats.Category.TEXT &&
                    category != SheetNumberFormats.Category.CUSTOM
                if (value !is Double && numeric) continue
                val request = SheetNumberFormats.formatRequest(value, SheetNumberFormats.exampleCode(category, money, current), localeJson)
                val text = try {
                    engine { formatter(request) }?.let { JSONObject(it).optString("text") }
                } catch (e: Exception) {
                    Log.w(TAG, "format example failed: ${e.javaClass.simpleName}")
                    null
                } ?: continue
                out[category] = text
            }
            numberExamples = out
        }
    }

    // Keyboard and pointer (R3 Part 2)

    /** Esc: ends an edit, fill mode, or the copy marker (and GridCraft's copy); false when there was nothing to end. */
    fun escape(): Boolean {
        when {
            editing -> cancelEdit()
            filling -> endFill()
            moving -> endMoving()
            copiedRange != null -> endMarker()
            else -> return false
        }
        return true
    }

    /**
     * Ctrl+D and Ctrl+R: Fill Down (Right) over the selection; a one-row (one-column) selection fills from the row
     * above (the column to the left), as Excel does. Nothing above or left: nothing to fill.
     */
    fun fillKey(down: Boolean) {
        val range = selection.commandRange(layout?.used)
        val target = when {
            down && range.rows == 1 && range.row > 0 -> SheetRange(range.row - 1, range.col, 2, range.cols)
            !down && range.cols == 1 && range.col > 0 -> SheetRange(range.row, range.col - 1, range.rows, 2)
            else -> range
        }
        if ((down && target.rows < 2) || (!down && target.cols < 2)) return
        ask { send(SheetsCommand(if (down) "edit.fillDown" else "edit.fillRight", JSONObject().put("range", SheetSelection.a1(target)))) }
    }

    /** Shift+arrow: moves the corner opposite the active cell one shown line, the active cell staying. */
    fun extend(move: Move) {
        if (move == Move.NONE) return
        val base = if (selection.kind == SheetSelection.Kind.CELLS) selection else SheetSelection.cell(row, col)
        val (fr, fc) = base.farCorner
        val r = if (move.rows != 0) rows.step(fr, move.rows) else fr
        val c = if (move.cols != 0) cols.step(fc, move.cols) else fc
        extendTo(r, c, base)
    }

    /** Shift-click: the range from the active cell to [r], [c]. */
    fun extendTo(r: Int, c: Int, base: SheetSelection = selection) {
        val next = base.extendedTo(r.coerceIn(0, SheetAxis.MAX_ROWS - 1), c.coerceIn(0, SheetAxis.MAX_COLS - 1))
        if (next == selection) return
        drag(next)
        settle()
    }

    // Sheet tabs

    /** + : a new sheet after the shown one (GridCraft's `SheetN`), shown. Never on a CSV. */
    fun addSheet() {
        if (!SheetTabRules.canAdd(csv, editable)) return
        ask {
            sheetChange(command("home.insertSheet", JSONObject().put("before", sheet + 1))) { result, _ ->
                result?.optInt("index", -1)?.takeIf { it >= 0 }
            }
        }
    }

    /**
     * Renames sheet [index] to [name]; [done] gets null when it's done or nothing changed, or the refusal to
     * show under the field (the dialog stays open). An empty field is refused here, as GridCraft would.
     */
    fun renameSheet(index: Int, name: String, done: (NameRefusal?) -> Unit) {
        val old = sheets.getOrNull(index)?.name
        // Nothing to rename, or no session to do it (closed, read-only): a failure, never a quiet success (review M3).
        if (old == null || !editable) return done(NameRefusal(null, "", failed = true))
        if (name.isEmpty()) return done(NameRefusal("empty", ""))
        if (name == old) return done(null)
        ask {
            change {
                val renamed = try {
                    engine { s -> runChange(s, command("sheet.rename", JSONObject().put("sheet", index).put("name", name)), layout = false) }
                } catch (e: SheetsEngine.BridgeException) {
                    return@change done(NameRefusal(e.reason, e.message.orEmpty()))
                }
                // The session is gone (the screen closed): nothing was renamed, and the dialog says so (review M3).
                if (renamed == null) return@change done(NameRefusal(null, "", failed = true))
                selections.remove(old)?.let { selections[name] = it }
                if (old in revealed) revealed = revealed - old + name
                if (copiedSheet == old) copiedSheet = name
                // The rename is done; a failed re-read of the tabs is a refresh error, not a refusal.
                try {
                    engine { s -> sheets = s.sheets().sheets }
                } catch (e: SheetsEngine.BridgeException) {
                    alert = Alert(R.string.sheets_error_refresh, e.message?.takeIf { it.isNotBlank() })
                }
                done(null)
            }
        }
    }

    /** Duplicate: a copy right after it (`Name (2)`), shown. A refusal (a 31-character name) shows the engine's words. */
    fun duplicateSheet(index: Int) {
        if (csv) return
        ask {
            sheetChange(command("sheet.move", JSONObject().put("sheet", index).put("to", index + 1).put("copy", true))) { _, _ -> index + 1 }
        }
    }

    /** Move Left or Right ([direction] -1 or 1), past hidden sheets, to the next tab's place. */
    fun moveSheet(index: Int, direction: Int) {
        val to = SheetTabRules.moveTarget(sheets, index, direction) ?: return
        val moved = sheets[index].name
        ask {
            sheetChange(command("sheet.move", JSONObject().put("sheet", index).put("to", to))) { _, after ->
                if (index == sheet) after.indexOfFirst { it.name == moved } else null
            }
        }
    }

    fun hideSheet(index: Int) {
        if (!SheetTabRules.menu(sheets, index, csv, editable).hide) return
        val before = sheets
        ask {
            sheetChange(command("sheet.hide", JSONObject().put("sheet", index))) { _, after ->
                if (index == sheet) SheetTabRules.neighbour(before, index, after) else null
            }
        }
    }

    fun unhideSheet(index: Int) {
        if (!SheetTabRules.canUnhide(csv, editable)) return
        ask { sheetChange(command("sheet.unhide", JSONObject().put("sheet", index))) { _, _ -> index } }
    }

    /** Delete (after the screen's confirmation): never the last visible sheet. */
    fun deleteSheet(index: Int) {
        if (!SheetTabRules.menu(sheets, index, csv, editable).delete) return
        val before = sheets
        ask {
            sheetChange(command("home.deleteSheet", JSONObject().put("sheet", index))) { _, after ->
                if (index == sheet) SheetTabRules.neighbour(before, index, after)
                else after.indexOfFirst { it.name == before[sheet].name }
            }
        }
    }

    /**
     * Runs a sheet command, reads the tabs again, and shows the sheet [show] picks from the result and the new
     * list (null: the one shown, wherever it went). Tiles are dropped, since sheet indices may have moved.
     */
    private fun sheetChange(
        json: String,
        failed: ((SheetsEngine.BridgeException) -> Unit)? = null,
        show: (JSONObject?, List<SheetInfo>) -> Int?,
    ) {
        if (editing) commit(Move.NONE)
        menuOpen = false
        endMarker()
        change {
            val answer = applyChange(json, layout = false, failure = R.string.sheets_error_sheet, failed = failed) ?: return@change
            val shown = sheetName
            shown?.let { selections[it] = selection }
            val list = engine { it.sheets() } ?: return@change
            sheets = list.sheets
            val target = show(answer.optJSONObject("result"), list.sheets)?.takeIf { it in list.sheets.indices }
                ?: list.sheets.indexOfFirst { it.name == shown }.takeIf { it >= 0 }
                ?: list.sheets.indexOfFirst { it.visibility == SheetInfo.Visibility.VISIBLE }.coerceAtLeast(0)
            tiles.clear()
            showSheet(target, remember = false)
        }
    }

    /**
     * After an undo or a redo: the tabs again. The sheet shown stays when it is still at its place (or was only
     * renamed); otherwise it is found by name, else the first visible sheet shows.
     */
    private suspend fun reloadSheets() {
        val list = engine { it.sheets() } ?: return
        val old = sheets
        if (list.sheets == old) return
        val shown = old.getOrNull(sheet)?.name
        shown?.let { selections[it] = selection }
        sheets = list.sheets
        val byName = list.sheets.indexOfFirst { it.name == shown && it.visibility != SheetInfo.Visibility.VERY_HIDDEN }
        val samePlace = list.sheets.size == old.size && list.sheets.getOrNull(sheet)?.visibility == SheetInfo.Visibility.VISIBLE
        val target = when {
            byName >= 0 -> byName
            samePlace -> sheet
            else -> list.sheets.indexOfFirst { it.visibility == SheetInfo.Visibility.VISIBLE }.coerceAtLeast(0)
        }
        if (target == sheet) return
        tiles.clear()
        showSheet(target, if (byName >= 0) selection else null, remember = false)
    }

    // Running changes

    /**
     * In the lane: activates the shown sheet ([activate]), runs [before] (a view command) if any, then one change
     * at the current revision, and takes in
     * the new revision (a save follows), the layout ([layout]) and `SS_COMMANDS`. Throws the engine's error,
     * after which the workbook is as it was.
     */
    private suspend fun runChange(s: SheetsSession, json: String, activate: Boolean = true, layout: Boolean = true, before: String? = null): JSONObject {
        // The user's own change (or Undo) ends "Senko edited this sheet": its Undo would undo the user's step (final review I2).
        senkoEdit = null
        if (activate) activate(s, sheet)
        before?.let { view ->
            val out = s.run(view, revision)
            revision = runCatching { out.json().getLong("revision") }.getOrDefault(out.revision)
        }
        val output = s.run(json, revision)
        val answer = output.json()
        val next = runCatching { answer.getLong("revision") }.getOrDefault(output.revision)
        if (next != revision) {
            revision = next
            saver.changed(next)
            if (layout) runCatching { s.layout(sheet) }.getOrNull()?.let(::applyLayout)
        }
        refreshCommands(s)
        refreshPivots(s)
        return answer
    }

    /**
     * Runs one change in the lane ([runChange]); an error shows an alert titled [failure] with the engine's words
     * and changes nothing. [nothingToDo], checked in the lane first, skips the change silently. The answer, or
     * null when nothing was applied.
     */
    private suspend fun applyChange(
        json: String,
        activate: Boolean = true,
        layout: Boolean = true,
        @StringRes failure: Int = R.string.sheets_error_change,
        before: String? = null,
        /** Takes the failure instead of the alert (Custom's code shows it under its field). */
        failed: ((SheetsEngine.BridgeException) -> Unit)? = null,
        nothingToDo: (suspend (SheetsSession) -> Boolean)? = null,
    ): JSONObject? {
        val answer = try {
            engine { s ->
                // Ask Senko holds the workbook: a user change that got past the entry checks lands nothing. Unreachable
                // while every entry checks [editable] and Ask's first edit waits for [hasQueuedChanges]; logged so a
                // future bypass shows.
                if (askHolding) {
                    Log.w(TAG, "a user change reached the lane while Ask Senko holds the sheet; dropped")
                    return@engine null
                }
                if (nothingToDo?.invoke(s) == true) return@engine null
                runChange(s, json, activate, layout, before)
            }
        } catch (e: SheetsEngine.BridgeException) {
            if (failed != null && e.code != "limit") failed(e)
            else alert = Alert(if (e.code == "limit") R.string.sheets_error_limit else failure, e.message?.takeIf { it.isNotBlank() })
            null
        }
        if (answer != null) {
            fetch()
        } else {
            // The engine kept the cell as it was: show what it holds.
            loadContent()
        }
        return answer
    }

    /**
     * `SS_COMMANDS` again (Undo, Redo, Paste Values and the menu follow it). Holding the lane. A failure keeps the
     * last answer and is shown (review M2), unless an alert already says what went wrong.
     */
    private suspend fun refreshCommands(s: SheetsSession) {
        commands = try {
            SheetCommands.parse(s.commands())
        } catch (e: SheetsEngine.BridgeException) {
            if (alert == null) alert = Alert(R.string.sheets_error_commands, e.message?.takeIf { it.isNotBlank() })
            commands
        } catch (e: org.json.JSONException) {
            if (alert == null) alert = Alert(R.string.sheets_error_commands, null)
            commands
        }
    }

    // Reading cells

    private fun fetch() {
        rebuild()
        if (fetching?.isActive == true || closed) return
        fetching = read {
            while (true) {
                val step = try {
                    engine { s ->
                        val key = wanted().firstOrNull { tiles.needs(it, revision) } ?: return@engine null
                        Triple(key, revision, s.viewport(key.request(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS)))
                    }
                } catch (e: SheetsEngine.BridgeException) {
                    Log.w(TAG, "viewport failed: status ${e.status}, code ${e.code}")
                    null
                } ?: break
                tiles.put(step.first, step.second, step.third)
                rebuild()
            }
        }
    }

    /** The tiles to read, nearest first: the visible ones (frozen panes included), then a margin of one tile. */
    private fun wanted(): List<SheetTiles.Key> {
        val w = window
        val visible = ArrayList<SheetTiles.Key>()
        fun add(rows: IntRange, cols: IntRange) {
            for (k in tiles.keys(sheet, rows, cols)) if (k !in visible) visible += k
        }
        add(w.rows, w.cols)
        if (w.frozenRows > 0) add(0 until w.frozenRows, w.cols)
        if (w.frozenCols > 0) add(w.rows, 0 until w.frozenCols)
        if (w.frozenRows > 0 && w.frozenCols > 0) add(0 until w.frozenRows, 0 until w.frozenCols)
        val margin = tiles.keys(sheet, widen(w.rows, SheetTiles.TILE_ROWS, SheetAxis.MAX_ROWS), widen(w.cols, SheetTiles.TILE_COLS, SheetAxis.MAX_COLS))
        return visible + margin.filter { it !in visible }
    }

    private fun widen(range: IntRange, by: Int, limit: Int): IntRange =
        if (range.isEmpty()) range else maxOf(0, range.first - by)..minOf(limit - 1, range.last + by)

    /** Rebuilds [cells] from the tiles around the window when those tiles or their contents changed. */
    private fun rebuild() {
        val keys = wanted()
        if (keys == coveredKeys && tiles.generation == coveredGeneration) return
        coveredKeys = keys
        coveredGeneration = tiles.generation
        cells = SheetCells.of(keys.mapNotNull { tiles.tile(it) })
    }

    // Saving and closing

    /** The saver's write: the workbook's bytes from the lane, then an atomic overwrite of the file. */
    private suspend fun writeFile(): Boolean {
        if (deleted) return true
        return try {
            val format = SheetFiles.saveFormat(file)
            val (saved, at) = engine { s -> s.save(format) to revision } ?: return false
            // The file lock and the revision on disk (final review I1): an agent edit writes newer bytes in the lane, so a
            // save of an older revision still in flight never lands over them afterwards.
            fileLock.withLock {
                // Deleted while this save waited: nothing brings the file back.
                if (deleted) return true
                if (at >= diskRevision) {
                    val old = file
                    if (SheetFiles.isXls(old.name)) {
                        // R5 wave 2: an .xls is never written. Its first save makes "‹stem›.xlsx" beside it (unique), and
                        // this screen edits that from now on.
                        val created = withContext(Dispatchers.IO) {
                            store.create(SheetFiles.xlsxTitle(old), saved.bytes, "xlsx").also { SheetsDocumentId.transfer(old, it) }
                        }
                        moved(created)
                    } else {
                        // The replace drops the file's attributes: its Ask Senko id goes back on.
                        withContext(Dispatchers.IO) { SheetsDocumentId.keeping(file) { store.overwrite(file, saved.bytes) } }
                    }
                    diskRevision = at
                }
            }
            saveFailed = false
            noteSaveWarnings(saved.sheetWarnings)
            true
        } catch (e: Exception) {
            Log.w(TAG, "save failed: ${e.javaClass.simpleName}")
            saveFailed = true
            false
        }
    }

    /** What a save reported beyond the open's warnings and the U-3 list the user accepted, each once. */
    private fun noteSaveWarnings(saveWarnings: List<SheetWarning>) {
        // xls_saved_as_xlsx: the notice already said so when the .xls opened (R5 wave 2).
        val accepted = dropped.map { it.code }.toSet() + XLS_SAVED_AS_XLSX
        val notes = SheetFiles.newSaveWarnings(openSheetWarnings, saveWarnings, accepted).filter { shownSaveWarnings.add(it.code to it.part) }
        if (notes.isNotEmpty() && !closed) {
            alert = Alert(R.string.sheets_save_note, null, SheetFiles.summary(notes))
        }
    }

    /**
     * Saves now, after every edit queued so far (before sharing the file). Returns whether the file on disk
     * now holds them all.
     */
    suspend fun flush(): Boolean {
        lane.withLock { }
        saver.flush()
        return !saver.dirty
    }

    /** Going to the background: commits a draft (ruling M9) and saves now, after queued edits. */
    fun saveNow() {
        if (closed) return
        if (editing) commit(Move.NONE)
        val job = saveScope.launch(start = CoroutineStart.UNDISPATCHED) {
            lane.withLock { }
            saver.flush()
        }
        SheetsSaves.track(file, job)
    }

    /**
     * The screen is going away: commits a draft, waits for every change already queued (the lane is fair, so
     * they come first), saves what is unsaved, then closes the session. A final save that fails is reported
     * through [onCloseFailed]. A note the commit makes goes to [onNote], since the screen is going.
     */
    fun close() {
        if (closed) return
        closing = true
        // A note still on the screen's toast would be cut short: the app's toast shows it instead (review M4).
        toast?.let { onNote(it) }
        toast = null
        if (editing && readOnly == null) commit(Move.NONE)
        editing = false
        closed = true
        val job = saveScope.launch(start = CoroutineStart.UNDISPATCHED) {
            lane.withLock { }
            saver.flush()
            val lost = saver.dirty
            lane.withLock {
                session?.close()
                session = null
            }
            if (lost) onCloseFailed(file)
        }
        SheetsSaves.track(file, job)
    }

    /**
     * Make a Copy (and U-3's Edit a Copy): the workbook as a new file beside this one in its own format, a macro
     * `.xlsx` as `.xlsm` so the copy keeps its macros. Null when it failed.
     */
    suspend fun saveCopy(): File? {
        return try {
            val format = SheetFiles.copyFormat(file, openSheetWarnings)
            val saved = engine { it.save(format) } ?: return null
            withContext(Dispatchers.IO) { store.create(SheetFiles.copyTitle(file), saved.bytes, format) }
        } catch (e: Exception) {
            Log.w(TAG, "copy failed: ${e.javaClass.simpleName}")
            alert = Alert(R.string.sheets_error_copy, null)
            null
        }
    }

    // The file (the Office shell's menu)

    /** The spreadsheet was deleted from its menu: nothing writes the file again, and the screen closes. */
    var deleted by mutableStateOf(false)
        private set

    /** Counts the names [rename] couldn't give ([com.usesenko.app.ui.shell.ShellMenu.renamesRefused]). */
    var renamesRefused by mutableIntStateOf(0)
        private set

    /** This screen may rename and delete the file: it is open here to edit. */
    val ownsFile: Boolean get() = phase == Phase.Ready && readOnly == null && !closed && !deleted

    private fun moved(to: File) {
        val old = file
        file = to
        // A screen that has closed gave its file back already.
        if (!closed) onFileMoved(old, to)
    }

    /** Ask Senko's message holds the workbook: a note says so, and the file stays as it is. */
    private fun heldByAsk(): Boolean = askHolding.also { if (it) note(R.string.office_ask_busy) }

    /**
     * Renames the file; the screen goes on saving to its new name. It waits its turn in [lane] and [fileLock], so no save
     * or agent edit is between reading the name and writing to it.
     */
    fun rename(title: String) {
        if (!ownsFile || heldByAsk()) {
            renamesRefused++
            return
        }
        val job = saveScope.launch(start = CoroutineStart.UNDISPATCHED) {
            lane.withLock {
                fileLock.withLock {
                    if (deleted) return@launch
                    val renamed = try {
                        withContext(Dispatchers.IO) { store.rename(file, title) }
                    } catch (e: Exception) {
                        Log.w(TAG, "rename failed: ${e.javaClass.simpleName}")
                        alert = Alert(R.string.office_error_rename_failed, null)
                        null
                    }
                    if (renamed == null || renamed.name == file.name) renamesRefused++ else moved(renamed)
                }
            }
        }
        SheetsSaves.track(file, job)
    }

    /** Commits a draft and saves. False when something is unsaved, or the draft waits for U-3's answer. */
    suspend fun settleFile(): Boolean {
        if (editing) commit(Move.NONE)
        if (prompting) return false
        return flush().also { if (!it) alert = Alert(R.string.sheets_share_unsaved, null) }
    }

    /** Copy: the saved file duplicated beside this one. This one stays open, and a note names the copy. */
    suspend fun duplicate(): File? {
        if (phase != Phase.Ready || deleted || heldByAsk() || !settleFile()) return null
        return try {
            val copy = fileLock.withLock { withContext(Dispatchers.IO) { store.duplicate(file) } }
            toolNote = ToolNote(R.string.office_saved_copy, copy.nameWithoutExtension)
            copy
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "duplicate failed: ${e.javaClass.simpleName}")
            alert = Alert(R.string.sheets_error_copy, null)
            null
        }
    }

    /** Deletes the file once the user confirmed. Nothing is saved afterwards. True when it is gone. */
    suspend fun delete(): Boolean {
        if (!ownsFile || heldByAsk()) return false
        return lane.withLock {
            fileLock.withLock {
                try {
                    withContext(NonCancellable + Dispatchers.IO) { store.delete(file) }
                    deleted = true
                } catch (e: Exception) {
                    Log.w(TAG, "delete failed: ${e.javaClass.simpleName}")
                    alert = Alert(R.string.office_error_delete_failed, null)
                }
                deleted
            }
        }
    }

    /** Gridlines are the sheet's own setting: saved with it, and one undo step. */
    fun setGridlines(on: Boolean) = ask { send(SheetsCommand("view.gridlines", JSONObject().put("on", on))) }

    /** A PDF is being made (Share › Export as PDF, Print): the menu's items wait. */
    var exporting by mutableStateOf(false)
        private set

    /**
     * Share › Export as PDF and Print (R5): the workbook as GridCraft prints it (`SS_SAVE_AS pdf`, every sheet; the
     * engine takes no sheet or range options), in the lane after every queued edit, a draft committed first. Null
     * when it failed, with an alert that says so.
     */
    suspend fun pdf(): ByteArray? = pdfOf("pdf")

    /** `SS_SAVE_AS` with [format]: `pdf`, or a PDF's options JSON (R5 wave 2). */
    private suspend fun pdfOf(format: String): ByteArray? {
        if (phase != Phase.Ready || exporting) return null
        if (editing) commit(Move.NONE)
        exporting = true
        try {
            val saved = engine { it.save(format) } ?: return null
            if (SheetsExport.isPdf(saved.bytes)) return saved.bytes
            alert = Alert(R.string.sheets_export_failed, null)
        } catch (e: CancellationException) {
            throw e
        } catch (e: SheetsEngine.BridgeException) {
            alert = Alert(R.string.sheets_export_failed, e.message?.takeIf { it.isNotBlank() })
        } catch (e: OutOfMemoryError) {
            alert = Alert(R.string.sheets_export_failed, null)
        } catch (e: Exception) {
            // Any other failure is shown too, never thrown into the screen's scope (R5c review M1); its own words only
            // when it has some (N4: a class name means nothing to a user).
            alert = Alert(R.string.sheets_export_failed, e.message?.takeIf { it.isNotBlank() })
        } finally {
            exporting = false
        }
        return null
    }

    /** Find (wide windows): every match in the workbook, as (sheet, row, col), in reading order. */
    suspend fun find(text: String): List<Triple<Int, Int, Int>> {
        if (text.isBlank()) return emptyList()
        val answer = try {
            engine { s ->
                s.run(command("edit.find", JSONObject().put("what", text).put("all", true).put("within", "workbook").put("lookIn", "values")), revision).json()
            }
        } catch (e: SheetsEngine.BridgeException) {
            null
        } ?: return emptyList()
        val results = answer.optJSONObject("result")?.optJSONArray("results") ?: return emptyList()
        return List(results.length()) { results.getJSONObject(it) }.mapNotNull { hit ->
            val index = sheets.indexOfFirst { it.name == hit.optString("sheet") }
            val range = SheetRange.fromA1(hit.optString("cell")) ?: return@mapNotNull null
            if (index < 0 || sheets[index].visibility == SheetInfo.Visibility.VERY_HIDDEN) null else Triple(index, range.row, range.col)
        }
    }

    /** Shows a Find match: its sheet (revealing a hidden one) and the cell. */
    fun goTo(sheetIndex: Int, r: Int, c: Int) {
        if (sheetIndex != sheet) {
            val info = sheets[sheetIndex]
            if (info.visibility != SheetInfo.Visibility.VISIBLE) revealed = revealed + info.name
            selections[info.name] = SheetSelection.cell(r, c)
            selectSheet(sheetIndex)
        } else {
            select(r, c)
        }
    }

    // Charts (R5 wave 2): drawn above the grid at their anchors, from SS_CHART_RENDER display lists

    private val chartCache = ChartCache()

    /** Each chart's last display list, by id: the grid draws these until fresh ones come. */
    var chartDisplays by mutableStateOf<Map<Long, ChartDisplay>>(emptyMap(), referentialEqualityPolicy())
        private set

    /** The chart selected by a tap (outline and handles; the menu then offers the chart's commands). */
    var selectedChart by mutableStateOf<Long?>(null)
        private set

    /** The cells a chart was inserted from in this session, by id: its Show data (the list doesn't name a source). */
    private val chartSources = HashMap<Long, SheetRange>()
    private var chartJob: Job? = null

    /** The shown sheet's charts, in drawing order (the layout's list, read again after every edit). */
    val charts: List<SheetChart> get() = layout?.charts.orEmpty()

    val selectedChartInfo: SheetChart? get() = selectedChart?.let { id -> charts.firstOrNull { it.id == id } }

    /**
     * Renders the shown sheet's charts whose display list is stale ([ChartCache]): the workbook changed since, the zoom
     * moved a step ([scale] is device pixels per point, density × zoom), or the appearance ([dark]) changed. Each at its
     * anchor's unzoomed size, in the lane; a chart the engine refuses keeps its placeholder.
     */
    fun renderCharts(scale: Double, dark: Boolean) {
        val list = charts.filter { !it.unsupported }
        val s = sheet
        val step = chartCache.scaleStep(scale)
        chartJob?.cancel()
        chartJob = read {
            val ids = list.mapNotNull { it.id }.toSet()
            // The lists of this pass, published together (the grid records pictures for each change of the map, so one
            // publish per chart made N recordings of a growing set), except that a slow pass shows what it has every
            // CHART_PUBLISH_MS, so the charts still appear one after another on a big sheet.
            val fresh = LinkedHashMap<Long, ChartDisplay>()
            var published = System.nanoTime()
            fun publish() {
                if (s != sheet || fresh.isEmpty()) return
                chartDisplays = chartDisplays + fresh
                fresh.clear()
                published = System.nanoTime()
            }
            try {
                for (chart in list) {
                    val id = chart.id ?: continue
                    val display = try {
                        engine { e ->
                            val key = ChartCache.Key(s, id, revision, chart.anchor.width, chart.anchor.height, step, dark)
                            if (!chartCache.needs(key)) return@engine chartCache.get(s, id)
                            ChartDisplay.parse(JSONObject(e.chartRender(ChartCache.request(s, chart, step, dark)))).copy(scale = step).also { chartCache.put(key, it) }
                        }
                    } catch (e: SheetsEngine.BridgeException) {
                        // The chart keeps its placeholder: nothing to tell the user, and the engine's refusal says no more.
                        null
                    } catch (e: org.json.JSONException) {
                        null
                    }
                    // The same list again is no change (a data class compares every item): only a new one is published.
                    if (display != null && chartDisplays[id] !== display) fresh[id] = display
                    if ((System.nanoTime() - published) / 1_000_000 >= CHART_PUBLISH_MS) publish()
                }
            } finally {
                // A pass that is cancelled still shows the charts it finished.
                publish()
            }
            chartCache.keep(s, ids)
            if (s == sheet && chartDisplays.keys.any { it !in ids }) chartDisplays = chartDisplays.filterKeys { it in ids }
        }
    }

    /** A tap on a chart selects it (null: none); an edit in progress commits first. */
    fun selectChart(id: Long?) {
        if (editing) commit(Move.NONE)
        selectedChart = id
        if (id == null) menuOpen = false
    }

    /** The chart under a point of the sheet (points into the sheet, by row and column offsets), topmost first. */
    fun chartAt(row: Int, col: Int, dx: Double, dy: Double): SheetChart? = charts.lastOrNull { c ->
        val x0 = cols.offset(c.anchor.col) + c.anchor.dx
        val y0 = rows.offset(c.anchor.row) + c.anchor.dy
        val x = cols.offset(col) + dx
        val y = rows.offset(row) + dy
        x >= x0 && x <= x0 + c.anchor.width && y >= y0 && y <= y0 + c.anchor.height
    }

    private fun chartCommand(id: String, params: JSONObject, after: ((JSONObject?) -> Unit)? = null) {
        val chart = selectedChart ?: return
        ask { send(SheetsCommand(id, params.put("chart", chart)), after = after) }
    }

    /** Change Type: `chart.set {type, subtype?}`. */
    fun setChartType(type: SheetChartTypes.Type) =
        chartCommand("chart.set", JSONObject().put("type", type.type).apply { type.subtype?.let { put("subtype", it) } })

    /** Title: `chart.set {title}`; empty removes it. */
    fun setChartTitle(title: String) = chartCommand("chart.set", JSONObject().put("title", title))

    /** Legend on (at the bottom) or off. */
    fun setChartLegend(on: Boolean) = chartCommand("chart.set", JSONObject().put("legend", if (on) "bottom" else "none"))

    fun deleteChart() = chartCommand("chart.delete", JSONObject()) { selectedChart = null }

    /** Move, by dragging: `chart.move {at}`, the chart's top-left to the cell at [row], [col]. */
    fun moveChart(row: Int, col: Int) = chartCommand("chart.move", JSONObject().put("at", cellName(row, col)))

    /** The chart type picker: for Insert › Chart (the recommendations first) or Change Type. Null: closed. */
    enum class ChartPicker { INSERT, CHANGE }

    var chartPicker by mutableStateOf<Pair<ChartPicker, List<SheetChartTypes.Type>>?>(null)

    /** The chart Title dialog is open. */
    var chartTitleOpen by mutableStateOf(false)

    /** Insert › Chart: U-3 first, then the type picker with `insert.chartRecommendations`' choices. */
    fun openInsertChart() {
        if (!editable) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        ask { read { chartPicker = ChartPicker.INSERT to chartChoices() } }
    }

    fun openChangeChartType() {
        if (selectedChart == null || !editable) return
        menuOpen = false
        ask { chartPicker = ChartPicker.CHANGE to SheetChartTypes.MAIN }
    }

    fun openChartTitle() {
        if (selectedChart == null || !editable) return
        menuOpen = false
        ask { chartTitleOpen = true }
    }

    /** The field panel for the PivotTable at the active cell. */
    fun openPivotPanel() {
        menuOpen = false
        pivotPanelOpen = true
        loadPivotFields()
    }

    /**
     * Whether Show data is offered for the chart [id]: only a chart inserted in this session has a source the screen
     * knows (the chart list gives a count of series, not a range: R5 ruling). Others hide it.
     */
    fun canShowChartData(id: Long?): Boolean = id != null && chartSources.containsKey(id)

    /** Show data: selects the chart's source cells, when this session knows them; false when it doesn't. */
    fun showChartData(): Boolean {
        val range = selectedChart?.let { chartSources[it] } ?: return false
        selectedChart = null
        menuOpen = false
        selection = SheetSelection(range, range.row, range.col)
        settle()
        return true
    }

    /** Insert › Chart's choices for the selection (`insert.chartRecommendations`), best first; the main types without. */
    suspend fun chartChoices(): List<SheetChartTypes.Type> {
        val range = commandA1()
        val answer = try {
            engine { e -> e.run(command("insert.chartRecommendations", JSONObject().put("range", range)), revision).json() }
        } catch (e: SheetsEngine.BridgeException) {
            null
        }
        val recommended = SheetChartTypes.recommendations(answer?.opt("result"))
        return SheetChartTypes.merge(recommended)
    }

    /** Insert › Chart: `insert.chart {range, type, subtype?}` on the selection; the new chart is selected. */
    fun insertChart(type: SheetChartTypes.Type) {
        val range = selection.commandRange(layout?.used)
        ask {
            val params = JSONObject().put("range", SheetSelection.a1(range)).put("type", type.type)
            type.subtype?.let { params.put("subtype", it) }
            send(SheetsCommand("insert.chart", params)) { result ->
                result?.optLong("chart", -1L)?.takeIf { it >= 0 }?.let { id ->
                    chartSources[id] = range
                    selectedChart = id
                }
            }
        }
    }

    // PivotTables (R5 wave 2)

    /** Every PivotTable in the workbook (`pivot.list`), read again after every change. */
    var pivots by mutableStateOf<List<SheetPivots.Pivot>>(emptyList())
        private set

    /** The PivotTable whose report holds the active cell: its field panel can open. */
    val activePivot: SheetPivots.Pivot? get() = pivots.firstOrNull { it.holds(sheetName, row, col) }

    /** The field panel is open (a sheet on phones, a side panel on wide windows). */
    var pivotPanelOpen by mutableStateOf(false)

    /** The panel's source fields (`pivot.fields`) for [activePivot]. */
    var pivotFields by mutableStateOf<List<SheetPivots.Field>>(emptyList())
        private set

    /** A PivotTable command refused as `would_overwrite`, waiting for "Replace the data?" (the same command, then). */
    var pivotReplace by mutableStateOf<Pair<String, JSONObject>?>(null)
        private set

    /** A refusal to show (by reason, never by GridCraft's words): the reason, and the message for `other`. */
    data class PivotRefusal(val refusal: SheetPivots.Refusal, val message: String)

    var pivotRefusal by mutableStateOf<PivotRefusal?>(null)

    /** `pivot.list` again, holding the lane. A failure keeps the last list (a pure read). */
    private suspend fun refreshPivots(s: SheetsSession) {
        pivots = try {
            SheetPivots.list(s.run(command("pivot.list", JSONObject()), revision).json().opt("result"))
        } catch (e: SheetsEngine.BridgeException) {
            pivots
        } catch (e: org.json.JSONException) {
            pivots
        }
    }

    /** Reads the panel's fields for [activePivot] (a read in the lane). */
    fun loadPivotFields() {
        val pivot = activePivot ?: return
        read {
            val answer = try {
                engine { e -> e.run(command("pivot.fields", SheetPivots.named(pivot.name)), revision).json() }
            } catch (e: SheetsEngine.BridgeException) {
                null
            }
            pivotFields = SheetPivots.fields(answer?.opt("result"))
        }
    }

    private fun pivotFailed(id: String, params: JSONObject): (SheetsEngine.BridgeException) -> Unit = { e ->
        val refusal = SheetPivots.refusal(e.reason)
        if (refusal == SheetPivots.Refusal.REPLACE) {
            pivotReplace = id to params
        } else {
            pivotRefusal = PivotRefusal(refusal, e.message.orEmpty())
            // The panel was stale (a PivotTable or a field that is gone): read the list and the fields again (M4).
            if (refusal == SheetPivots.Refusal.GONE || refusal == SheetPivots.Refusal.BAD_FIELD) {
                read {
                    engine { s -> refreshPivots(s) }
                    loadPivotFields()
                }
            }
        }
    }

    /** One PivotTable command (one undo step, after U-3); `would_overwrite` asks, then sends it with `replace`. */
    private fun pivotCommand(id: String, params: JSONObject) {
        ask { send(SheetsCommand(id, params), failed = pivotFailed(id, params)) { loadPivotFields() } }
    }

    /**
     * Insert › PivotTable: `insert.pivotTable {source, destination: "new"}` from the selection (a cell picks its region,
     * as Excel does, through GridCraft's own rule); the new sheet shows, with the panel open on it.
     */
    fun insertPivot(replace: Boolean = false) {
        val source = if (selection.isSingleCell) currentRegionA1() else dataA1()
        val params = SheetPivots.create(source, replace)
        ask {
            sheetChange(command("insert.pivotTable", params), failed = pivotFailed("insert.pivotTable", params)) { result, list ->
                result?.optString("sheet")?.let { name -> list.indexOfFirst { it.name == name } }?.takeIf { it >= 0 }?.also {
                    // The report's first cell is selected on the new sheet, so the panel shows this PivotTable.
                    val at = (result.optString("anchor").ifEmpty { null } ?: result.optString("range"))
                        .substringAfterLast('!').let { SheetRange.fromA1(it) }
                    if (at != null) selections[result.optString("sheet")] = SheetSelection.cell(at.row, at.col)
                    pivotPanelOpen = true
                }
            }
        }
    }

    /** One cell: its region is the used range around it (Excel's current region needs GridCraft; the used range is close). */
    private fun currentRegionA1(): String = layout?.used?.let { SheetSelection.a1(it) } ?: selection.a1

    /** "Replace the data?": Replace sends the waiting command again with `replace: true`; Cancel drops it. */
    fun confirmPivotReplace(replace: Boolean) {
        val (id, params) = pivotReplace ?: return
        pivotReplace = null
        if (!replace) return
        if (id == "insert.pivotTable") insertPivot(replace = true)
        else pivotCommand(id, SheetPivots.replacing(params))
    }

    fun addPivotField(field: String, area: SheetPivots.Area) {
        val pivot = activePivot ?: return
        pivotCommand("pivot.addField", SheetPivots.add(pivot.name, field, area))
    }

    /** Removes [field] from [area], or from every area it is in when [area] is null (one command, one undo step). */
    fun removePivotField(field: String, area: SheetPivots.Area?) {
        val pivot = activePivot ?: return
        pivotCommand("pivot.removeField", SheetPivots.remove(pivot.name, field, area))
    }

    fun movePivotField(field: String, from: SheetPivots.Area, to: SheetPivots.Area, position: Int? = null) {
        val pivot = activePivot ?: return
        pivotCommand("pivot.moveField", SheetPivots.move(pivot.name, field, from, to, position))
    }

    fun setPivotAggregation(caption: String, func: SheetPivots.Func) {
        val pivot = activePivot ?: return
        pivotCommand("pivot.valueSettings", SheetPivots.aggregate(pivot.name, caption, func))
    }

    fun refreshPivot() {
        val pivot = activePivot ?: return
        pivotCommand("pivot.refresh", SheetPivots.named(pivot.name))
    }

    /** Change Source: the selection's cells (or [source], A1 with an optional sheet). */
    fun changePivotSource(source: String) {
        val pivot = activePivot ?: return
        pivotCommand("pivot.changeSource", SheetPivots.changeSource(pivot.name, source))
    }

    fun deletePivot() {
        val pivot = activePivot ?: return
        pivotPanelOpen = false
        ask { send(SheetsCommand("pivot.delete", SheetPivots.named(pivot.name)), failed = pivotFailed("pivot.delete", SheetPivots.named(pivot.name))) }
    }

    // The Analyze tools (GridCraft v0.20.0): Quick Analysis totals, text to numbers, tracing, Pick from List, outlines,
    // a chart's data range, moving cells, Solver and a PivotTable's Show Details. iOS mirror: SheetsToolsModel.swift.

    /** A passing note with a number or a cell in it ("Cells changed to numbers: 3"). */
    data class ToolNote(@StringRes val text: Int, val arg: Any? = null)

    var toolNote by mutableStateOf<ToolNote?>(null)

    /** One tool command, kept so "Replace the data?" can send it again. */
    class ToolCommand(val id: String, val params: JSONObject, val sheets: Boolean = false, val after: ((JSONObject?) -> Unit)? = null)

    /** A tool command refused as `would_overwrite`, waiting for "Replace the data?". */
    var toolReplace by mutableStateOf<ToolCommand?>(null)
        private set

    /** A tool's refusal to show (by reason, never by GridCraft's words): the reason, and the message for `OTHER`. */
    data class ToolRefusal(val refusal: SheetTools.Refusal, val message: String)

    var toolRefusal by mutableStateOf<ToolRefusal?>(null)

    private fun toolFailed(cmd: ToolCommand): (SheetsEngine.BridgeException) -> Unit = { e ->
        val refusal = if (e.code == "engine") SheetTools.refusal(e.reason) else SheetTools.Refusal.OTHER
        if (refusal == SheetTools.Refusal.REPLACE) toolReplace = cmd
        else toolRefusal = ToolRefusal(refusal, if (e.code == "engine") e.message.orEmpty() else "")
    }

    /** One tool command (one undo step, after U-3); `would_overwrite` asks, then sends it with `overwrite`. */
    private fun toolCommand(cmd: ToolCommand) {
        ask {
            if (cmd.sheets) {
                sheetChange(command(cmd.id, cmd.params), failed = toolFailed(cmd)) { result, list ->
                    cmd.after?.invoke(result)
                    shownAfterTool?.let { name -> list.indexOfFirst { it.name == name } }?.takeIf { it >= 0 }.also { shownAfterTool = null }
                }
            } else {
                send(SheetsCommand(cmd.id, cmd.params), failed = toolFailed(cmd), after = cmd.after)
            }
        }
    }

    /** The sheet a sheet-making tool (Show Details, a Solver report) asks to show next, by name. */
    private var shownAfterTool: String? = null

    private fun toolCommand(id: String, params: JSONObject, after: ((JSONObject?) -> Unit)? = null) = toolCommand(ToolCommand(id, params, after = after))

    /** "Replace the data?": Replace sends the waiting command again with `overwrite: true`; Cancel drops it. */
    fun confirmToolReplace(replace: Boolean) {
        val cmd = toolReplace ?: return
        toolReplace = null
        if (replace) toolCommand(ToolCommand(cmd.id, SheetTools.replacing(cmd.params), cmd.sheets, cmd.after))
    }

    /** Quick Analysis › Totals: the dialog is open for [totalsRange]. */
    var totalsOpen by mutableStateOf(false)
    var totalsRange by mutableStateOf("")
        private set

    /** Totals…: U-3 first, then the dialog (the selection, or the sheet's data around one cell). */
    fun openTotals() {
        if (!editable) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        ask {
            totalsRange = if (selection.isSingleCell) currentRegionA1() else dataA1()
            totalsOpen = true
        }
    }

    /** The totals are written beside the block and then selected. */
    fun addTotal(function: SheetTools.Total, direction: SheetTools.Direction) {
        totalsOpen = false
        toolCommand("analysis.addTotal", SheetTools.total(totalsRange, function, direction)) { result ->
            SheetTools.range(result?.optString("output"))?.let { selection = SheetSelection(it, it.row, it.col) }
        }
    }

    /** Text to Numbers: the selection's cells whose text is a number become numbers. */
    fun convertToNumbers() {
        if (!editable) return
        toolCommand("formulas.convertToNumber", JSONObject().put("range", commandA1())) { result ->
            val converted = result?.optInt("converted") ?: 0
            toolNote = if (converted == 0) ToolNote(R.string.sheets_tools_no_text_numbers) else ToolNote(R.string.sheets_tools_converted, converted)
        }
    }

    /** The arrows on the grid, and the revision they were read at (an edit clears them). */
    var trace by mutableStateOf<SheetTools.Trace?>(null)
        private set
    private var traceRevision = 0L

    /** The arrows to draw: only on the sheet and at the revision they were read. */
    val traceArrows: List<SheetTools.Arrow> get() = trace?.takeIf { it.sheet == sheet && traceRevision == revision }?.arrows.orEmpty()

    /** Trace Precedents, Trace Dependents or Trace Error on the active cell: arrows on the grid. A read (no U-3). */
    fun trace(kind: SheetTools.Arrow.Kind) {
        if (!isOpen) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        val r = row
        val c = col
        val s = sheet
        val name = sheetName ?: return
        val id = when (kind) {
            SheetTools.Arrow.Kind.PRECEDENT -> "formulas.tracePrecedents"
            SheetTools.Arrow.Kind.DEPENDENT -> "formulas.traceDependents"
            SheetTools.Arrow.Kind.ERROR -> "formulas.traceError"
        }
        read {
            val answer = toolRead(id, JSONObject().put("cell", cellName(r, c))) ?: return@read
            if (sheet != s) return@read
            val found = when (kind) {
                SheetTools.Arrow.Kind.PRECEDENT -> SheetTools.precedents(answer.opt("result"), r, c, s, name)
                SheetTools.Arrow.Kind.DEPENDENT -> SheetTools.dependents(answer.opt("result"), r, c, s, name)
                SheetTools.Arrow.Kind.ERROR -> SheetTools.errorTrace(answer.optJSONObject("result"), r, c, s, name)
            }
            if (found.isEmpty) {
                toolNote = ToolNote(when (kind) {
                    SheetTools.Arrow.Kind.PRECEDENT -> R.string.sheets_tools_no_precedents
                    SheetTools.Arrow.Kind.DEPENDENT -> R.string.sheets_tools_no_dependents
                    SheetTools.Arrow.Kind.ERROR -> if (found.error == null) R.string.sheets_tools_no_error else R.string.sheets_tools_error_here
                })
                return@read
            }
            trace = found
            traceRevision = revision
            if (found.elsewhere > 0) toolNote = ToolNote(R.string.sheets_tools_other_sheets, found.elsewhere)
            else if (kind == SheetTools.Arrow.Kind.ERROR && found.source != null) {
                toolNote = ToolNote(R.string.sheets_tools_error_starts, cellName(found.source.first, found.source.second))
            }
        }
    }

    /** Remove Arrows. */
    fun removeArrows() {
        trace = null
        read { toolRead("formulas.removeArrows", JSONObject(), quiet = true) }
    }

    /**
     * One read (or view-state command) on the shown sheet, in the lane; nothing joins the undo history. A refusal shows
     * by its reason unless [quiet]. Null when it failed.
     */
    private suspend fun toolRead(id: String, params: JSONObject, quiet: Boolean = false): JSONObject? = try {
        engine { s ->
            val out = s.run(command(id, params), revision)
            val answer = out.json()
            revision = runCatching { answer.getLong("revision") }.getOrDefault(out.revision)
            answer
        }
    } catch (e: SheetsEngine.BridgeException) {
        if (!quiet) toolRefusal = ToolRefusal(if (e.code == "engine") SheetTools.refusal(e.reason) else SheetTools.Refusal.OTHER,
            if (e.code == "engine") e.message.orEmpty() else "")
        null
    } catch (e: org.json.JSONException) {
        null
    }

    /** Go to Precedents or Go to Dependents: the cells on this sheet are selected (the first block of them). */
    fun goToTraced(kind: SheetTools.Arrow.Kind) {
        if (!isOpen) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        val cell = selection.active
        val s = sheet
        val id = if (kind == SheetTools.Arrow.Kind.DEPENDENT) "formulas.selectDependents" else "formulas.selectPrecedents"
        read {
            val answer = toolRead(id, JSONObject().put("cell", cell)) ?: return@read
            if (sheet != s) return@read
            val areas = SheetTools.areas(answer.optJSONObject("result"))
            val first = areas.firstOrNull() ?: return@read
            selection = SheetSelection(first, first.row, first.col).expanded(cells.merges)
            settle()
            if (areas.size > 1) toolNote = ToolNote(R.string.sheets_tools_first_of, areas.size)
        }
    }

    /** Pick from List: the active cell's list validation entries ([PickList]); null: closed. */
    data class PickList(val row: Int, val col: Int, val sheet: Int, val items: List<String>, val truncated: Boolean)

    var pickList by mutableStateOf<PickList?>(null)

    /** Pick from List…: the read asks nothing; the pick is the edit. */
    fun openPickList() {
        if (!editable) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        val r = row
        val c = col
        val s = sheet
        read {
            val answer = toolRead("data.validationList", JSONObject().put("cell", cellName(r, c))) ?: return@read
            if (sheet != s) return@read
            val (items, truncated) = SheetTools.listItems(answer.optJSONObject("result"))
            pickList = PickList(r, c, s, items, truncated)
        }
    }

    /** The search field changed: the engine's search (a word that starts with the text; case and accents ignored). */
    fun searchPickList(text: String) {
        val open = pickList ?: return
        val params = JSONObject().put("cell", cellName(open.row, open.col))
        text.trim().takeIf { it.isNotEmpty() }?.let { params.put("search", it) }
        read {
            val answer = toolRead("data.validationList", params, quiet = true) ?: return@read
            val now = pickList ?: return@read
            if (now.row != open.row || now.col != open.col || now.sheet != open.sheet || sheet != open.sheet) return@read
            val (items, truncated) = SheetTools.listItems(answer.optJSONObject("result"))
            pickList = now.copy(items = items, truncated = truncated)
        }
    }

    /** The picked entry goes into the cell (`cell.set`). */
    fun pick(item: String) {
        val open = pickList ?: return
        pickList = null
        ask { send(SheetsCommand("cell.set", JSONObject().put("sheet", open.sheet).put("cell", cellName(open.row, open.col)).put("input", item))) }
    }

    /** Outline…: its sheet is open. */
    var outlineOpen by mutableStateOf(false)

    fun group(axis: SheetTools.Axis) = toolCommand("data.group", SheetTools.lines(selection, axis))

    fun ungroup(axis: SheetTools.Axis) = toolCommand("data.ungroup", SheetTools.lines(selection, axis))

    /** Collapses or expands the selection's groups. */
    fun setDetail(axis: SheetTools.Axis, shown: Boolean) =
        toolCommand(if (shown) "data.showDetail" else "data.hideDetail", SheetTools.lines(selection, axis))

    /** A level button: 1 shows only the top summaries; the deepest level plus one shows everything. */
    fun showLevel(axis: SheetTools.Axis, level: Int) = toolCommand("data.showLevels", JSONObject().put(axis.id, level))

    fun setSummary(below: Boolean? = null, right: Boolean? = null) {
        val params = JSONObject()
        below?.let { params.put("summaryBelow", it) }
        right?.let { params.put("summaryRight", it) }
        if (params.length() > 0) toolCommand("data.outlineSettings", params)
    }

    /** A chart's Data Range dialog is open. */
    var chartRangeOpen by mutableStateOf(false)

    fun openChartRange() {
        if (selectedChart == null || !editable) return
        menuOpen = false
        ask { chartRangeOpen = true }
    }

    /** The block every series' values come from (`chart.setValuesRange`). */
    fun setChartRange(range: String) {
        chartRangeOpen = false
        val chart = selectedChart ?: return
        toolCommand("chart.setValuesRange", JSONObject().put("chart", chart).put("range", range.trim()))
    }

    /** Move Cells…: its dialog is open. */
    var moveOpen by mutableStateOf(false)

    /** Move mode: a drag on the selection moves its cells, until one move or a tap elsewhere. */
    var moving by mutableStateOf(false)
        private set

    /** The selection as the block Move Cells moves (whole rows and columns cut to the data). */
    val moveSource: SheetRange get() = selection.commandRange(layout?.used)

    fun openMove() {
        if (!editable) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        ask { moveOpen = true }
    }

    fun startMoving() {
        if (!editable) return
        moveOpen = false
        endFill()
        moving = true
    }

    fun endMoving() {
        moving = false
        fillPreview = null
    }

    /** The block let go at ([row], [col]) (its new top-left), or Move with a typed destination: `range.move`. */
    fun moveCells(source: SheetRange, row: Int, col: Int) {
        moveOpen = false
        endMoving()
        if (!editable || (row == source.row && col == source.col)) return
        toolCommand("range.move", SheetTools.move(source, row, col)) { result ->
            SheetTools.range(result?.optString("pasted"))?.let { selection = SheetSelection(it, it.row, it.col) }
        }
    }

    /** Solver: the form's model, how the last solve ended, a refusal to show in the form, and a note under Save and Load. */
    data class Solver(
        val model: SheetTools.SolverModel,
        val outcome: SheetTools.SolverOutcome? = null,
        val problem: String? = null,
        val failed: Boolean = false,
        val busy: Boolean = false,
        val note: ToolNote? = null,
        /** Bumped when the engine gave a model (the open, Load Model, Reset): the form takes it in. */
        val loaded: Int = 0,
    )

    var solver by mutableStateOf<Solver?>(null)
        private set

    /** Solver…: U-3 first, then the form with the sheet's model (or the active cell as the objective). */
    fun openSolver() {
        if (!editable) return
        menuOpen = false
        if (editing) commit(Move.NONE)
        val active = selection.active
        ask {
            read {
                val answer = toolRead("data.solver", JSONObject(), quiet = true)
                val model = SheetTools.SolverModel.parse(answer?.optJSONObject("result")?.opt("model")) ?: SheetTools.SolverModel(objective = active)
                solver = Solver(model)
            }
        }
    }

    fun closeSolver() {
        solver = null
    }

    /** A Solver command from the form: its refusals show in the form. */
    private fun solverCommand(id: String, params: JSONObject, sheets: Boolean = false, after: (JSONObject?) -> Unit) {
        val open = solver ?: return
        if (!editable) return
        solver = open.copy(busy = true, problem = null, failed = false, note = null)
        val cmd = ToolCommand(id, params, sheets, after)
        val failed: (SheetsEngine.BridgeException) -> Unit = { e ->
            if (e.code == "engine" && SheetTools.refusal(e.reason) == SheetTools.Refusal.REPLACE) {
                solver = solver?.copy(busy = false)
                toolReplace = cmd
            } else {
                solver = solver?.copy(busy = false, failed = true, problem = e.message?.takeIf { e.code == "engine" && it.isNotBlank() })
            }
        }
        val done: (JSONObject?) -> Unit = { result ->
            solver = solver?.copy(busy = false)
            after(result)
        }
        if (sheets) {
            sheetChange(command(id, params), failed = failed) { result, list ->
                done(result)
                shownAfterTool?.let { name -> list.indexOfFirst { it.name == name } }?.takeIf { it >= 0 }.also { shownAfterTool = null }
            }
        } else {
            send(SheetsCommand(id, params), failed = failed, after = done)
        }
    }

    /** Solve: the solution's values go into the variable cells (one undo step) and the model is kept on the sheet. */
    fun solve(model: SheetTools.SolverModel) {
        solver = solver?.copy(model = model, outcome = null)
        solverCommand("data.solver", model.params) { result -> solver = solver?.copy(outcome = SheetTools.SolverOutcome.parse(result)) }
    }

    /** Save Model: the sheet's model down a column from [cell]. */
    fun saveSolverModel(cell: String) = solverCommand("data.solverSaveModel", JSONObject().put("to", cell.trim())) { result ->
        result?.optString("range")?.takeIf { it.isNotEmpty() }?.let { solver = solver?.copy(note = ToolNote(R.string.sheets_solver_saved, SheetTools.local(it))) }
    }

    /** Load Model: the model saved at [cell] becomes the sheet's and fills the form. */
    fun loadSolverModel(cell: String) = solverCommand("data.solverLoadModel", JSONObject().put("from", cell.trim())) { result ->
        SheetTools.SolverModel.parse(result?.opt("model"))?.let { model ->
            solver = solver?.let { it.copy(model = model, outcome = null, note = ToolNote(R.string.sheets_solver_loaded), loaded = it.loaded + 1) }
        }
    }

    /** Reset: the sheet's model goes; the form empties. */
    fun resetSolver() = solverCommand("data.solverReset", JSONObject()) {
        solver = solver?.let { it.copy(model = SheetTools.SolverModel(), outcome = null, loaded = it.loaded + 1) }
    }

    /** Answer Report: a new sheet with the last solve's report, shown once the form has gone. */
    fun solverReport() = solverCommand("data.solverReport", JSONObject().put("reports", org.json.JSONArray().put("answer")), sheets = true) { result ->
        result?.optJSONArray("sheets")?.optString(0)?.takeIf { it.isNotEmpty() }?.let { name ->
            shownAfterTool = name
            solver = null
        }
    }

    /** Whether the active cell is in a PivotTable's report (Show Details needs a value cell of one). */
    val canShowPivotDetails: Boolean get() = activePivot != null && editable && commands.enabled("pivot.showDetails")

    /** Show Details: the source records behind the active value cell, on a new sheet, which then shows. */
    fun showPivotDetails() {
        if (activePivot == null) return
        pivotPanelOpen = false
        toolCommand(ToolCommand("pivot.showDetails", SheetPivots.showDetails(selection.active), sheets = true) { result ->
            shownAfterTool = result?.optString("sheet")?.takeIf { it.isNotEmpty() }
        })
    }

    /** The panel's Allow Show Details. */
    fun setPivotShowDetails(on: Boolean) {
        val pivot = activePivot ?: return
        pivotCommand("pivot.options", SheetPivots.options(pivot.name, on))
    }

    // Export as PDF and Print, with options (R5 wave 2)

    /** The PDF of [options]: the whole workbook, this sheet, or the selection (`SS_SAVE_AS` with PDF options JSON). */
    suspend fun pdf(options: SheetPdfOptions): ByteArray? =
        pdfOf(options.json(sheet, if (options.scope == SheetPdfOptions.Scope.SELECTION) selection.commandRange(layout?.used) else null))

    /** Whether the selection is more than one cell (the PDF dialog offers Selection then). */
    val hasRangeSelection: Boolean get() = !selection.isSingleCell


    // R4: the agent (senko-sheets in chat, Ask Senko here) through this editor

    /** Runs [block] with the session in the lane, after every queued change (the agent's outline and read). */
    override suspend fun <T> agentSession(block: suspend (SheetsSession) -> T): T? = engine(block)

    /**
     * [agentSession] with the workbook's revision at that moment: what Ask Senko reads and the revision it read it at come
     * from one lane step, so no change can land between them.
     */
    suspend fun <T> agentStep(block: suspend (SheetsSession, Long) -> T): T? = engine { s -> block(s, revision) }

    /**
     * The agent's edit on this open file (task-r4-shared.md "Live editor coordination"; spec ruling 13), in agent.md's
     * "Order of checks". U-3: a file whose save would remove content the user hasn't accepted is refused, and the agent
     * never prompts. Then, in one lane step, the stale check and `check_edit`. A draft in the formula bar is committed
     * next, as its own step, so the user's typing is never lost (an edit sent at the revision before it is then stale).
     * In the lane: the stale check again, `SS_PREPARE_EDIT` at the editor's revision, the bytes
     * written atomically to the file, `SS_COMMIT_EDIT`; a failed write cancels and reports `engine`. Then the sheets,
     * the layout, the cells and `SS_COMMANDS` are read again, and the note offers Undo (a normal `edit.undo`, which
     * then autosaves).
     */
    override suspend fun agentEdit(batch: String, expected: Long?): SheetsAgentEdits.Outcome {
        // A screen that is opening, closing or read-only has no workbook to share: as iOS (final review M3).
        if (closed || closing || deleted || phase != Phase.Ready || readOnly != null) throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
        // An .xls is never written in place: the agent's live write would replace it (R5 wave 2).
        if (xlsSource != null) throw SheetsAgentFailure("permission", SheetsAgent.XLS_MESSAGE)
        if (dropped.isNotEmpty() && !consented) throw SheetsAgentFailure("permission", SheetsAgent.U3_MESSAGE)
        // agent.md "Order of checks": U-3, then --revision, then check_edit (one lane step, after the user's queued
        // changes), then the engine. A refused revision or batch never commits the user's draft.
        engine { s ->
            if (expected != null && expected != revision) throw SheetsAgentFailure("stale", SheetsAgent.staleMessage(expected, revision))
            SheetsAgent.check(s, batch)
        } ?: throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
        if (editing) commit(Move.NONE)
        val format = SheetFiles.saveFormat(file)
        val outcome = lane.withLock {
            // Once the lane is held the edit runs to the end, its refresh included, whoever cancels (final review I4).
            withContext(NonCancellable) {
                val s = session?.takeIf { !deleted } ?: throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
                // Again: the draft just committed, or another change of the user's, moved the revision since the check.
                if (expected != null && expected != revision) throw SheetsAgentFailure("stale", SheetsAgent.staleMessage(expected, revision))
                val out = SheetsAgentEdits.live(
                    s, revision, batch, format, file.name, checked = true,
                    keep = { withContext(Dispatchers.IO) { com.usesenko.app.office.core.DocumentStore.readInPlace(file) } },
                ) { bytes ->
                    // Newer than anything a save in flight captured: such a save sees it and doesn't land over it.
                    fileLock.withLock {
                        withContext(Dispatchers.IO) { agentWrite(file, bytes) }
                        diskRevision = revision + 1
                    }
                }
                fileLock.withLock { diskRevision = out.revision }
                revision = out.revision
                // The file holds this revision (and every change before it): nothing to autosave for it.
                saver.opened(out.revision)
                saveFailed = false
                runCatching { s.layout(sheet) }.getOrNull()?.let(::applyLayout)
                refreshCommands(s)
                out
            }
        }
        withContext(NonCancellable) {
            reloadSheets()
            fetch()
            loadContent()
            // Ask Senko's panel edits carry their own Undo there (one per message): no note for them (Task 10).
            if (currentCoroutineContext()[PanelEditKey] == null) {
                senkoEdit = SenkoEdit(++senkoEdits, outcome.revision, SheetsAgent.summaryLines(outcome.summary))
            }
        }
        return outcome
    }

    /**
     * Marks an edit as Ask Senko's panel's own (SheetsEditorHost runs its `senko-sheets` edits in it): the "Senko edited
     * this sheet" note is for other chats' edits, since the panel offers the message's Undo itself. Another chat's edit
     * while the panel's message runs still gets the note.
     */
    object PanelEdit : kotlin.coroutines.AbstractCoroutineContextElement(PanelEditKey)

    /** [PanelEdit]'s key. */
    object PanelEditKey : kotlin.coroutines.CoroutineContext.Key<PanelEdit>

    /**
     * The editor's Undo and Redo controls: there is a step, and the user may change the workbook now (never while Ask
     * Senko holds it). Every Undo/Redo control reads these, so none forgets the hold.
     */
    val undoEnabled: Boolean get() = canUndo && editable
    val redoEnabled: Boolean get() = canRedo && editable

    /** The workbook's revision now (the Ask card's and the note's Undo are offered while it is still their edit's). */
    val workbookRevision: Long get() = revision

    /** Whether the note's Undo still undoes Senko's edit: nothing changed the sheet since (final review I2). */
    val canUndoSenkoEdit: Boolean get() = senkoEdit?.revision == revision && canUndo

    /** The note's Undo: the agent's edit is one step, undone as any other (it then autosaves). */
    fun undoSenkoEdit() {
        if (!canUndoSenkoEdit) return
        senkoEdit = null
        undo()
    }


    /** The sheet shown, by name. */
    val shownSheet: String? get() = sheets.getOrNull(sheet)?.name

    private fun cellSet(s: Int, r: Int, c: Int, text: String): String =
        command("cell.set", JSONObject().put("sheet", s).put("cell", cellName(r, c)).put("input", text))

    private fun command(id: String, params: JSONObject): String = JSONObject().put("id", id).put("params", params).toString()

    companion object {
        private const val TAG = "SheetsModel"

        /** A render pass shows the charts it has made at least this often (ms), so a sheet of many charts fills in as it goes. */
        const val CHART_PUBLISH_MS = 120L
        const val DEFAULT_ROW_HEIGHT = 15.0
        const val DEFAULT_COL_WIDTH = 48.0

        /** warnings.md: an .xls saved as .xlsx (effect changed). */
        const val XLS_SAVED_AS_XLSX = "xls_saved_as_xlsx"

        /** At most this many lanes' first values are read for a one-cell-long series. */
        const val MAX_SERIES_LANES = 10_000
    }
}

/**
 * Writes still running for a file, by file: the saves of screens that closed, and the claims of headless agent edits
 * (agent.md "The file's claim"). Opening the file waits for all of them ([await], in [SheetsModel.load]), so a screen
 * never reads the bytes from before the last edit and never saves over a write it didn't see. [scope] outlives every
 * screen. iOS mirror: OfficeOpenDocuments.claimForAgent / waitForAgentWrites.
 */
object SheetsSaves {
    /** Made on first use: the claim and wait paths never touch the main dispatcher (JVM tests run them without one). */
    val scope by lazy { CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate) }

    /** The running jobs for each file, oldest first; guarded by this object. */
    private val jobs = HashMap<String, MutableList<Job>>()

    private fun key(file: File): String = runCatching { file.canonicalPath }.getOrDefault(file.path)

    private fun running(key: String): List<Job> = synchronized(this) { jobs[key]?.toList().orEmpty() }

    fun track(file: File, job: Job) {
        val key = key(file)
        synchronized(this) { jobs.getOrPut(key) { mutableListOf() } += job }
        job.invokeOnCompletion {
            synchronized(this) {
                val list = jobs[key] ?: return@synchronized
                list.remove(job)
                if (list.isEmpty()) jobs.remove(key)
            }
        }
    }

    /** Waits until no save or claim runs for [file], those taken while it waits included. It never fails. */
    suspend fun await(file: File) {
        val key = key(file)
        while (true) {
            val list = running(key)
            if (list.isEmpty()) return
            list.joinAll()
        }
    }

    /** Whether a save or a headless edit holds [file] now. */
    fun isHeld(file: File): Boolean = running(key(file)).isNotEmpty()

    /**
     * Tests only (R4f review M9): forgets every save and claim, so one test's leftovers can't hold another's file in this
     * process-wide registry. The jobs themselves are left alone.
     */
    @androidx.annotation.VisibleForTesting
    fun reset() {
        synchronized(this) { jobs.clear() }
    }

    /**
     * A headless agent edit's claim on [file]: taken at once (call it in the same main-thread step as the check that no
     * screen shows the file), then [block] runs once the saves and claims taken before it are done, one write at a
     * time. A screen opening the file meanwhile waits in [await] until [block] ends.
     */
    suspend fun <T> claim(file: File, onTimeout: () -> Nothing = { throw WaitTimeout(file) }, block: suspend () -> T): T {
        val key = key(file)
        val before = running(key)
        val claim = Job()
        track(file, claim)
        try {
            // R5 ruling: at most [CLAIM_WAIT_MS] for the saves and claims before it (a closing screen's last save), then
            // [onTimeout] refuses, as iOS does; the claim is released either way.
            withTimeoutOrNull(CLAIM_WAIT_MS) { before.joinAll() } ?: onTimeout()
            return block()
        } finally {
            claim.complete()
        }
    }

    /** How long a headless edit waits for the writes before it (R5 ruling, as iOS): 30 s. */
    const val CLAIM_WAIT_MS = 30_000L

    /** A [claim] that waited [CLAIM_WAIT_MS] in vain. */
    class WaitTimeout(file: File) : RuntimeException("${file.name} is still being saved.")
}
