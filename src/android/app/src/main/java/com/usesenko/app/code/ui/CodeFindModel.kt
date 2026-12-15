package com.usesenko.app.code.ui

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeFindMatch
import com.usesenko.app.code.core.CodeQuery
import com.usesenko.app.code.core.CodeSearchError
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.code.core.CodeSession
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * In-file find and replace (Ctrl+F, Ctrl+Alt+F, the bar's Find key): SE_FIND on the active tab's live buffer, saved or
 * not, 150 ms after the last change to the query or an option; every match is highlighted in the editor, ↑/↓ (Enter,
 * Shift+Enter) select them in turn. Replace changes the current match through SE_COMMAND (one undo step); Replace all
 * goes through SE_REPLACE_ALL on the open file (one undo step). With Regex on, `$1` and `${name}` expand per match, as
 * the engine does. Main thread. iOS twin: Code/UI/CodeFindBar.swift.
 */
@Stable
class CodeFindModel(private val workspace: CodeWorkspaceModel) {
    var isOpen by mutableStateOf(false)
        private set
    /** The replace row shows (Ctrl+Alt+F, or its toggle). */
    var showsReplace by mutableStateOf(false)
    private var queryState by mutableStateOf("")
    var query: String
        get() = queryState
        set(value) { if (value != queryState) { queryState = value; changed() } }
    private var replacementState by mutableStateOf("")
    var replacement: String
        get() = replacementState
        set(value) { if (value != replacementState) { replacementState = value; if (showsReplace && regex) changed() } }
    private var caseState by mutableStateOf(false)
    var caseSensitive: Boolean
        get() = caseState
        set(value) { if (value != caseState) { caseState = value; changed() } }
    private var wordState by mutableStateOf(false)
    var wholeWord: Boolean
        get() = wordState
        set(value) { if (value != wordState) { wordState = value; changed() } }
    private var regexState by mutableStateOf(false)
    var regex: Boolean
        get() = regexState
        set(value) { if (value != regexState) { regexState = value; changed() } }
    var matches by mutableStateOf(emptyList<CodeFindMatch>())
        private set
    var current by mutableStateOf<Int?>(null)
        private set
    var truncated by mutableStateOf(false)
        private set
    /** A pattern the engine refused: shown under the field. */
    var error by mutableStateOf<CodeSearchError?>(null)
        private set
    /** Bumped to put the keys in the query field. */
    var focusRequest by mutableIntStateOf(0)
        private set

    private var debounce: Job? = null
    /** Bumped by every [refresh]: an older one's answer is dropped. */
    private var finds = 0
    /** The buffer and revision the matches were found in. */
    private var foundAt: Pair<Long, Long>? = null
    private val editor get() = workspace.editor

    val canReplace: Boolean get() = workspace.active?.let { workspace.editable(it) } == true && matches.isNotEmpty()

    /** Shows the bar (with the replace row for Ctrl+Alt+F) and puts the keys in its field. A one-line selection becomes the query. */
    fun open(replace: Boolean) {
        if (replace) showsReplace = true
        val primary = editor.selections.first()
        if (!primary.isCaret && primary.start.line == primary.end.line) {
            editor.text(primary.start, primary.end, limit = 1_000)?.takeIf { it.isNotEmpty() }?.let { queryState = it }
        }
        isOpen = true
        focusRequest += 1
        refreshLater()
    }

    /** Escape, ✕: the highlights go and the editor gets the keys back. */
    fun close() {
        debounce?.cancel()
        isOpen = false
        matches = emptyList()
        current = null
        error = null
        show()
        editor.requestFocus()
    }

    /** The query or an option changed: find again a moment later and show the current match. */
    private fun changed(reveal: Boolean = true) {
        if (!isOpen) return
        debounce?.cancel()
        debounce = workspace.scope.launch {
            delay(150)
            debounce = null
            refresh(reveal)
        }
    }

    /** The buffer changed (typing, undo, another tab): the matches follow it, the selection stays. */
    fun bufferChanged() = changed(reveal = false)

    /** [refresh] on the workspace's scope (an option toggled). */
    fun refreshLater() {
        workspace.scope.launch { refresh() }
    }

    /** Runs [action] (a replace) on the workspace's scope. */
    fun launch(action: suspend CodeFindModel.() -> Unit) {
        workspace.scope.launch { action() }
    }

    /**
     * Runs SE_FIND now, off the main thread, and keeps the current match at or after the caret; [reveal] selects it and
     * scrolls to it. An answer for a revision the buffer has left (typing meanwhile) is asked for again, at most
     * [STALE_TRIES] times; after that no matches are kept, so nothing replaces at old ranges.
     */
    suspend fun refresh(reveal: Boolean = false) {
        debounce?.cancel()
        debounce = null
        foundAt = null
        val session = workspace.session
        var tab = workspace.active
        if (!isOpen || query.isEmpty() || session == null || tab == null || tab.kind == CodeFileKind.BINARY) {
            matches = emptyList()
            current = null
            error = null
            show()
            return
        }
        val request = CodeQuery(query, regex = regex, caseSensitive = caseSensitive, wholeWord = wholeWord)
        val with = if (showsReplace) replacement else null
        val generation = ++finds
        var outcome: Result<CodeSession.FindAnswer>? = null
        for (attempt in 1..STALE_TRIES) {
            val buffer = tab!!.buffer
            val answer = withContext(Dispatchers.IO) { runCatching { session.find(buffer, request, with) } }
            if (generation != finds) return
            tab = workspace.active
            if (tab == null || tab.buffer != buffer) { outcome = null; break }
            if (answer.isFailure || answer.getOrNull()?.revision == tab.revision) { outcome = answer; break }
        }
        val found = outcome?.getOrNull()
        when {
            found != null && tab != null -> {
                matches = found.matches
                foundAt = tab.buffer to tab.revision
                truncated = found.truncated
                error = null
            }
            outcome?.isFailure == true -> {
                matches = emptyList()
                truncated = false
                error = CodeSearchModel.errorOf(outcome.exceptionOrNull()!!)
            }
            else -> {
                matches = emptyList()
                truncated = false
            }
        }
        val caret = editor.selections.first().start
        current = if (matches.isEmpty()) null else matches.indexOfFirst { it.start >= caret }.takeIf { it >= 0 } ?: 0
        show()
        if (reveal) current?.let { editor.showFindMatch(matches[it]) }
    }

    fun next() = step(1)

    fun previous() = step(-1)

    private fun step(by: Int) {
        if (matches.isEmpty()) return
        val index = ((current ?: -by) + by + matches.size) % matches.size
        current = index
        show()
        editor.showFindMatch(matches[index])
    }

    private fun show() {
        editor.findMatches = if (isOpen) matches else emptyList()
        editor.findCurrent = if (isOpen) current else null
    }

    /**
     * A change still waiting for its refresh (the replacement or query just typed), or a buffer that moved on since the
     * matches were found: find again first, so a replace never uses old ranges or an old expansion.
     */
    private suspend fun refreshIfStale() {
        val tab = workspace.active ?: return
        if (debounce != null || foundAt != (tab.buffer to tab.revision)) refresh()
    }

    /** Whether the matches are the active buffer's at its revision now. */
    private val matchesAreCurrent: Boolean get() = workspace.active?.let { foundAt == (it.buffer to it.revision) } ?: false

    /** Replaces the current match (one undo step), then the next match is current. */
    suspend fun replaceOne() {
        refreshIfStale()
        if (!matchesAreCurrent) return
        val index = current ?: return
        if (!canReplace) return
        val match = matches[index]
        val text = if (regex) match.replacement ?: replacement else replacement
        editor.discardComposing()
        editor.selections = listOf(com.usesenko.app.code.core.CodeSel(match.start, match.end))
        workspace.perform(if (text.isEmpty()) com.usesenko.app.code.core.CodeCommand.Named.DELETE_BACKWARD
        else com.usesenko.app.code.core.CodeCommand.Insert(text))
        refresh()
        if (matches.isNotEmpty()) {
            val caret = editor.selections.first().head
            current = matches.indexOfFirst { it.start >= caret }.takeIf { it >= 0 } ?: 0
            show()
        }
    }

    /** Replaces every match in the file as one undo step (SE_REPLACE_ALL on the open file). */
    suspend fun replaceAll() {
        refreshIfStale()
        val tab = workspace.active ?: return
        if (!canReplace) return
        editor.discardComposing()
        val request = CodeQuery(query, regex = regex, caseSensitive = caseSensitive, wholeWord = wholeWord)
        try {
            workspace.replaceOpen(request, replacement, listOf(tab.path))
        } catch (failure: Exception) {
            error = CodeSearchError.FAILED
        }
        refresh()
    }
}

private const val STALE_TRIES = 3
