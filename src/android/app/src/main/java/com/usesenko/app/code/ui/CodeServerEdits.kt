package com.usesenko.app.code.ui

import com.usesenko.app.code.core.CodeApplyAnswer
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeEditPreview
import com.usesenko.app.code.core.CodeEditRefusal
import com.usesenko.app.code.core.CodeEditRefusalException
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.refusal

// A language server's edit reaching the person's files (Phase 5 Tasks 8c and 9c): only through the engine's two steps, the
// preview (SE_LSP_PREVIEW_EDIT, every change whole) and the apply of exactly that preview by its handle (SE_LSP_APPLY),
// both off the main thread and both the person's own (a tap on Preview and on Apply; Format is the one edit applied with no
// sheet, CodeFormat.kt). The engine enforces the hard rules (project paths only, never .git, all or nothing, stale checks,
// no server command, no apply without a preview); this side shows the truth and refreshes what changed: each open buffer
// from the engine's answer (one undo step each), renamed tabs follow their files, the Files tree shows new names. Nothing
// here is reachable from Senko's tools or the model. iOS twin: Code/UI/CodeServerEdits.swift.

/** The preview of a held edit (its handle is used up). */
suspend fun CodeWorkspaceModel.previewServerEdit(handle: String): Result<CodeEditPreview> {
    val service = language
    if (closed || service == null) return Result.failure(CodeEditRefusalException(CodeEditRefusal.CLOSED))
    return service.previewEdit(handle)
}

/**
 * Applies exactly [preview] (by its handle only). On success the open buffers take the engine's answer; on
 * `applyIncomplete` every open buffer is read again (the engine put back what it could), and if the sheet that asked
 * ([command]'s; [sheetShown]) closed meanwhile, the workspace's notice says some files were left changed (final fix
 * wave, ruling 7): the apply runs on the workspace, so its outcome must not go with a sheet that is gone.
 */
suspend fun CodeWorkspaceModel.applyServerEdit(preview: CodeEditPreview, command: CodeCommandID? = null,
                                               sheetShown: () -> Boolean = { true }): Result<CodeApplyAnswer> {
    val service = language
    if (closed || service == null) return Result.failure(CodeEditRefusalException(CodeEditRefusal.CLOSED))
    editor.discardComposing()
    keepEditorState()
    val result = service.applyEdit(preview.preview)
    result.getOrNull()?.let { absorbApplied(it, preview) }
    val refusal = result.refusal
    if (refusal?.code == "applyIncomplete") {
        refreshOpenBuffers()
        refreshTree(preview)
        if (command != null && !closed && !sheetShown()) {
            intelligenceNotice = CodeIntelligenceNotice(command, refusal.message(closedPaths(refusal.paths)), offersServer = false)
        }
    }
    return result
}

/** The named files that have no open tab (a stale one's copy on the machine is what the server read). */
fun CodeWorkspaceModel.closedPaths(paths: List<String>): Set<String> = paths.filter { path -> tabs.none { it.path == path && it.buffer != 0L } }.toSet()

/** An apply went through: renamed tabs follow their files, each open buffer takes its new revision and text, the tree shows new names. */
internal fun CodeWorkspaceModel.absorbApplied(answer: CodeApplyAnswer, preview: CodeEditPreview) {
    if (closed) return
    for (file in preview.files) {
        if (file.op != CodeEditPreview.Op.RENAME) continue
        val to = file.newPath ?: continue
        editTabs { renamed(file.path, to) }
        navigation.renamed(file.path, to)
        navigationVersion += 1
    }
    for (file in answer.files) {
        val buffer = file.buffer?.takeIf { it != 0L } ?: continue
        val index = tabs.indexOfFirst { it.buffer == buffer }.takeIf { it >= 0 } ?: continue
        if (tabs[index].path != file.path) update(index) { it.copy(path = file.path) }
        refreshBuffer(index, file.revision)
    }
    refreshTree(preview)
    active?.let { editor.label = it.name }
    autosave.touched()
    senko?.refreshContextLine()
    if (diagnostics.all.isNotEmpty()) refreshDiagnosticsSoon()
    lightbulbSoon()
}

/** Every open buffer read again from the engine (after an apply that couldn't put everything back). */
internal fun CodeWorkspaceModel.refreshOpenBuffers() {
    val session = session ?: return
    if (closed) return
    for (index in tabs.indices) {
        val tab = tabs[index]
        if (tab.buffer == 0L || tab.kind == CodeFileKind.BINARY) continue
        val info = runCatching { session.info(tab.buffer) }.getOrNull() ?: continue
        refreshBuffer(index, info.revision)
    }
    senko?.refreshContextLine()
}

/** The tab at [index] shows its buffer at [revision] (the engine's; never behind what the engine has now), its lines read again. */
private fun CodeWorkspaceModel.refreshBuffer(index: Int, revision: Long) {
    val tab = tabs[index]
    if (pendingAccept?.tab == tab.id) cancelPendingAccept()
    val shown = tab.id == activeTab && !peekShown
    if (shown) {
        editor.discardComposing()
        dismissPopups()
    }
    val info = runCatching { session?.info(tab.buffer) }.getOrNull()
    update(index) {
        it.copy(revision = maxOf(revision, info?.revision ?: revision), dirty = info?.dirty ?: true, preview = false,
            language = info?.language ?: it.language, notice = if (it.notice == CodeNotice.SaveFailed) null else it.notice)
    }
    caches[tab.id]?.let { cache ->
        cache.reset(info?.lineCount ?: cache.lineCount)
        if (editor.cache === cache) editor.documentChanged()
    }
}

private fun CodeWorkspaceModel.refreshTree(preview: CodeEditPreview) {
    val folders = HashSet<String>()
    for (file in preview.files) {
        if (file.op == CodeEditPreview.Op.EDIT) continue
        folders += tree.parent(file.path)
        file.newPath?.let { folders += tree.parent(it) }
    }
    val shown = folders.filter { it.isEmpty() || tree.isExpanded(it) }
    if (shown.isNotEmpty()) tree.refresh(shown)
}
