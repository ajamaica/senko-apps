package com.usesenko.app.code.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * What the Files tree shows: the root and the expanded folders, one SE_LIST_DIR level each (ignore rules and
 * confinement are the engine's). Only expanded folders' listings are kept; collapsing a folder drops it and everything
 * under it. The workspace model lists folders through its session and saves [expanded] in the project's state. Main
 * thread only. iOS twin: Code/UI/CodeFileTreeModel.swift.
 */
class CodeFileTreeState {
    /** One visible row: an entry and how deep it sits (0 is the root's level). */
    data class Row(val entry: CodeEntry, val depth: Int, val note: Note? = null) {
        /** A quiet row in place of a folder's entries: it became a link ([LINK], engine `linkInPath`), or its path can't be used now ([INVALID], `badPath`/`escapes`: the folder itself is a link out of the project). */
        enum class Note { LINK, INVALID }
        val name: String get() = entry.path.substringAfterLast('/')
    }

    var rows by mutableStateOf(emptyList<Row>())
        private set
    /** Expanded folders (never "", the root is always shown). */
    val expanded: List<String> get() = expandedSet.toList()
    /** A row the breadcrumb asked to show; the tree scrolls to it and clears it. */
    var revealed by mutableStateOf<String?>(null)
    /** Lists one folder (the session's `listDir`); null before the project is open. */
    var list: ((String) -> List<CodeEntry>)? = null

    private val expandedSet = mutableStateListOf<String>()
    private val listings = HashMap<String, List<CodeEntry>>()
    /** Expanded folders whose listing answered `linkInPath` or an invalid path (they became a link): one quiet row says so instead of an empty folder. */
    private val links = HashMap<String, Row.Note>()

    /** Lists [folder]; a folder that is a link now lists as empty and is remembered in [links]. Null when it couldn't be listed. */
    private fun listing(folder: String): List<CodeEntry>? {
        val result = runCatching { list?.invoke(folder) }
        val failure = result.exceptionOrNull() as? CodeFailureException
        val note = when (failure?.failure) {
            CodeFailure.LinkInPath -> Row.Note.LINK
            CodeFailure.InvalidPath -> Row.Note.INVALID
            else -> null
        }
        if (note != null && folder.isNotEmpty()) {
            links[folder] = note
            return emptyList()
        }
        links -= folder
        return result.getOrNull()
    }

    /** Lists the root and the saved expanded folders that still list (a folder that's gone is forgotten). */
    fun load(saved: List<String>) {
        listings.clear()
        links.clear()
        expandedSet.clear()
        listings[""] = runCatching { list?.invoke("") }.getOrNull().orEmpty()
        for (folder in saved.sortedBy { it.count { c -> c == '/' } }) {
            if (folder.isEmpty() || listings[parent(folder)] == null) continue
            listing(folder)?.let { listings[folder] = it; expandedSet += folder }
        }
        rebuild()
    }

    fun isExpanded(folder: String) = folder in expandedSet

    fun toggle(folder: String) = if (isExpanded(folder)) collapse(folder) else { expand(folder); Unit }

    /** Lists [folder] one level and shows its entries. False when it couldn't be listed. */
    fun expand(folder: String): Boolean {
        if (folder.isEmpty()) return false
        val entries = listing(folder) ?: return false
        listings[folder] = entries
        if (folder !in expandedSet) expandedSet += folder
        rebuild()
        return true
    }

    fun collapse(folder: String) {
        for (path in expandedSet.filter { codePathIsWithin(it, folder) }) {
            expandedSet -= path
            listings.remove(path)
            links -= path
        }
        rebuild()
    }

    /** Expands every folder down to [path] (a folder or a file) and asks the tree to scroll to it. */
    fun reveal(path: String) {
        var folder = ""
        for (part in parent(path).split('/').filter { it.isNotEmpty() }) {
            folder = if (folder.isEmpty()) part else "$folder/$part"
            if (!isExpanded(folder) && !expand(folder)) break
        }
        revealed = path
    }

    /** Lists the shown folders among [folders] again ("" is the root). */
    fun refresh(folders: Collection<String>) {
        var changed = false
        for (folder in folders.toSet()) {
            if (!listings.containsKey(folder)) continue
            val entries = listing(folder)
            if (entries != null) listings[folder] = entries else collapse(folder)
            changed = true
        }
        if (changed) rebuild()
    }

    /** [from] moved to [to]: expanded folders under it follow, and both parents list again. */
    fun moved(from: String, to: String) {
        val moved = expandedSet.filter { codePathIsWithin(it, from) }
        for (path in moved) {
            expandedSet -= path
            listings.remove(path)
        }
        for (path in moved) {
            val new = to + path.substring(from.length)
            listing(new)?.let { listings[new] = it; expandedSet += new }
        }
        refresh(listOf(parent(from), parent(to)))
    }

    /** [path] was deleted: what was expanded under it is forgotten, and its parent lists again. */
    fun removed(path: String) {
        collapse(path)
        refresh(listOf(parent(path)))
    }

    fun parent(path: String) = path.substringBeforeLast('/', "")

    private companion object {
        /** The note row's key under its folder (a NUL can't be in a file name). */
        const val LINK_NOTE = "\u0000link"
    }

    private fun rebuild() {
        val out = ArrayList<Row>()
        fun walk(folder: String, depth: Int) {
            for (entry in listings[folder].orEmpty()) {
                out += Row(entry, depth)
                if (entry.dir && entry.path in expandedSet) walk(entry.path, depth + 1)
            }
            links[folder]?.let { note -> out += Row(CodeEntry("$folder/$LINK_NOTE", dir = false, ignored = false), depth, note) }
        }
        walk("", 0)
        rows = out
    }
}
