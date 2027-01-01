package com.usesenko.app.code.ui

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import com.usesenko.app.code.core.CodeChange
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandRequest
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeLineCache
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSaveResult
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeStateSaver
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.code.core.CodeTabs

// Saving, recovery copies and files changed on disk ([CodeWorkspaceModel]). iOS twin: Code/UI/CodeWorkspaceSaving.swift.

// Saving

/**
 * Autosave: every dirty text tab that isn't waiting for an answer (Reload / Keep mine, Save for a file deleted on
 * disk, recovered edits), each looked up again by id after every save (a save's rescan can close other tabs).
 * Throws when a save failed, so autosave keeps it pending: Ctrl+S, ON_STOP and Try again save it again.
 */
internal suspend fun CodeWorkspaceModel.saveDirty() {
    if (session == null) return
    var failed = false
    for (id in tabs.map { it.id }) {
        val tab = tabSet.indexOf(id)?.let { tabs[it] } ?: continue
        if (!tab.dirty || tab.kind != CodeFileKind.TEXT || tab.buffer == 0L || tab.notice == CodeNotice.DiskChanged ||
            tab.notice == CodeNotice.DeletedOnDisk || tab.notice == CodeNotice.Recovered) continue
        if (!save(id, force = false)) failed = true
    }
    if (failed) throw CodeFailureException(CodeFailure.Storage("save failed"))
}

/**
 * Saves the tab's buffer off the main thread; false when the save failed (not a file changed on disk, which asks).
 * A file deleted on disk is written again (with its folders, through the engine), forced. An edit that landed
 * during the write stays unsaved. A saved tab's recovery copy goes: its edits are on disk.
 */
internal suspend fun CodeWorkspaceModel.save(id: Long, force: Boolean): Boolean {
    val session = session ?: return true
    val tab = tabSet.indexOf(id)?.let { tabs[it] } ?: return true
    if (tab.buffer == 0L || tab.notice == CodeNotice.Recovered) return true
    val deleted = tab.notice == CodeNotice.DeletedOnDisk
    if (deleted) recreateFolders(tab.path, session)
    val buffer = tab.buffer
    val result = offMain { session.save(buffer, force || deleted) }
    val ok = applySave(id, buffer, result)
    // Our own write shows in the next rescan: take it now, and act on anything else that changed there.
    if (ok && result.isSuccess && tabSet.indexOf(id) != null) rescanFolder(tab.path, session)
    return ok
}

/**
 * A save's answer for the tab that asked: dirty only if an edit landed during the write, the notices it answers
 * cleared and the tab's recovery copy removed; a file changed on disk asks; a failure shows. The tab may have closed or
 * reloaded meanwhile: the answer is then not this tab's. False when the save failed.
 */
internal fun CodeWorkspaceModel.applySave(id: Long, buffer: Long, result: Result<CodeSaveResult>): Boolean {
    val index = tabSet.indexOf(id) ?: return true
    if (tabs[index].buffer != buffer) return true
    val path = tabs[index].path
    val saved = result.getOrElse { failure ->
        if ((failure as? CodeFailureException)?.failure == CodeFailure.DiskChanged) {
            update(index) { it.copy(notice = CodeNotice.DiskChanged) }
            return true
        }
        if ((failure as? CodeFailureException)?.failure == CodeFailure.LinkInPath) {
            // Nothing was written; the text stays in the buffer, unsaved, and the banner says why.
            update(index) { it.copy(notice = CodeNotice.LinkInPath) }
            return false
        }
        Log.w(CodeWorkspaceModel.TAG, "save failed: ${failure.javaClass.simpleName}")
        update(index) { it.copy(notice = CodeNotice.SaveFailed) }
        return false
    }
    update(index) {
        val clears = it.notice == CodeNotice.DiskChanged || it.notice == CodeNotice.DeletedOnDisk || it.notice == CodeNotice.SaveFailed ||
            it.notice == CodeNotice.LinkInPath
        // An edit made during the write is newer than what was saved: still unsaved.
        it.copy(dirty = if (it.revision == saved.revision) saved.dirty else true, notice = if (clears) null else it.notice)
    }
    recreatedForRecovery -= path
    coordinator.removeRecoveryNow(path, project)
    return true
}

/** The folders down to [path], made through the engine where they are missing (one that exists is refused: fine). */
internal fun CodeWorkspaceModel.recreateFolders(path: String, session: CodeSession) {
    var folder = ""
    for (part in path.substringBeforeLast('/', "").split('/').filter { it.isNotEmpty() }) {
        folder = if (folder.isEmpty()) part else "$folder/$part"
        runCatching { session.create(folder, dir = true) }
    }
    tree.refresh(listOf("") + tree.expanded)
}

/**
 * Keep mine: writes the buffer over the file that changed on disk. Save again on a file deleted on disk: writes it.
 * Recovered edits: puts them in the buffer, to be saved.
 */
suspend fun CodeWorkspaceModel.keepMine() {
    if (closed) return
    val tab = active ?: return
    if (tab.notice == CodeNotice.Recovered) return keepRecovered(tab.id)
    save(tab.id, force = true)
}

/** Try again on a failed save. */
suspend fun CodeWorkspaceModel.retrySave() {
    runCatching { saveNow() }
}

/** Reload: drops the buffer's edits and reads the file again, keeping the caret's line. Recovered edits: Discard. */
suspend fun CodeWorkspaceModel.reload() {
    if (closed) return
    val tab = active ?: return
    if (tab.notice == CodeNotice.Recovered) return discardRecovered(tab.id)
    coordinator.removeRecovery(tab.path, project)
    reopen(tab.id, fromDisk = false)
}

/** What [saver] writes (app data, never the project folder). */
internal fun CodeWorkspaceModel.snapshot() = CodeStateSaver.snapshot(tabs, activeIndex, phoneTab, senkoOpen, panes, tree.expanded, state.recentFiles)

/** The restore notice was read. */
fun CodeWorkspaceModel.dismissRestoreNotice() { droppedAtRestore = emptyList() }

// Recovery copies

/** A tab whose edits wait on the person (changed or deleted on disk) or whose last save failed. */
internal fun CodeWorkspaceModel.cannotSave(tab: CodeTab) =
    tab.notice == CodeNotice.DiskChanged || tab.notice == CodeNotice.DeletedOnDisk || tab.notice == CodeNotice.SaveFailed ||
        tab.notice == CodeNotice.LinkInPath

/**
 * Writes a recovery copy (SE_SAVE_COPY, off the main thread) of each tab's unsaved text into the project's recovery
 * folder in app data, never inside the project. A copy that fails leaves the earlier one in place. Paths and text
 * never reach the log.
 */
internal suspend fun CodeWorkspaceModel.writeRecoveries(list: List<CodeTab>) {
    val session = session ?: return
    for (tab in list) {
        // A recovered tab's copy holds the edits waiting for an answer: never written over.
        if (tab.notice == CodeNotice.Recovered) continue
        val file = runCatching { coordinator.recoveryFile(tab.path, project) }.getOrNull() ?: continue
        offMain { session.saveCopy(tab.buffer, file) }.onFailure { Log.w(CodeWorkspaceModel.TAG, "recovery copy failed: ${it.javaClass.simpleName}") }
    }
}

/**
 * Recovery copies left by a close that couldn't save (the app went away first): each file whose text differs opens
 * in a tab with [CodeNotice.Recovered] (Keep mine / Discard), the first one active. A copy whose edits the engine
 * still holds (the buffer opened unsaved), or whose text equals the file's, goes. A copy of a file gone from disk
 * makes the file again, empty, so its tab can offer the edits; a copy that can't be offered stays for next time,
 * and [error] says why.
 */
internal suspend fun CodeWorkspaceModel.offerRecoveries() {
    val session = session ?: return
    val copies = runCatching { coordinator.recoveries(project) }.getOrDefault(emptyMap())
    var first: Long? = null
    for ((path, file) in copies.toSortedMap()) {
        if (closed) return
        if (tabs.none { it.path == path } && !openTab(path, null, 0, activate = false, preview = false)) {
            // Gone from disk: made again (empty) through the engine, so the edits have a tab whose save writes them.
            val gone = runCatching { session.listDir(path.substringBeforeLast('/', "")) }.getOrNull()?.none { it.path == path } ?: true
            if (gone) {
                recreateFolders(path, session)
                runCatching { session.create(path, dir = false) }.onSuccess { recreatedForRecovery += path }
            }
            droppedAtRestore = droppedAtRestore - path
            val previous = error
            if (!openTab(path, null, 0, activate = true, preview = false)) {
                if (error == null) error = previous ?: CodeFailureException(CodeFailure.Storage("recovery"))
                continue
            }
        }
        droppedAtRestore = droppedAtRestore - path
        val index = tabs.indexOfFirst { it.path == path }.takeIf { it >= 0 } ?: continue
        val tab = tabs[index]
        if (tab.kind != CodeFileKind.TEXT || tab.buffer == 0L) continue
        if (tab.dirty) { coordinator.removeRecovery(path, project); continue }
        val buffer = tab.buffer
        val copy = offMain { file.readText().replace("\r\n", "\n") }.getOrNull() ?: continue
        val current = offMain { session.wholeText(buffer).replace("\r\n", "\n") }.getOrNull() ?: continue
        val now = tabSet.indexOf(tab.id) ?: continue
        if (tabs[now].buffer != buffer || tabs[now].dirty) continue
        if (copy == current) {
            coordinator.removeRecovery(path, project)
            continue
        }
        update(now) { it.copy(notice = CodeNotice.Recovered, preview = false) }
        if (first == null) first = tab.id
    }
    first?.let { activate(it) } ?: bindEditor()
}

/** Keep mine on recovered edits: the copy's text replaces the buffer's (one undo step), unsaved, so autosave writes it. */
internal suspend fun CodeWorkspaceModel.keepRecovered(id: Long) {
    val session = session ?: return
    val path = tabSet.indexOf(id)?.let { tabs[it].path } ?: return
    val file = coordinator.recoveries(project)[path]
    val text = file?.let { offMain { it.readText() }.getOrNull() }
    val index = tabSet.indexOf(id) ?: return
    if (text == null) {
        // The copy is gone: nothing to keep.
        update(index) { it.copy(notice = null) }
        if (id == activeTab) bindEditor()
        return
    }
    val tab = tabs[index]
    val cache = caches[id] ?: return
    val last = cache.lineCount - 1
    val all = listOf(CodeSel(CodePos(0, 0), CodePos(last, cache.wholeText(last).length)))
    val command = if (text.isEmpty()) CodeCommand.Named.DELETE_BACKWARD else CodeCommand.Insert(text)
    try {
        val result = session.command(CodeCommandRequest(tab.buffer, tab.revision, all, command))
        val info = session.info(tab.buffer)
        update(index) { it.copy(revision = result.revision, selections = result.selections, dirty = true, notice = null) }
        cache.reset(info.lineCount)
        if (id == activeTab) {
            bindEditor()
            editor.documentChanged()
            editor.engineChanged(result.selections, null)
        }
        autosave.touched()
    } catch (failure: Exception) {
        error = failure
    }
}

/** Discard on recovered edits: the copy goes; a file the offer made again (it was gone) goes again too. */
internal suspend fun CodeWorkspaceModel.discardRecovered(id: Long) {
    val path = tabSet.indexOf(id)?.let { tabs[it].path } ?: return
    coordinator.removeRecovery(path, project)
    val index = tabSet.indexOf(id) ?: return
    update(index) { it.copy(notice = null) }
    if (path in recreatedForRecovery) {
        recreatedForRecovery -= path
        deleteEntry(path)
    } else if (id == activeTab) bindEditor()
}

// Files on disk

/**
 * Acts on what a rescan found: changed files' tabs reload or ask, deleted files' tabs close or keep their edits
 * ([CodeTabs.deleted]), and the tree lists the changed folders again. A tab is checked again right before its
 * reload: one typed in meanwhile asks instead.
 */
internal suspend fun CodeWorkspaceModel.absorb(changes: List<CodeChange>, saved: String? = null) {
    if (changes.isEmpty()) return
    val before = tabSet
    val reload = mutableListOf<Long>()
    for (change in changes) {
        if (change.path == saved) continue
        if (change.kind == CodeChange.Kind.DELETED) {
            editTabs { deleted(change.path) }
            continue
        }
        val index = tabs.indexOfFirst { it.path == change.path }
        if (index < 0 || tabs[index].kind == CodeFileKind.BINARY || tabs[index].buffer == 0L) continue
        if (tabs[index].dirty) update(index) { it.copy(notice = CodeNotice.DiskChanged) } else reload += tabs[index].id
    }
    if (tabs.map { it.id } != before.open.map { it.id }) closeBuffers(droppedSince = before)
    tree.refresh(changes.map { tree.parent(it.path) })
    for (id in reload) reopen(id, fromDisk = true)
}

/**
 * Closes and opens the tab's buffer again (dropping unsaved edits), keeping the caret's line; the file is read off
 * the main thread. [fromDisk]: a change on disk asked for it, so a tab typed in since then isn't reloaded but asks
 * ([CodeNotice.DiskChanged]). Recovered edits keep their notice (and copy). When the file can't be opened again,
 * the tab closes and [error] says why.
 */
internal suspend fun CodeWorkspaceModel.reopen(id: Long, fromDisk: Boolean) {
    val session = session ?: return
    if (closed) return
    val index = tabSet.indexOf(id) ?: return
    val old = tabs[index]
    if (old.buffer == 0L) return
    if (fromDisk && old.dirty) {
        update(index) { it.copy(notice = CodeNotice.DiskChanged) }
        return
    }
    val isActive = id == activeTab
    if (isActive) { editor.discardComposing(); keepEditorState() }
    val kept = tabs[index]
    runCatching { session.close(kept.buffer) }
    update(index) { it.copy(buffer = 0) }
    caches.remove(id)
    if (isActive) bindEditor()
    val result = offMain { session.open(kept.path) }
    val now = tabSet.indexOf(id)
    if (closed || now == null || tabs[now].buffer != 0L) {
        result.getOrNull()?.let { info -> if (tabs.none { it.buffer == info.buffer }) runCatching { session.close(info.buffer) } }
        return
    }
    result.onSuccess { info ->
        val cache = CodeLineCache(session, info.buffer, info.lineCount)
        val line = minOf(kept.selections.firstOrNull()?.head?.line ?: 0, maxOf(1, info.lineCount) - 1)
        val col = minOf(kept.selections.firstOrNull()?.head?.col ?: 0, cache.line(line)?.text?.length ?: 0)
        val recovered = kept.notice == CodeNotice.Recovered
        update(now) {
            it.copy(buffer = info.buffer, revision = info.revision, kind = info.kind, dirty = info.dirty,
                notice = if (recovered) CodeNotice.Recovered else notice(info), selections = listOf(CodeSel.caret(CodePos(line, col))))
        }
        if (info.kind == CodeFileKind.BINARY) caches.remove(id) else caches[id] = cache
        if (id == activeTab) bindEditor()
    }.onFailure { failure ->
        // The old buffer is closed: the tab can't stay on it.
        val before = tabSet
        editTabs { close(id) }
        closeBuffers(droppedSince = before)
        error = failure
    }
}
