package com.usesenko.app.office.sheets.ask

import android.content.Context
import androidx.annotation.MainThread
import androidx.annotation.VisibleForTesting
import androidx.compose.runtime.snapshotFlow
import com.usesenko.app.R
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.office.sheets.EngineSession
import com.usesenko.app.office.sheets.SheetSelection
import com.usesenko.app.office.sheets.SheetsModel
import com.usesenko.app.office.sheets.agent.SheetsAgent
import com.usesenko.app.office.sheets.agent.SheetsAgentCommand
import com.usesenko.app.office.sheets.agent.SheetsAgentEnvironment
import com.usesenko.app.office.sheets.agent.SheetsAgentFailure
import com.usesenko.app.office.sheets.core.SheetsLocale
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorAskHost
import com.usesenko.app.ui.editor.panel.EditorPanelChip
import com.usesenko.app.ui.editor.panel.EditorPanelState
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Ask Senko in Sheets on the chat engine (spec 2026-11-16 §4.4, §4.6, §4.8; phase 3 plan Task 9): the open spreadsheet as
 * a [ChatEditorHost]. The chat runs the turns; this host offers `senko_sheets`, the prompt section, the per-request note
 * ("Sheet1 · B2:C9" plus the chip), and runs each call on the editor's own session: reads through the editor's lane,
 * edits through `senko-sheets` scoped to this file ([SheetsAgentCommand]), so reads see what the user sees and edits land
 * live.
 *
 * One message is one Undo: Sheets counts the message's edits and the panel's Undo replays the editor's `undo()` that many
 * times (spec §4.8), while the sheet is still at the revision the last edit left. Senko's first edit in a message holds
 * the sheet ([SheetsModel.holdForAsk], with this host as the owner): the user's edits wait from there until
 * [endMessage]. Reads, other `senko-sheets` calls, Copy, Share, PDF and selecting keep working. Edits go out at the
 * revision Senko last read (`--revision`), so a sheet changed underneath is refused `stale_revision` and Senko is told
 * to read again.
 *
 * Every tool call, [beginMessage] and [endMessage] runs strictly in order, one at a time (ruling R4): the chat runs a
 * turn's tool calls in parallel, so the host queues its own work on [scope]. Main thread. The host follows the editor's
 * state itself (a snapshot observer on [scope]). The chat keeps only a weak reference to its host: the editor holds this
 * host for as long as the panel can use it, and calls [abandon] when it closes. iOS twin:
 * Office/Sheets/Agent/SheetsEditorHost.swift.
 */
class SheetsEditorHost(
    val model: SheetsModel,
    /** Runs the host's queue and its observer: the Sheets screen's scope (the main thread) in the app. */
    private val scope: CoroutineScope,
    private val messages: Messages = Messages(),
    /** Whether the "Sheets" permission lets Senko edit (not Not Allowed); Ask asks no prompt, as the old card. */
    private val editAllowed: () -> Boolean = {
        OffloadPermissionManager.getLevel(SheetsAgent.PERMISSION) != OffloadPermissionManager.PermissionLevel.NOT_ALLOWED
    },
    /** How long Senko's first edit waits for the user to finish a formula-bar edit before it is refused `busy`. */
    private val draftWaitMs: Long = DRAFT_WAIT_MS,
    /**
     * The spreadsheet's stable id (SheetsDocumentId, xattr `user.senko.sheet.id`). Reading it touches the file's
     * attributes (and, on a stamp mismatch, the folder's): the caller may compute it off the main thread and pass it in.
     */
    val documentId: String = SheetsDocumentId.id(model.file),
) : EditorAskHost {
    /** The panel's texts; the app passes them from the resources ([from]). */
    class Messages(val changedSince: String = "The sheet changed since, so Undo is off.") {
        companion object {
            fun from(context: Context): Messages =
                Messages(changedSince = LocaleWrap.localized(context).getString(R.string.sheets_ask_undo_changed))
        }
    }

    /** The chip's selection: the sheet and range when the chip was set. */
    data class Selection(val sheet: String?, val range: String, val label: String)

    /** What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo. */
    val state = EditorPanelState()

    /** The grid's selection on the chip (the menu's Ask Senko); the note names it while the chip shows its label. */
    var selection: Selection? = null
        private set

    /** The file's title and name, kept for when the editor has closed. Read from any thread ([documentRef]). */
    @Volatile private var name: String = model.file.nameWithoutExtension
    @Volatile private var openedFile: String = model.file.name

    // Per message.
    /** This host holds the sheet ([SheetsModel.holdForAsk]) for the running message. */
    override var holding = false
        private set
    /** [abandon] let this host go: it never holds a sheet again (a call that outlives a close can't take it back). */
    override var detached = false
        private set
    /** Senko's edits that changed the sheet in this message. */
    var edits = 0
        private set
    /** The revision this message's last edit left. */
    private var lastChange: Long? = null
    /** The previous message's Undo while the lock is held but nothing has landed: a refusal that lets go puts it back. */
    private var undoBeforeHold: Pair<Int, Long?>? = null
    /** The host's queue: the last queued item. Each item starts after the one before has finished. */
    private var tail: Job? = null

    // Across messages.
    /** The revision Senko last read (or its own last edit left); edits go out at it. */
    private var seen: Long? = null
    /** The latest message's edits, which the panel's Undo replays. */
    var undoEdits = 0
        private set
    /** The sheet's revision after the latest message's last edit: the panel's Undo works while the sheet is still at it. */
    var revisionAfter: Long? = null
        private set

    /** Tests: holdForAsk calls this host made. */
    var holds = 0
        private set
    /** Tests: each tool call's start and end, in the order they ran (off unless a test sets a list). */
    @VisibleForTesting
    var trace: MutableList<String>? = null

    init {
        state.onRemoveChip = { setChip(withSelection = false) }
        state.onUndo = { enqueue { undo() } }
        sheetChanged()
        scope.launch {
            snapshotFlow {
                listOf(
                    model.revisionNow, model.sheet, model.sheets, model.selection, model.nameBox, model.phase, model.file,
                    model.askHolding, model.canUndo, model.editing, model.hasQueuedChanges, model.isOpen,
                )
            }.collect { sheetChanged() }
        }
    }

    /**
     * The chip for the next message: the grid's selection now (the cell menu), or none (top bar, ribbon, the chip's ✕).
     * The host can't see whether the chat is answering: the caller must not call this while the chat's view model is
     * processing (`ChatViewModel.isStreaming`), or the running message's note would change under it.
     */
    @MainThread
    override fun setChip(withSelection: Boolean) {
        selection = if (withSelection && model.isOpen) {
            Selection(model.shownSheet, SheetSelection.a1(model.selection.commandRange(model.layout?.used)), askContext(model))
        } else {
            null
        }
        state.chip.value = selection?.let { EditorPanelChip(it.label) }
    }

    /** The panel's Undo: the latest message's edits undone, newest first, while nothing changed the sheet since. */
    val canUndo: Boolean
        get() {
            val after = revisionAfter ?: return false
            // A user edit still queued would be the step the first undo takes back; an open formula bar would be dropped.
            return undoEdits > 0 && !holding && model.editable && !model.editing && !model.hasQueuedChanges &&
                model.workbookRevision == after && model.canUndo
        }

    suspend fun undo() {
        if (!canUndo) { updateUndo(); return }
        val count = undoEdits
        undoEdits = 0
        revisionAfter = null
        repeat(count) { model.undo() }
        while (model.hasQueuedChanges) delay(POLL_MS)
        updateUndo()
    }

    /**
     * The editor closes while this host may still hold the sheet (a call outlives Stop): the message's edits become the
     * panel's Undo now, out of turn, and the sheet is let go, so the close goes ahead. From here the host never holds a
     * sheet again, its own late [endMessage] finds nothing to settle, and the hold's owner check keeps it off any later
     * holder's sheet.
     */
    @MainThread
    override suspend fun abandon() {
        detached = true
        if (holding) settleMessage()
    }

    /** Waits until everything queued so far (the last [endMessage] included) has run. */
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

    override val documentRef: DocumentRef get() = DocumentRef("sheets", documentId, name)

    override val tools: List<AgentToolDefinition> = listOf(SheetsAsk.TOOL)

    override val promptSection: String
        get() = PROMPT_TEMPLATE.replace("{commands}", SheetsAsk.COMMAND_LIST).replace("{name}", name)

    /** "Spreadsheet: Budget.xlsx", "Sheet1 · B2:C9", and the chip. Said to the model, so not localized. */
    override suspend fun contextNote(): String {
        if (!model.isOpen) return "Spreadsheet: $openedFile\nThe spreadsheet isn't open." // l10n-ok: said to the model
        val lines = mutableListOf("Spreadsheet: ${model.file.name}", askContext(model)) // l10n-ok: said to the model
        val selection = selection
        if (selection != null && state.chip.value?.label == selection.label) {
            lines += "Selected: ${selection.label} (range ${selection.range})" // l10n-ok: said to the model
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

    /** Per-message state starts over. The lock waits for the first edit. */
    override fun beginMessage() {
        enqueue { resetMessage() }
    }

    /** Lets the sheet go and sets the panel's Undo, for every outcome. Runs after the message's tool calls. */
    override fun endMessage(outcome: EditorMessageOutcome) {
        enqueue { withContext(NonCancellable) { settleMessage() } }
    }

    // Message lifecycle

    private fun resetMessage() {
        edits = 0
        lastChange = null
        undoBeforeHold = null
    }

    /** The message's edits become the panel's Undo (only the latest message's), and the sheet is let go. */
    private fun settleMessage() {
        if (edits > 0) {
            undoEdits = edits
            revisionAfter = lastChange
        }
        edits = 0
        lastChange = null
        undoBeforeHold = null
        if (holding) {
            holding = false
            model.releaseAsk(this)
        }
        state.senkoEditing.value = false
        updateUndo()
    }

    /**
     * Senko's first edit in this message: the user's queued changes finish and any formula-bar edit ends first, then the
     * sheet is held until [endMessage]. The check and the hold run in one main-thread step, so no user edit can start
     * between them. A formula bar still open after [draftWaitMs] is left as it is (the draft is the user's to commit or
     * cancel): the edit is refused `busy` and nothing is held. User changes still queued after as long (a lane held by a
     * long step) are refused `busy` too, rather than hold the host's queue indefinitely.
     *
     * The wait for queued changes is what keeps a user's committed change from reaching the lane while the sheet is
     * held, where SheetsModel.applyChange would drop it.
     */
    private suspend fun takeSheet(): EditorHostToolResult? {
        if (holding) return null
        if (detached) return refuse("closed", CLOSED)
        var waited = 0L
        while (true) {
            if (!model.isOpen || detached) return refuse("closed", CLOSED)
            if (!model.editing && !model.hasQueuedChanges) break
            if (waited >= draftWaitMs) return refuse("busy", if (model.editing) TYPING else BUSY)
            delay(POLL_MS)
            waited += POLL_MS
        }
        if (!model.holdForAsk(this)) return refuse("busy", BUSY)
        holding = true
        holds++
        // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
        undoBeforeHold = undoEdits to revisionAfter
        undoEdits = 0
        revisionAfter = null
        state.undo.value = EditorPanelUndo.None
        state.senkoEditing.value = true
        return null
    }

    /**
     * An edit refused before any of this message's edits landed: the user isn't locked out by a change that never
     * happened, and the previous message's Undo comes back.
     */
    private fun letGoIfNothingLanded() {
        if (!holding || edits > 0) return
        holding = false
        model.releaseAsk(this)
        state.senkoEditing.value = false
        undoBeforeHold?.let { (count, after) ->
            undoEdits = count
            revisionAfter = after
        }
        undoBeforeHold = null
        updateUndo()
    }

    // Panel state

    /** The editor's sheet, selection, revision or open state moved: the context line and Undo follow it. Main thread. */
    @MainThread
    fun sheetChanged() {
        if (model.isOpen) {
            state.contextLine.value = askContext(model)
            name = model.file.nameWithoutExtension
            openedFile = model.file.name
        }
        updateUndo()
    }

    private fun updateUndo() {
        if (holding) return
        val after = revisionAfter
        // Nothing to undo in a closed editor: the row goes, rather than saying the sheet changed.
        state.undo.value = when {
            after == null || undoEdits == 0 || !model.isOpen -> EditorPanelUndo.None
            model.workbookRevision == after -> EditorPanelUndo.Available
            else -> EditorPanelUndo.Unavailable(messages.changedSince)
        }
    }

    // Tools

    private fun refuse(code: String, message: String) = EditorHostToolResult(SheetsAsk.error(code, message), false)

    private fun ok(text: String) = EditorHostToolResult(text, true)

    private suspend fun run(name: String, argumentsJson: String): EditorHostToolResult {
        val label = trace?.let { it.size / 2 }
        trace?.add("start $label")
        try {
            val args = try { JSONObject(argumentsJson) } catch (_: Exception) { JSONObject() }
            if (name != SheetsAsk.TOOL_NAME) return refuse("invalid", "Only ${SheetsAsk.TOOL_NAME} is available here.") // l10n-ok: said to the model
            if (!model.isOpen) return refuse("closed", CLOSED)
            return when (val action = args.optString("action")) {
                "outline", "read" -> read(action, args)
                "edit" -> edit(args)
                else -> refuse("invalid", "Unknown action '$action'. Use outline, read or edit.") // l10n-ok: said to the model
            }
        } finally {
            trace?.add("end $label")
        }
    }

    /**
     * `outline` and `read`: the `SS_AGENT` reply as it is. The reply and the revision it was read at come from one lane
     * step ([SheetsModel.agentStep]): Senko's next edit goes out at exactly what it saw.
     */
    private suspend fun read(action: String, args: JSONObject): EditorHostToolResult {
        val request = if (action == "outline") {
            SheetsAgent.outline(open = true)
        } else {
            SheetsAgent.read(
                (args.opt("sheet") as? String)?.takeIf { it.isNotEmpty() },
                (args.opt("range") as? String)?.trim()?.takeIf { it.isNotEmpty() },
                formulas = args.opt("formulas") == true,
                open = true,
            )
        }
        return try {
            val (answer, revision) = model.agentStep { s, revision -> SheetsAgent.ask(s, request) to revision }
                ?: return refuse("closed", CLOSED)
            seen = revision
            ok(answer.toString())
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: SheetsAgentFailure) {
            refuse(failure.code, failure.message)
        } catch (e: Exception) {
            refuse("engine", e.message.orEmpty())
        }
    }

    /**
     * One edit batch at the revision Senko last read, through the editor (`senko-sheets edit` on this file: one undo
     * step, written to the file, the editor refreshed). Answered `{revision, results, changes, summary}`. An edit that
     * reached the editor runs to its end and is counted, even after Stop.
     */
    private suspend fun edit(args: JSONObject): EditorHostToolResult {
        val list = SheetsAsk.arguments(args, model.file.name)?.takeIf { "--commands" in it } ?: return refuse("invalid", BATCH_SHAPE)
        if (!editAllowed()) return refuse("permission", SheetsAsk.NOT_ALLOWED)
        currentCoroutineContext().ensureActive()
        takeSheet()?.let { return it }
        // No read yet in this chat: the edit goes out at the sheet as it is now, once the user's steps are in.
        if (seen == null) seen = withContext(NonCancellable) { model.agentStep { _, revision -> revision } }
        val at = seen ?: run {
            letGoIfNothingLanded()
            return refuse("closed", CLOSED)
        }
        // PanelEdit: the panel's Undo covers this edit, so the editor shows no "Senko edited this sheet" note for it.
        val output = withContext(NonCancellable + SheetsModel.PanelEdit) { SheetsAgentCommand.run(list + listOf("--revision", "$at"), environment()) }
        output.code?.let { code ->
            letGoIfNothingLanded()
            // [seen] stays at the old revision, so an edit without a fresh read is refused again: never retried blindly.
            return if (code == "stale") refuse("stale_revision", STALE_RETRY) else refuse(code, output.message.orEmpty())
        }
        val data = output.data ?: JSONObject()
        val revision = if (data.has("revision")) data.optLong("revision") else model.workbookRevision
        // Counted as soon as it lands, so a Stop right after keeps its Undo. A batch that changed nothing adds no step.
        // An edit that was already running when the editor closed ([abandon] settled the message) isn't counted: the
        // late endMessage then changes nothing.
        if (detached && !holding) {
            Unit
        } else if (revision != at) {
            edits++
            lastChange = revision
        } else {
            letGoIfNothingLanded()
        }
        seen = revision
        return ok(
            JSONObject().put("revision", data.opt("revision") ?: JSONObject.NULL)
                .put("results", data.optJSONArray("results") ?: JSONArray())
                .put("changes", data.optJSONArray("changes") ?: JSONArray())
                .put("summary", data.opt("summary") ?: JSONObject.NULL)
                .toString(),
        )
    }

    /** `senko-sheets` on this file only, through this editor (as the old card's ModelAskHost). */
    private fun environment(): SheetsAgentEnvironment {
        val mine = model.file
        fun same(f: File) = runCatching { f.canonicalFile == mine.canonicalFile }.getOrDefault(false)
        return SheetsAgentEnvironment(
            documentsDir = mine.parentFile ?: File("."),
            openEditor = { f -> model.takeIf { same(f) } },
            isOpen = ::same,
            openSession = { name, bytes -> EngineSession.open(name, bytes) },
            createSession = { EngineSession.create() },
            localeJson = { SheetsLocale.json() },
        )
    }

    companion object {
        const val DRAFT_WAIT_MS = 10_000L
        private const val POLL_MS = 30L

        private const val CLOSED = "The spreadsheet isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
        const val TYPING =
            "The user is typing in a cell, so the spreadsheet can't change now. Change nothing; tell the user you'll make the change once they finish typing and ask again." // l10n-ok: said to the model
        private const val BUSY = "The spreadsheet is busy. Try again in a moment." // l10n-ok: said to the model
        const val STALE_RETRY = "The spreadsheet changed since you last read it. Read it again (outline or read), then retry once." // l10n-ok: said to the model
        private const val BATCH_SHAPE = "The batch must be a JSON array of {\"id\", \"params\"} commands." // l10n-ok: said to the model

        /** "Sheet1 · B2:C9": the sheet shown and the name box (the panel's context line, and the note's position). */
        fun askContext(model: SheetsModel): String = listOfNotNull(model.shownSheet, model.nameBox).joinToString(" · ")

        /** The prompt section (spec §4.4 template + Sheets' editing guidance); word for word iOS's `promptTemplate`. */
        val PROMPT_TEMPLATE = listOf(
            "You are inside the user's spreadsheet '{name}'. Change it only with senko_sheets; never recreate it as a file or " +
                "describe edits instead of making them, unless the user asks for a file. Read before you edit.",
            "senko_sheets works on this spreadsheet only:",
            "- outline: its sheets, used ranges, tables and names.",
            "- read: cells as a Markdown table (sheet, range, formulas true to see formulas). Reads are capped; read the next " +
                "range when told.",
            "- edit: commands, a JSON array of GridCraft editing commands {\"id\",\"params\"} with explicit ranges, such as " +
                "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"D2\",\"input\":\"=SUM(B2:C2)\"}}] or " +
                "[{\"id\":\"home.bold\",\"params\":{\"range\":\"A1:D1\"}}]. The batch is applied all or nothing.",
            "Editing commands (1 to 256 in a batch; ranges are A1, \"B2\" or \"A1:C9\"; sheet is a name or 0-based index). " +
                "Only these ids are accepted:",
            "{commands}Type numbers and dates in inputs as en-US (1234.5, 3/15/2023), even when a read shows them in another " +
                "format. For many cells use one edit.paste. Charts and PivotTables can't be made or changed here, and copy, " +
                "cut, undo and redo belong to the user: say so instead of trying.",
            "Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool " +
                "changed the spreadsheet, so read it again before editing.",
            "Prefer formulas over typed results. Everything you change for one message is one step the user can undo. When " +
                "you change the sheet, say in one or two sentences what you changed. Don't paste the whole sheet back.",
            "Don't save the document's contents to memory unless the user asks.",
        ).joinToString("\n")

        /** The spreadsheet carrying [id] in [folder] (an Ask Senko chat reopening its document), or null. */
        fun fileFor(id: String, folder: File): File? = SheetsDocumentId.fileFor(id, folder)
    }
}
