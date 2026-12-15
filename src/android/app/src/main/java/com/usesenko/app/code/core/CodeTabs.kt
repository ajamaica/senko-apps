package com.usesenko.app.code.core

import com.usesenko.app.code.ui.CodeNotice

/**
 * One open file in a workspace. A [preview] tab (opened by a tap in the tree or by quick open) is replaced by the next
 * preview; editing it or tapping it twice pins it ([preview] false).
 */
data class CodeTab(
    val id: Long,
    val path: String,
    val preview: Boolean = false,
    val buffer: Long = 0,
    val revision: Long = 0,
    val kind: CodeFileKind = CodeFileKind.TEXT,
    val language: String = "plain",
    val dirty: Boolean = false,
    val selections: List<CodeSel> = listOf(CodeSel.caret(CodePos(0, 0))),
    val scrollLine: Int = 0,
    val notice: CodeNotice? = null,
    /** When the tab was last opened or shown ([CodeTabs]' own clock); the tab limit closes the least recent. */
    val lastUsed: Long = 0,
) {
    val name: String get() = path.substringAfterLast('/')
    /** The folder SE_RESCAN watches for it ("" is the project root). */
    val folder: String get() = path.substringBeforeLast('/', "")
}

/** Whether project-relative [path] is [folder] or inside it. */
fun codePathIsWithin(path: String, folder: String): Boolean =
    folder.isEmpty() || path == folder || path.startsWith("$folder/")

/**
 * The tabs of one workspace, in the order they opened, and the active one. Pure bookkeeping: the workspace model opens
 * and closes the engine buffers of the tabs that come and go here. Mutable; the model edits a [copy] and publishes it
 * as Compose state. iOS twin: Code/Core/CodeTabs.swift.
 */
class CodeTabs private constructor(
    private val tabs: MutableList<CodeTab>,
    /** Setting it directly doesn't count as a use; [activate] does. */
    var active: Long?,
    private var nextId: Long,
    private var clock: Long,
) {
    constructor() : this(mutableListOf(), null, 1, 0)

    val open: List<CodeTab> get() = tabs.toList()

    fun copy() = CodeTabs(tabs.toMutableList(), active, nextId, clock)

    operator fun get(index: Int): CodeTab = tabs[index]

    /** Replaces the tab at [index]; its id stays the same. */
    operator fun set(index: Int, tab: CodeTab) {
        require(tab.id == tabs[index].id) { "a tab keeps its id" }
        tabs[index] = tab
    }

    fun indexOf(id: Long): Int? = tabs.indexOfFirst { it.id == id }.takeIf { it >= 0 }

    /**
     * Opens [path] and makes it active, or activates the tab it already has (opened as a pin, it pins that tab). A
     * preview replaces the clean preview tab in its place. Past [LIMIT], the least recently used clean tab other than
     * the active one closes, kept or preview; a tab with unsaved edits never does. When every other tab has unsaved
     * edits, nothing opens, nothing changes, and the answer is null.
     */
    fun open(path: String, preview: Boolean): Long? {
        tabs.indexOfFirst { it.path == path }.takeIf { it >= 0 }?.let { index ->
            if (!preview) tabs[index] = tabs[index].copy(preview = false)
            activate(tabs[index].id)
            return tabs[index].id
        }
        val previewIndex = if (preview) tabs.indexOfFirst { it.preview }.takeIf { it >= 0 } else null
        if (previewIndex != null && !tabs[previewIndex].dirty) {
            val tab = CodeTab(id = nextId++, path = path, preview = true, lastUsed = ++clock)
            tabs[previewIndex] = tab
            active = tab.id
            return tab.id
        }
        // The limit first, so a refused open changes nothing.
        var closing: Long? = null
        if (tabs.size >= LIMIT) {
            // Recovered edits waiting for an answer are kept open like unsaved ones.
            closing = tabs.filter { !it.dirty && it.notice != CodeNotice.Recovered && it.id != active }.minByOrNull { it.lastUsed }?.id ?: return null
        }
        // A dirty preview isn't replaced: it is kept.
        if (previewIndex != null) tabs[previewIndex] = tabs[previewIndex].copy(preview = false)
        closing?.let { id -> tabs.removeAll { it.id == id } }
        val tab = CodeTab(id = nextId++, path = path, preview = preview, lastUsed = ++clock)
        tabs += tab
        active = tab.id
        return tab.id
    }

    /** Shows the tab (a use, for the tab limit). */
    fun activate(id: Long) {
        val index = indexOf(id) ?: return
        tabs[index] = tabs[index].copy(lastUsed = ++clock)
        active = id
    }

    /**
     * Restoring: the tabs take their saved recency (a tab without one keeps the use its open counted), and the clock moves
     * past it, so the next use is the newest.
     */
    fun restoreUse(saved: Map<String, Long>) {
        for (index in tabs.indices) {
            val used = saved[tabs[index].path] ?: continue
            if (used > 0) tabs[index] = tabs[index].copy(lastUsed = used)
        }
        clock = maxOf(clock, tabs.maxOfOrNull { it.lastUsed } ?: 0)
    }

    /** Keeps the tab open when the next preview opens. */
    fun pin(id: Long) {
        val index = indexOf(id) ?: return
        tabs[index] = tabs[index].copy(preview = false)
    }

    /** Closes the tab; the active tab after it (the closed one's right neighbour, else its left). */
    fun close(id: Long): Long? {
        val index = indexOf(id) ?: return active
        tabs.removeAt(index)
        if (active == id) active = (tabs.getOrNull(index) ?: tabs.lastOrNull())?.id
        return active
    }

    /** A file or folder moved from [from] to [to]: the tabs at or under it follow. */
    fun renamed(from: String, to: String) {
        for (index in tabs.indices) {
            val path = tabs[index].path
            if (codePathIsWithin(path, from)) tabs[index] = tabs[index].copy(path = to + path.substring(from.length))
        }
    }

    /**
     * [path] was deleted outside the app (a rescan found it gone): clean tabs at or under it close; a tab with unsaved
     * edits stays open as unsaved, with [CodeNotice.DeletedOnDisk], so saving it writes the file again.
     */
    fun deleted(path: String) {
        for (tab in tabs.toList()) {
            if (!codePathIsWithin(tab.path, path)) continue
            // Recovered edits stay offered: Keep mine writes the file again.
            if (tab.notice == CodeNotice.Recovered) continue
            if (tab.dirty) {
                indexOf(tab.id)?.let { tabs[it] = tabs[it].copy(notice = CodeNotice.DeletedOnDisk, preview = false) }
            } else {
                close(tab.id)
            }
        }
    }

    override fun equals(other: Any?): Boolean = other is CodeTabs && other.tabs == tabs && other.active == active

    override fun hashCode(): Int = tabs.hashCode() * 31 + active.hashCode()

    companion object {
        /** At most this many tabs are open. */
        const val LIMIT = 20
    }
}
