package com.usesenko.app.code.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeEntry
import com.usesenko.app.code.core.CodeFileHit
import com.usesenko.app.code.core.codePathIsWithin

// Project files, quick open and search results ([CodeWorkspaceModel]). iOS twin: Code/UI/CodeWorkspaceFiles.swift.

// Project files

/** Whether deleting [path] drops unsaved edits (the confirmation says so first). */
fun CodeWorkspaceModel.hasUnsavedTabs(under: String): Boolean = tabs.any { it.dirty && codePathIsWithin(it.path, under) }

/**
 * Creates an empty file or folder [name] in [folder] ("" is the root) through the engine. A new file opens in a tab.
 * False when the engine refused ([error] says why).
 */
fun CodeWorkspaceModel.createEntry(name: String, folder: String, dir: Boolean): Boolean {
    if (closed) return false
    val session = session ?: return false
    val path = join(folder, name)
    if (!isEntryName(name)) { error = CodeFailureException(CodeFailure.InvalidName); return false }
    try {
        session.create(path, dir)
    } catch (failure: Exception) {
        error = failure
        return false
    }
    if (folder.isEmpty() || tree.isExpanded(folder)) tree.refresh(listOf(folder)) else tree.expand(folder)
    if (!dir) openLater(path, preview = true)
    return true
}

/** Renames [path] to [name] in the same folder. */
fun CodeWorkspaceModel.renameEntry(path: String, name: String): Boolean {
    if (!isEntryName(name)) { error = CodeFailureException(CodeFailure.InvalidName); return false }
    return move(path, join(tree.parent(path), name))
}

/** Moves [path] into [folder] ("" is the root), keeping its name. */
fun CodeWorkspaceModel.moveEntry(path: String, folder: String): Boolean = move(path, join(folder, path.substringAfterLast('/')))

/**
 * Renames or moves through the engine; open tabs (and their language), expanded folders and recents follow, and the
 * tree shows it. A file being saved is refused ([CodeFailure.Busy]).
 */
internal fun CodeWorkspaceModel.move(from: String, to: String): Boolean {
    if (closed) return false
    val session = session ?: return false
    if (from == to) return false
    try {
        session.rename(from, to)
    } catch (failure: Exception) {
        error = failure
        return false
    }
    editTabs { renamed(from, to) }
    // Back and forward follow the file.
    navigation.renamed(from, to)
    // Recovered edits follow the file, so Keep mine applies there and nothing comes back at the old path.
    coordinator.moveRecoveriesNow(from, to, project)
    // A renamed buffer takes the language of its new name.
    for (index in tabs.indices) {
        val tab = tabs[index]
        if (tab.buffer == 0L || !codePathIsWithin(tab.path, to)) continue
        runCatching { session.info(tab.buffer) }.getOrNull()?.let { info -> update(index) { it.copy(language = info.language) } }
    }
    // TalkBack names the active tab's file by its new name at once, not at the next bind.
    active?.let { editor.label = it.name }
    tree.moved(from, to)
    tree.reveal(to)
    state = state.copy(recentFiles = state.recentFiles.map { if (codePathIsWithin(it, from)) to + it.substring(from.length) else it })
    return true
}

/**
 * Moves [path] to the project's trash (the engine, off the main thread: a trash on another file system is a copy).
 * Its tabs close, unsaved edits included (the screen asked first), as the engine closes their buffers, and its recovery
 * copies go. A file being saved is refused ([CodeFailure.Busy]).
 */
suspend fun CodeWorkspaceModel.deleteEntry(path: String): Boolean {
    if (closed) return false
    if (session == null) return false
    return try {
        deleteEntryOrThrow(path)
        true
    } catch (failure: Exception) {
        error = failure
        false
    }
}

/** [deleteEntry] that throws the engine's refusal instead of showing it (Senko's `file_delete` answers the model). */
suspend fun CodeWorkspaceModel.deleteEntryOrThrow(path: String) {
    if (closed) throw CodeFailureException(CodeFailure.NotOpen)
    val session = session ?: throw CodeFailureException(CodeFailure.NotOpen)
    activeIndex?.let { if (codePathIsWithin(tabs[it].path, path)) editor.discardComposing() }
    val closedBuffers = offMain { session.delete(path) }.getOrThrow()
    if (closed) return
    coordinator.removeRecoveriesNow(path, project)
    recreatedForRecovery.removeAll { codePathIsWithin(it, path) }
    val before = tabSet
    editTabs { open.filter { it.buffer in closedBuffers || codePathIsWithin(it.path, path) }.forEach { close(it.id) } }
    val open = tabs.map { it.id }.toSet()
    for (tab in before.open) {
        if (tab.id in open) continue
        caches.remove(tab.id)
        // The engine closed the buffers under the deleted path; anything else is closed here.
        if (tab.buffer !in closedBuffers) runCatching { session.close(tab.buffer) }
    }
    if (before.active != tabSet.active) bindEditor()
    tree.removed(path)
    state = state.copy(recentFiles = state.recentFiles.filterNot { codePathIsWithin(it, path) })
}

/** Folders under [folder] (one level), for the Move picker. */
fun CodeWorkspaceModel.folders(folder: String): List<CodeEntry> = runCatching { session?.listDir(folder) }.getOrNull().orEmpty().filter { it.dir }

// Quick open

/**
 * Files matching [query] (the engine's SE_FIND_FILES, off the main thread). With an empty query, recently opened
 * files come first. Null when a newer query was asked meanwhile: only the latest answer is shown.
 */
suspend fun CodeWorkspaceModel.quickOpen(query: String): List<CodeFileHit>? {
    val generation = ++findGeneration
    val found = try {
        coordinator.findFiles(query, project)
    } catch (failure: CodeFailureException) {
        emptyList()
    } catch (failure: CodeNative.BridgeException) {
        emptyList()
    }
    if (generation != findGeneration) return null
    if (query.isNotBlank()) return found
    val recent = state.recentFiles.toSet()
    return (state.recentFiles.map { CodeFileHit(it, 0, emptyList()) } + found.filter { it.path !in recent })
        .take(CodeCoordinator.QUICK_OPEN_LIMIT)
}

// Search (CodeSearchModel, CodeFindModel)

/** A search result: [path] in a preview tab with [selection] shown in the editor. */
suspend fun CodeWorkspaceModel.show(path: String, selection: CodeSel) {
    open(path, preview = true)
    val index = activeIndex ?: return
    if (tabs[index].path != path) return
    update(index) { it.copy(selections = listOf(selection), scrollLine = maxOf(0, selection.head.line - 5)) }
    if (editor.cache === caches[tabs[index].id]) editor.engineChanged(listOf(selection), null)
}
