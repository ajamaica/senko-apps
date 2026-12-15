package com.usesenko.app.code.ui

import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCompletionItem
import com.usesenko.app.code.core.CodeCompletionList
import com.usesenko.app.code.core.CodeCompletionModel
import com.usesenko.app.code.core.CodeDiagnostic
import com.usesenko.app.code.core.CodeEditorCommand
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeHover
import com.usesenko.app.code.core.CodeLspAnswer
import com.usesenko.app.code.core.CodeLspKind
import com.usesenko.app.code.core.CodeOrigin
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeSignatureHelp
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.code.core.CodeUntrustedText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** A running server's completion list in the editor. */
data class CodeCompletionShown(
    val tab: Long,
    val buffer: Long,
    /** The list and the revision it was made for (only an accept at that revision applies). */
    val model: CodeCompletionModel,
    /** The caret the list stands at now (it follows identifier typing until the list is asked again). */
    val caret: CodePos,
    /** The rows shown, filtered by the identifier before the caret. */
    val shown: List<CodeCompletionItem>,
    val selected: Int,
    val incomplete: Boolean,
) {
    override fun toString(): String = "CodeCompletionShown(${shown.size})"

    companion object {
        /** Rows on screen at once (the rest scroll). */
        const val MAX_ROWS = 8
        /** Rows kept at most (a list is up to 2,000 items; nobody scrolls past this). */
        const val MAX_KEPT = 200
    }
}

/**
 * An accepted row waiting for its resolve: bound to the tab, the revision and the caret the list was made for. Any caret
 * move, edit, tab change or dismissal cancels it, and the answer applies only if all three are still the same.
 */
data class CodePendingAccept(val tab: Long, val revision: Long, val caret: CodePos)

/** A running server's signature help, over the caret. */
data class CodeSignatureShown(val tab: Long, val revision: Long, /** The line the call is on: the banner goes when the caret leaves it. */ val line: Int,
                              val help: CodeSignatureHelp, /** The column it was asked at (the banner's anchor). */ val col: Int = 0)

/** One row of the hover card, made plain once when the answer came ([CodeUntrustedText]): a code part is monospaced. */
class CodeHoverRow(val text: String, val code: Boolean) {
    override fun toString(): String = "CodeHoverRow($code)"
}

/** The hover card: the server's answer at [pos] (none without a server) and the diagnostics there. */
data class CodeHoverShown(
    val tab: Long,
    val revision: Long,
    val pos: CodePos,
    val hover: CodeHover? = null,
    /** [hover]'s parts as shown, made once, off the main thread, when the answer came. */
    val rows: List<CodeHoverRow> = emptyList(),
    val diagnostics: List<CodeDiagnostic> = emptyList(),
    val loading: Boolean = false,
    /** Shown for a pointer resting on the text (it goes when the pointer moves on), not the Info key. */
    val pointer: Boolean = false,
) {
    override fun toString(): String = "CodeHoverShown($loading)"

    companion object {
        /** [hover]'s parts as the card shows them: plain, hidden characters visible, 64 KiB in all. */
        fun rows(hover: CodeHover): List<CodeHoverRow> {
            var left = CodeUntrustedText.HOVER_BYTES
            val out = ArrayList<CodeHoverRow>()
            for (part in hover.parts) {
                if (left <= 0) break
                val (text, code) = when (part) {
                    is CodeHover.Part.Text -> part.text to false
                    is CodeHover.Part.Code -> part.code to true
                }
                val bytes = CodeUntrustedText.prefix(text, left).toByteArray(Charsets.UTF_8).size
                left -= bytes
                out += CodeHoverRow(CodeUntrustedText.shown(text, bytes).trim('\n'), code)
            }
            return out.filter { it.text.isNotBlank() }
        }
    }
}

/**
 * Completion, signature help, hover and diagnostics in the editor (Phase 5 Tasks 5c and 6b). Every request is made after
 * the typing command has returned its revision, off the main thread ([com.usesenko.app.code.core.CodeLanguageService.request]),
 * and only to a server the person's tap started; an answer for another tab or an older revision is dropped. A slow or
 * silent server never holds a keystroke: typing runs in the engine synchronously and the requests run beside it. With no
 * server running, completion is the device's word list, and there is no signature help, no hover from a server and no
 * diagnostics. Everything a server says is shown plain ([CodeUntrustedText]). Nothing here plans, starts, restarts or
 * stops a server. Main thread. iOS twin: Code/UI/CodeIntelligence.swift.
 */
internal const val COMPLETION_DEBOUNCE_MS = 150L
/** After an edit to a file with diagnostics, they are read again this soon (the engine moves them with the text). */
internal const val DIAGNOSTICS_DEBOUNCE_MS = 100L

/** Whether the active tab's language has a running server (the person's tap started it). */
val CodeWorkspaceModel.serverRunning: Boolean
    get() {
        val tab = active ?: return false
        if (tab.kind != CodeFileKind.TEXT) return false
        return language?.serving(tab.language) == true
    }

/** A typed command ran (its revision is in the tab): what it asks of the editor's intelligence. */
internal fun CodeWorkspaceModel.intelligenceAfter(command: CodeEditorCommand) {
    if (hover != null) closeHover()
    signatureAfter(command)
    if (serverRunning) {
        if (words != null || wordJob != null) dismissWords()
        completionAfter(command)
    } else {
        closeCompletion()
        wordCompletionAfter(command)
    }
    if (diagnostics.all.isNotEmpty()) refreshDiagnosticsSoon()
}

// Completion

/** Whether a completion list (a server's or the device's words) shows: Return and Tab accept, arrows move, Esc closes. */
val CodeWorkspaceModel.popupShowing: Boolean
    get() = completion?.let { it.tab == activeTab } == true || words?.let { it.tab == activeTab } == true

internal fun CodeWorkspaceModel.closeCompletion() {
    completionJob?.cancel()
    completionJob = null
    refilterJob?.cancel()
    refilterJob = null
    pendingAccept = null
    if (completion != null) completion = null
}

/** A caret move, an edit or a tab change: an accept waiting for its resolve is dropped. */
internal fun CodeWorkspaceModel.cancelPendingAccept() {
    if (pendingAccept == null) return
    pendingAccept = null
    completionJob?.cancel()
    completionJob = null
}

/** The active tab's single caret as the editor has it now, or null (a selection, several carets, another buffer shown). */
private fun CodeWorkspaceModel.liveCaret(tab: CodeTab): CodePos? {
    if (editor.cache == null || editor.cache !== caches[tab.id]) return null
    val sel = editor.selections.singleOrNull() ?: return null
    return if (sel.isCaret) sel.head else null
}

private fun CodeWorkspaceModel.prefixAt(tab: CodeTab, caret: CodePos): String? {
    val cache = caches[tab.id] ?: return null
    return CodeCompletionModel.prefix(cache.wholeText(caret.line), caret.col).second
}

private fun CodeWorkspaceModel.completionAfter(command: CodeEditorCommand) {
    completionJob?.cancel()
    completionJob = null
    val tab = active ?: return closeCompletion()
    val caret = liveCaret(tab) ?: return closeCompletion()
    val typed = (command as? CodeCommand.Insert)?.text ?: return closeCompletion()
    val prefix = prefixAt(tab, caret) ?: return closeCompletion()
    if (CodeCompletionModel.keeps(typed)) {
        // The list follows the typing (filtered by the longer identifier) until the new one comes; it applies nothing
        // meanwhile (its revision is old). A list is asked from the second identifier character.
        // The refilter (up to 2,000 items) runs off the main thread; the rows follow a moment later, only if the list still
        // stands at this caret. It can't be accepted meanwhile: its revision is already older than the tab's.
        completion?.takeIf { it.tab == tab.id }?.let { shown ->
            completion = shown.copy(caret = caret)
            refilterJob?.cancel()
            refilterJob = scope.launch {
                val rows = withContext(refilterDispatcher) { shown.model.filtered(prefix).take(CodeCompletionShown.MAX_KEPT) }
                val now = completion
                // Only on the list it filtered (a newer one at the same caret keeps its own rows).
                if (!isActive || now == null || now.tab != tab.id || now.caret != caret || now.model !== shown.model) return@launch
                completion = if (rows.isEmpty()) null else now.copy(shown = rows, selected = 0)
            }
        }
        if (completion == null && prefix.length < CodeWordSuggestions.MIN_PREFIX) return
        askCompletion(tab, caret, prefix, COMPLETION_DEBOUNCE_MS)
    } else if (triggers(typed)) {
        refilterJob?.cancel()
        refilterJob = null
        if (completion != null) completion = null
        askCompletion(tab, caret, prefix, COMPLETION_DEBOUNCE_MS)
    } else {
        closeCompletion()
    }
}

/** A server's own trigger characters aren't in the engine's answers; `.` (member access) is the one every catalogue language uses. */
internal fun triggers(typed: String): Boolean = typed == "."

/** Asks the server for the active tab's list at [caret] after [delayMs] (a newer ask cancels this one and its request). */
private fun CodeWorkspaceModel.askCompletion(tab: CodeTab, caret: CodePos, prefix: String, delayMs: Long) {
    completionJob?.cancel()
    val service = language ?: return
    val id = tab.id
    val buffer = tab.buffer
    val revision = tab.revision
    completionJob = scope.launch {
        if (delayMs > 0) delay(delayMs)
        val answer = service.request(buffer, revision, caret, CodeLspKind.Completion)
        if (!isActive) return@launch
        // Read, ranked and filtered off the main thread (an answer can be 2 MiB and 2,000 items).
        val built = if (answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision) {
            withContext(Dispatchers.Default) {
                CodeCompletionList.of(answer.json)?.let { list ->
                    val model = CodeCompletionModel().update(list.items, revision, prefix).prepared()
                    Triple(model, model.filtered(prefix).take(CodeCompletionShown.MAX_KEPT), list.incomplete)
                }
            }
        } else null
        if (!isActive) return@launch
        showCompletion(built, id, buffer, revision, caret)
    }
}

/** An answer shows only for the tab, revision and caret it was asked for: an older one never replaces a newer list. */
private fun CodeWorkspaceModel.showCompletion(built: Triple<CodeCompletionModel, List<CodeCompletionItem>, Boolean>?, id: Long, buffer: Long,
                                              revision: Long, caret: CodePos) {
    val now = active ?: return
    if (now.id != id || now.revision != revision || liveCaret(now) != caret) return
    // The list is replaced: a refilter of the one before never lands.
    refilterJob?.cancel()
    refilterJob = null
    if (built == null) {
        if (completion != null) completion = null
        return
    }
    val (model, rows, incomplete) = built
    completion = if (rows.isEmpty()) null else CodeCompletionShown(id, buffer, model, caret, rows, 0, incomplete)
}

/** The list is asked again for the active tab as it is now (after a dropped accept). */
private fun CodeWorkspaceModel.askCompletionAgain() {
    if (!serverRunning) return
    val tab = active ?: return
    val caret = liveCaret(tab) ?: return
    val prefix = prefixAt(tab, caret) ?: return
    askCompletion(tab, caret, prefix, 0)
}

/**
 * Return or Tab while a list shows: the selected row goes in. False when no list shows, or the one showing was not made
 * for the tab's revision and caret now (it closes): the key then does what it always does.
 */
fun CodeWorkspaceModel.acceptSelected(): Boolean {
    val tab = active
    completion?.let { shown ->
        if (tab == null || tab.id != shown.tab || tab.revision != shown.model.requestedAt || liveCaret(tab) != shown.caret) {
            closeCompletion()
            return false
        }
        acceptCompletion(shown.selected)
        return true
    }
    words?.let { shown ->
        val word = shown.words.getOrNull(shown.selected) ?: return false
        if (tab == null || tab.id != shown.tab || tab.revision != shown.revision || liveCaret(tab) != shown.end) {
            dismissWords()
            return false
        }
        acceptWord(word)
        return true
    }
    return false
}

/**
 * Accepts the server list's row [index]: resolved first when the item has a handle (an evicted handle asks for the list
 * again), then applied as one SE_EDIT at the list's revision, at the list's caret; a moved buffer or caret applies
 * nothing.
 */
fun CodeWorkspaceModel.acceptCompletion(index: Int) {
    val shown = completion
    val tab = active
    if (shown == null || index !in shown.shown.indices || tab == null || tab.id != shown.tab) return closeCompletion()
    val item = shown.shown[index]
    closeCompletion()
    val bound = CodePendingAccept(shown.tab, shown.model.requestedAt, shown.caret)
    if (bound.revision != tab.revision || liveCaret(tab) != bound.caret) return askCompletionAgain()
    val handle = item.resolve
    val service = language
    if (handle == null || service == null) return apply(item, bound)
    pendingAccept = bound
    completionJob = scope.launch {
        val answer = service.request(shown.buffer, bound.revision, bound.caret, CodeLspKind.CompletionResolve(handle))
        // Cancelled (a caret move, an edit, another tab, a dismissal), or another accept since: nothing.
        if (!isActive || pendingAccept != bound) return@launch
        pendingAccept = null
        when {
            answer is CodeLspAnswer.Result && !answer.stale && answer.revision == bound.revision -> {
                val resolved = withContext(Dispatchers.Default) { CodeCompletionItem.of(answer.json) }
                if (!isActive) return@launch
                apply(resolved ?: item, bound)
            }
            // A moved buffer, or a handle the engine no longer has (evicted): the list again.
            answer is CodeLspAnswer.Result || answer is CodeLspAnswer.NotCurrent || answer == CodeLspAnswer.Refused("badRequest") ->
                askCompletionAgain()
            // The server doesn't resolve items, or didn't in time: the item as it was listed, where it was listed.
            else -> apply(item, bound)
        }
    }
}

/**
 * Applies [item] as one SE_EDIT (its auto-import edits with it: one undo step) through the engine, only in the bound tab,
 * at the bound revision and caret, through the range the engine gave; else nothing and the list is asked again.
 */
private fun CodeWorkspaceModel.apply(item: CodeCompletionItem, bound: CodePendingAccept) {
    pendingAccept = null
    val session = session ?: return
    val index = activeIndex ?: return
    if (closed) return
    val tab = tabs[index]
    if (tab.id != bound.tab || !editable(tab)) return
    val cache = caches[tab.id] ?: return
    // Only where the list was made: the same tab, the same caret (a caret anywhere else drops the accept).
    if (liveCaret(tab) != bound.caret) return
    val caret = bound.caret
    val edits = CodeCompletionModel.edits(item, caret, tab.revision, bound.revision, cache.wholeText(caret.line)) ?: return askCompletionAgain()
    editor.discardComposing()
    val result = try {
        session.edit(tab.buffer, tab.revision, edits, CodeOrigin.USER)
    } catch (_: Exception) {
        // The buffer moved under it (or the engine refused): nothing changed.
        return askCompletionAgain()
    }
    val selection = CodeCompletionModel.selection(item, edits) ?: result.selections.firstOrNull() ?: CodeSel.caret(caret)
    val changed = result.changed
    if (changed != null) cache.apply(changed) else runCatching { session.info(tab.buffer) }.getOrNull()?.let { cache.reset(it.lineCount) }
    update(index) {
        it.copy(revision = result.revision, selections = listOf(selection), dirty = true, preview = false,
            notice = if (it.notice == CodeNotice.SaveFailed) null else it.notice)
    }
    if (changed == null) editor.documentChanged()
    editor.engineChanged(listOf(selection), changed)
    autosave.touched()
    senko?.refreshContextLine()
    if (diagnostics.all.isNotEmpty()) refreshDiagnosticsSoon()
}

/** ↑ / ↓ in the list. */
fun CodeWorkspaceModel.moveSelection(step: Int) {
    completion?.let { shown ->
        completion = shown.copy(selected = (shown.selected + step).coerceIn(0, shown.shown.size - 1))
        return
    }
    words?.let { shown -> words = shown.copy(selected = (shown.selected + step).coerceIn(0, shown.words.size - 1)) }
}

/** Esc: the list, the signature banner and the hover card close. True when one was showing. */
fun CodeWorkspaceModel.dismissPopups(): Boolean {
    val any = popupShowing || signature != null || hover != null
    closeCompletion()
    dismissWords()
    signatureJob?.cancel()
    signatureJob = null
    if (signature != null) signature = null
    closeHover()
    return any
}

/** A caret move the typing command didn't make (a tap, an arrow, the IME): what shows at the old caret goes. */
internal fun CodeWorkspaceModel.intelligenceCaretMoved(selections: List<CodeSel>) {
    val single = selections.singleOrNull()?.takeIf { it.isCaret }?.head
    pendingAccept?.let { if (single != it.caret) cancelPendingAccept() }
    completion?.let { if (single != it.caret) closeCompletion() }
    signature?.let { shown -> if (single == null || single.line != shown.line) { signatureJob?.cancel(); signature = null } }
    hover?.let { shown -> if (!shown.pointer && single != shown.pos) closeHover() }
}

// Signature help

/**
 * `(` and `,` ask for signature help (a running server only); `)` hides it, as do Esc, another tab and the caret leaving
 * the call's line. Shown only for the tab and revision it was asked for.
 */
private fun CodeWorkspaceModel.signatureAfter(command: CodeEditorCommand) {
    val typed = when (command) {
        is CodeCommand.Insert -> command.text
        is CodeCommand.InsertPair -> command.open
        else -> null
    }
    if (typed?.contains(")") == true || !serverRunning) {
        signatureJob?.cancel()
        signatureJob = null
        if (signature != null) signature = null
        return
    }
    val tab = active ?: return
    val caret = editor.selections.firstOrNull()?.head ?: return
    signature?.let { shown -> if (shown.tab != tab.id || shown.line != caret.line) signature = null }
    if (typed == null || !(typed.contains("(") || typed.contains(","))) return
    val service = language ?: return
    signatureJob?.cancel()
    val id = tab.id
    val buffer = tab.buffer
    val revision = tab.revision
    signatureJob = scope.launch {
        val answer = service.request(buffer, revision, caret, CodeLspKind.SignatureHelp)
        val now = active
        if (!isActive || now == null || now.id != id || now.revision != revision) return@launch
        val help = if (answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision) {
            withContext(Dispatchers.Default) { CodeSignatureHelp.of(answer.json) }
        } else null
        if (!isActive || active?.revision != revision) return@launch
        signature = if (help?.shown != null) CodeSignatureShown(id, revision, caret.line, help, caret.col) else null
    }
}

// Hover

private fun CodeWorkspaceModel.closeHover() {
    hoverJob?.cancel()
    hoverJob = null
    if (hover != null) hover = null
}

/**
 * The keyboard bar's Info key ([pos] null: at the caret) or a pointer resting on the text ([pointer]): the card with a
 * running server's answer there, if any, and the diagnostics there.
 */
fun CodeWorkspaceModel.showHover(pos: CodePos? = null, pointer: Boolean = false) {
    val tab = active ?: return
    if (tab.kind == CodeFileKind.BINARY || tab.buffer == 0L) return
    val at = pos ?: editor.selections.firstOrNull()?.head ?: return
    // A pointer resting on the text while the person types never closes their list.
    if (pointer && popupShowing) return
    // A resting pointer with nothing to say (no server, no diagnostic there) shows nothing; the Info key still answers.
    if (pointer && !serverRunning && diagnostics.at(tab.path, at).isEmpty()) return
    closeCompletion()
    dismissWords()
    val running = serverRunning
    hoverJob?.cancel()
    hoverJob = null
    hover = CodeHoverShown(tab.id, tab.revision, at, diagnostics = diagnostics.at(tab.path, at), loading = running, pointer = pointer)
    val service = language
    if (!running || service == null) return
    val id = tab.id
    val buffer = tab.buffer
    val revision = tab.revision
    hoverJob = scope.launch {
        val answer = service.request(buffer, revision, at, CodeLspKind.Hover)
        // Read and made plain once, off the main thread (64 KiB of text takes a while to escape).
        val read = if (answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision) {
            withContext(Dispatchers.Default) { CodeHover.of(answer.json)?.let { it to CodeHoverShown.rows(it) } }
        } else null
        val shown = hover
        if (!isActive || shown == null || shown.tab != id || shown.pos != at || shown.revision != revision || active?.revision != revision) return@launch
        hover = shown.copy(hover = read?.first, rows = read?.second ?: emptyList(), loading = false)
    }
}

/** The Info card's Close, and the card going when its tab changes. */
fun CodeWorkspaceModel.dismissHover() = closeHover()

/** The pointer moved on: a card it showed goes. */
fun CodeWorkspaceModel.pointerMoved(pos: CodePos?) {
    val shown = hover ?: return
    if (!shown.pointer || shown.pos == pos) return
    closeHover()
}

// Diagnostics

/**
 * The diagnostics changed (an event, a server started or stopped): read them again, off the main thread. One read at a
 * time (final fix wave, ruling 2): while one runs, another ask only marks that one more read follows it (after
 * [DIAGNOSTICS_DEBOUNCE_MS]), so a server that keeps publishing never piles whole-project reads up, and every read that
 * starts lands (none is cancelled once started). With no server running they are simply absent at once; nothing is
 * asked. The lightbulb follows when a read lands (it asks again only if the caret line's diagnostics changed: its key
 * says so). iOS twin: CodeIntelligence.swift `refreshDiagnostics`.
 */
fun CodeWorkspaceModel.refreshDiagnostics() {
    diagnosticsJob?.cancel()
    diagnosticsJob = null
    diagnostics.openPaths = tabs.map { it.path }
    val service = language
    if (closed || service == null || !service.anyRunning) {
        // A read still running lands on nothing.
        diagnosticsGeneration += 1
        diagnosticsAgain = false
        diagnostics.set(null)
        showDiagnosticMarks()
        // No server runs: the lightbulb goes at once.
        return lightbulbSoon()
    }
    // The active file's server stopped while another runs: its bulb goes now, not when the read lands.
    if (!serverRunning) clearLightbulb()
    if (diagnosticsReading) {
        diagnosticsAgain = true
        return
    }
    diagnosticsReading = true
    val generation = diagnosticsGeneration
    scope.launch {
        val answer = try {
            service.diagnostics()
        } finally {
            diagnosticsReading = false
        }
        if (closed) return@launch
        if (generation == diagnosticsGeneration) {
            diagnostics.set(answer)
            showDiagnosticMarks()
            lightbulbSoon()
        }
        if (diagnosticsAgain) {
            diagnosticsAgain = false
            refreshDiagnosticsSoon()
        }
    }
}

/** After an edit to a file with diagnostics: read them again shortly (the engine has moved them with the text). */
internal fun CodeWorkspaceModel.refreshDiagnosticsSoon() {
    diagnosticsJob?.cancel()
    diagnosticsJob = scope.launch {
        delay(DIAGNOSTICS_DEBOUNCE_MS)
        diagnosticsJob = null
        refreshDiagnostics()
    }
}

/** The active tab's underlines and gutter dots (the open paths follow the tabs). */
fun CodeWorkspaceModel.showDiagnosticMarks() {
    val paths = tabs.map { it.path }
    if (diagnostics.openPaths != paths) diagnostics.openPaths = paths
    val tab = active
    val marks = if (tab != null && editor.cache != null && editor.cache === caches[tab.id]) diagnostics.marks(tab.path) else emptyList()
    editor.diagnosticMarks = marks
}

/** Problems: the editor at [diagnostic], its file opened if needed. */
suspend fun CodeWorkspaceModel.jumpTo(diagnostic: CodeDiagnostic) {
    if (active?.path != diagnostic.path) open(diagnostic.path)
    if (active?.path != diagnostic.path) return
    jump(diagnostic.start)
}
