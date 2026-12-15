package com.usesenko.app.code.ui

import com.usesenko.app.code.core.CodeCommandResult
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.senko.CodePendingSuggestions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.code.core.CodeSaveResult

// Hooks through which Senko's engine calls reach the open workspace: an edit, undo or redo Senko made, its own save, and
// a file or folder it made. Without them a tab would keep an old revision, old drawn lines or a stale dirty mark. Main
// thread. Phase 3 Task 8's Undo and Accept come through the same hooks. iOS twin: the extension in
// Code/UI/CodeWorkspaceModel.swift.

/**
 * An SE_EDIT, undo or redo made outside the editor's own commands (Senko): the tab holding [buffer] takes the new
 * revision and shows the changed lines, unsaved, and autosave picks it up. The person's selections stay where they were
 * (clamped to the new text); text being composed is dropped first. No tab holds it: nothing to do.
 */
fun CodeWorkspaceModel.engineEdited(buffer: Long, result: CodeCommandResult) {
    if (closed || buffer == 0L) return
    val index = tabs.indexOfFirst { it.buffer == buffer }.takeIf { it >= 0 } ?: return
    val id = tabs[index].id
    val shown = id == activeTab
    if (shown) {
        editor.discardComposing()
        keepEditorState()
        // Senko changed the text under a list or an accept waiting for its resolve: neither may apply now.
        dismissPopups()
    }
    update(index) {
        it.copy(revision = result.revision, dirty = true, preview = false,
            notice = if (it.notice == CodeNotice.SaveFailed) null else it.notice)
    }
    caches[id]?.let { cache ->
        val changed = result.changed
        if (changed != null) cache.apply(changed)
        else runCatching { session?.info(buffer) }.getOrNull()?.let { cache.reset(it.lineCount) }
        if (shown && editor.cache === cache) editor.documentChanged()
    }
    autosave.touched()
    senko?.refreshContextLine()
    if (diagnostics.all.isNotEmpty()) refreshDiagnosticsSoon()
}

/** Senko saved [buffer] itself: the tab's dirty mark follows what the engine says is on disk. */
fun CodeWorkspaceModel.engineSaved(buffer: Long, save: CodeSaveResult) {
    if (closed || buffer == 0L) return
    val index = tabs.indexOfFirst { it.buffer == buffer }.takeIf { it >= 0 } ?: return
    update(index) {
        it.copy(dirty = if (it.revision == save.revision) save.dirty else it.dirty,
            notice = if (it.notice == CodeNotice.SaveFailed) null else it.notice)
    }
}

/** Senko made [path] (a file or a folder) through the engine: the tree shows it where it is listed. No tab opens. */
fun CodeWorkspaceModel.engineCreated(path: String) {
    if (closed) return
    val folder = tree.parent(path)
    if (folder.isEmpty() || tree.isExpanded(folder)) tree.refresh(listOf(folder))
}

/**
 * The lines Senko's waiting changes to the active file would change (0-based), outlined in the editor. The text is read
 * here (a locked engine call, quick); the matching runs off the main thread, and its answer is dropped when the file
 * moved on meanwhile (the next keystroke asks again, a moment later).
 */
fun CodeWorkspaceModel.refreshPendingOutline() {
    pendingOutlineJob?.cancel()
    val tab = active
    val senko = senko
    val session = session
    val waiting = if (tab != null && senko != null) senko.pending.pending(tab.path) else emptyList()
    if (tab == null || tab.buffer == 0L || session == null || waiting.isEmpty()) {
        editor.pendingLines = emptyList()
        return
    }
    val buffer = tab.buffer
    val revision = tab.revision
    pendingOutlineJob = scope.launch {
        delay(PENDING_OUTLINE_DEBOUNCE_MS)
        val text = runCatching { session.wholeText(buffer) }.getOrNull() ?: return@launch
        val lines = withContext(Dispatchers.Default) { waiting.flatMap { CodePendingSuggestions.lines(it, text) } }
        if (closed || active?.buffer != buffer || active?.revision != revision) return@launch
        editor.pendingLines = lines
    }
}

/** Brings the editor into view (a card's Open in Code); with [focus], it takes the keyboard too (Edit). */
fun CodeWorkspaceModel.showCode(focus: Boolean = false) {
    if (layout != CodeLayoutMode.WIDE || senkoInMiddle) phoneTab = CodePhoneTab.CODE
    if (!focus) return
    editor.focusWhenShown = true
    editor.redraw()
}

private const val PENDING_OUTLINE_DEBOUNCE_MS = 150L
