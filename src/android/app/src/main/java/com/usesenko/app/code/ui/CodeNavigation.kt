package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLocation
import com.usesenko.app.code.core.CodeLocationsAnswer
import com.usesenko.app.code.core.CodeLocationsShown
import com.usesenko.app.code.core.CodeLspAnswer
import com.usesenko.app.code.core.CodeLspKind
import com.usesenko.app.code.core.CodeLspRange
import com.usesenko.app.code.core.CodeNavigationStep
import com.usesenko.app.code.core.CodePeekTab
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.code.senko.cards.CodeVisibleText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * A quiet line over the editor: a command that needs a running language server (with the way to the server sheet), a
 * lookup that found nothing, a server that doesn't offer something. Never an error alert, never a silent no-op.
 */
data class CodeIntelligenceNotice(val command: CodeCommandID, val message: CodeSentence, val offersServer: Boolean, val id: Long = next()) {
    private companion object {
        var counter = 0L
        fun next() = ++counter
    }
}

// Go to definition and find references, this window's back and forward, and the read-only peek of a file outside the
// project (Phase 5 Task 7c). Every lookup is the person's own (a key, the keyboard bar, the selection menu, the palette):
// nothing here is reachable from Senko's tools or the model, and no result, preview or token reaches Senko or a log.
// Requests run off the main thread; an answer is used only for the tab, revision and caret it was asked at (a moved
// buffer drops it quietly). Nothing here plans, starts, restarts or stops a server: with none running, each command says
// so and offers the server sheet. iOS twin: Code/UI/CodeNavigation.swift.

/** The active text tab, its language service and its running server's client, or null after putting up the notice that says what is missing. */
internal fun CodeWorkspaceModel.requireServer(command: CodeCommandID): Triple<CodeTab, CodeLanguageService, Long>? {
    val tab = active ?: return null
    if (closed || tab.kind == CodeFileKind.BINARY || tab.buffer == 0L || peekShown) return null
    // A server's edit (rename, actions, organize imports, format) needs a tab that takes edits now: not read-only, no
    // recovered edits waiting for an answer, no close waiting on unsaved edits. Lookups only read.
    if (command in SERVER_EDITS && (!editable(tab) || unsaved != null)) return null
    val service = language
    val client = service?.servingClient(tab.language)
    if (service == null || client == null) {
        intelligenceNotice = needsServer(command, tab)
        return null
    }
    return Triple(tab, service, client)
}

/** The commands whose result is an edit to the person's files. */
internal val SERVER_EDITS = setOf(CodeCommandID.RENAME, CodeCommandID.CODE_ACTIONS, CodeCommandID.ORGANIZE_IMPORTS, CodeCommandID.FORMAT_DOCUMENT)

/** "This needs a language server…": for a language Code has a server row for, or one it has none for. */
internal fun CodeWorkspaceModel.needsServer(command: CodeCommandID, tab: CodeTab): CodeIntelligenceNotice {
    val message = if (language?.row(tab.language) == null) {
        CodeSentence(R.string.code_nav_no_server_language, languageName(tab.language) ?: tab.language)
    } else CodeSentence(R.string.code_nav_needs_server)
    return CodeIntelligenceNotice(command, message, offersServer = true)
}

/** A refused or failed request, said plainly (a server that stopped meanwhile is the "needs a server" notice). */
internal fun CodeWorkspaceModel.requestProblem(command: CodeCommandID, answer: CodeLspAnswer, tab: CodeTab): CodeIntelligenceNotice? = when {
    answer == CodeLspAnswer.Refused("noServer") -> {
        val service = language
        val row = service?.row(tab.language)
        if (service != null && service.serving(tab.language) && row != null) {
            CodeIntelligenceNotice(command, CodeSentence(R.string.code_nav_not_supported, CodeVisibleText.plain(row.displayName)), false)
        } else needsServer(command, tab)
    }
    answer is CodeLspAnswer.Refused || answer == CodeLspAnswer.Failed ->
        CodeIntelligenceNotice(command, CodeSentence(R.string.code_nav_no_answer), false)
    else -> null
}

fun CodeWorkspaceModel.dismissIntelligenceNotice() {
    if (intelligenceNotice != null) intelligenceNotice = null
}

// Definition and references

/** F12, the keyboard bar's key, the selection menu, the palette: one location opens it; several show the locations panel. */
fun CodeWorkspaceModel.goToDefinition() = lookUp(CodeLocationsShown.Kind.DEFINITIONS)

/** Shift+F12, the selection menu, the palette: the locations panel. */
fun CodeWorkspaceModel.findReferences() = lookUp(CodeLocationsShown.Kind.REFERENCES)

private fun CodeWorkspaceModel.lookUp(kind: CodeLocationsShown.Kind) {
    val command = if (kind == CodeLocationsShown.Kind.DEFINITIONS) CodeCommandID.GO_TO_DEFINITION else CodeCommandID.FIND_REFERENCES
    keepEditorState()
    val (tab, service, client) = requireServer(command) ?: return
    val caret = tab.selections.firstOrNull()?.head ?: return
    dismissPopups()
    dismissIntelligenceNotice()
    navigationJob?.cancel()
    val id = tab.id
    val revision = tab.revision
    val request = if (kind == CodeLocationsShown.Kind.DEFINITIONS) CodeLspKind.Definition else CodeLspKind.References(true)
    navigationJob = scope.launch {
        val answer = service.request(tab.buffer, revision, caret, request)
        // Read off the main thread (2,000 locations with their previews).
        val read = if (answer is CodeLspAnswer.Result && !answer.stale && answer.revision == revision) {
            withContext(Dispatchers.Default) { CodeLocationsAnswer.of(answer.json) }
        } else null
        if (!isActive || closed) return@launch
        // Only for the tab, revision and caret it was asked at: a moved buffer or caret drops it quietly.
        val now = active ?: return@launch
        if (now.id != id || now.revision != revision || now.selections.firstOrNull()?.head != caret || peekShown) return@launch
        when {
            answer is CodeLspAnswer.NotCurrent -> Unit
            answer is CodeLspAnswer.Result && (answer.stale || answer.revision != revision) -> Unit
            answer is CodeLspAnswer.Result -> if (read == null) intelligenceNotice = requestProblem(command, CodeLspAnswer.Failed, now)
                else showLocations(read, kind, client)
            else -> intelligenceNotice = requestProblem(command, answer, now)
        }
    }
}

/** An answer: nothing found is said quietly; one definition opens; several (and every references answer with more than nothing) show the panel. */
fun CodeWorkspaceModel.showLocations(answer: CodeLocationsAnswer, kind: CodeLocationsShown.Kind, client: Long?) {
    if (answer.locations.isEmpty()) {
        val definitions = kind == CodeLocationsShown.Kind.DEFINITIONS
        intelligenceNotice = CodeIntelligenceNotice(if (definitions) CodeCommandID.GO_TO_DEFINITION else CodeCommandID.FIND_REFERENCES,
            CodeSentence(if (definitions) R.string.code_nav_no_definition else R.string.code_nav_no_references), false)
        return
    }
    if (kind == CodeLocationsShown.Kind.DEFINITIONS && answer.locations.size == 1 && !answer.truncated) {
        val only = answer.locations.single()
        scope.launch { navigate(only, client) }
        return
    }
    locations = CodeLocationsShown(kind, client, answer)
}

/** Where the person is now (the active project tab and its caret), for the history. */
internal fun CodeWorkspaceModel.currentStep(): CodeNavigationStep? {
    keepEditorState()
    val tab = active ?: return null
    if (tab.kind == CodeFileKind.BINARY) return null
    return CodeNavigationStep(tab.path, tab.selections.firstOrNull() ?: CodeSel.caret(CodePos(0, 0)), tab.scrollLine)
}

/**
 * Opens [location]: a project file in a tab with the range selected (a step in this window's history), or a file outside
 * the project in the read-only peek (the person's tap: it reads the file from the machine).
 */
suspend fun CodeWorkspaceModel.navigate(location: CodeLocation, client: Long?) {
    if (closed) return
    dismissIntelligenceNotice()
    val from = if (peekShown) null else currentStep()
    when (location) {
        is CodeLocation.Project -> {
            open(location.path)
            if (closed || active?.path != location.path) return
            from?.let { if (it.path != location.path || it.selection.head != location.range.start) navigation.leave(it) }
            if (peekShown) peekShown = false
            bindEditor()
            select(location.range.start, location.range.end, null)
        }
        // The step is recorded once the file was read (a peek that fails adds no Back step).
        is CodeLocation.External -> openPeek(location.token, location.name, location.range, client, from)
    }
}

/** The active tab's selection set to [anchor]…[head] (clamped into its text), scrolled into view, the editor shown. */
internal fun CodeWorkspaceModel.select(anchor: CodePos, head: CodePos, scrollLine: Int?) {
    val index = activeIndex ?: return
    val cache = caches[tabs[index].id] ?: return
    fun clamp(p: CodePos): CodePos {
        val line = p.line.coerceIn(0, maxOf(1, cache.lineCount) - 1)
        return CodePos(line, p.col.coerceIn(0, cache.wholeText(line).length))
    }
    val selection = CodeSel(clamp(anchor), clamp(head))
    val first = scrollLine ?: maxOf(0, selection.head.line - 3)
    update(index) { it.copy(selections = listOf(selection), scrollLine = first) }
    if (editor.cache === cache) {
        editor.selections = listOf(selection)
        editor.scrollToLine(first)
    }
    if (!editorOnScreen) phoneTab = CodePhoneTab.CODE
    lightbulbSoon()
}

// Back and forward (this window's)

/**
 * Back ([back]) or forward through the places definitions took the person, one at a time (a second press while a step
 * opens does nothing). A step whose file can't be opened any more (deleted) leaves the history, and the open's own notice
 * says why; nothing is pushed on the other list then.
 */
suspend fun CodeWorkspaceModel.travel(back: Boolean) {
    if (closed || travelling) return
    val step = (if (back) navigation.back.lastOrNull() else navigation.forward.lastOrNull()) ?: return
    travelling = true
    try {
        val current = if (peekShown) peekReturn() else currentStep()
        dismissIntelligenceNotice()
        open(step.path)
        if (closed) return
        if (active?.path != step.path) {
            // Only a file that is gone leaves the history (a tab-limit refusal or a passing error keeps the step).
            if (!fileExists(step.path)) {
                navigation.drop(step, fromBack = back)
                navigationVersion += 1
            }
            return
        }
        navigation.travelled(step, current, back)
        navigationVersion += 1
        if (peekShown) peekShown = false
        bindEditor()
        select(step.selection.anchor, step.selection.head, step.scrollLine)
    } finally {
        travelling = false
    }
}

/** Whether [path] is still a file in the project (its folder listed off the main thread; a folder that can't be listed holds none). */
private suspend fun CodeWorkspaceModel.fileExists(path: String): Boolean {
    val session = session ?: return true
    val folder = path.substringBeforeLast('/', "")
    val listed = offMain { session.listDir(folder) }.getOrNull() ?: return false
    return listed.any { it.path == path && !it.dir }
}

/** Back from a peek: the project tab behind it (Forward returns there, not to the peek). */
private fun CodeWorkspaceModel.peekReturn(): CodeNavigationStep? {
    val tab = active ?: return null
    if (tab.kind == CodeFileKind.BINARY) return null
    return CodeNavigationStep(tab.path, tab.selections.firstOrNull() ?: CodeSel.caret(CodePos(0, 0)), tab.scrollLine)
}

// The peek (a file outside the project)

/**
 * The person tapped a location outside the project: its tab shows at once (reading…), the file is read on the machine off
 * the main thread (SE_LSP_PEEK, by the location's token only), then shown read-only as plain text.
 */
fun CodeWorkspaceModel.openPeek(token: String, name: String, range: CodeLspRange, client: Long?, from: CodeNavigationStep? = null) {
    if (closed) return
    peekJob?.cancel()
    dismissPopups()
    clearLightbulb()
    keepEditorState()
    editor.discardComposing()
    val tab = CodePeekTab(name, range, CodePeekTab.State.Loading)
    peek = tab
    peekShown = true
    if (!editorOnScreen) phoneTab = CodePhoneTab.CODE
    val service = language
    if (service == null || client == null) {
        peek = tab.with(CodePeekTab.State.Failed("noServer"))
        return
    }
    peekJob = scope.launch {
        val outcome = service.peek(client, token)
        val state = when (outcome) {
            CodeLanguageService.PeekOutcome.Closed -> return@launch
            is CodeLanguageService.PeekOutcome.Refused -> CodePeekTab.State.Failed(outcome.code)
            // Escaped once, off the main thread (up to 1 MiB).
            is CodeLanguageService.PeekOutcome.Read -> withContext(Dispatchers.Default) {
                CodePeekTab.shown(outcome.text, range).let { (lines, selection) -> CodePeekTab.State.Ready(lines, selection) }
            }
        }
        if (!isActive || closed || peek?.id != tab.id) return@launch
        if (state is CodePeekTab.State.Ready && from != null) { navigation.leave(from); navigationVersion += 1 }
        peek = tab.with(state)
    }
}

/** Why a file outside the project couldn't be shown. */
fun peekProblem(code: String): Int = when (code) {
    "noServer" -> R.string.code_peek_server_stopped
    "limit" -> R.string.code_peek_too_large
    "binary" -> R.string.code_peek_binary
    "notFile" -> R.string.code_peek_not_file
    else -> R.string.code_peek_failed
}

/** The peek's tab shown again. */
fun CodeWorkspaceModel.showPeek() {
    if (peek == null || peekShown) return
    keepEditorState()
    dismissPopups()
    clearLightbulb()
    editor.discardComposing()
    peekShown = true
}

/** The peek's tab closed: its text is gone. */
fun CodeWorkspaceModel.closePeek() {
    peekJob?.cancel()
    peekJob = null
    peek = null
    if (peekShown) peekShown = false
    bindEditor()
}

/** A project tab's tap while the peek shows: the peek hides (it stays in the strip). */
internal fun CodeWorkspaceModel.hidePeek() {
    if (peekShown) peekShown = false
}

/** The project closes: lookups stop, the panel, the sheets and the peek go. */
internal fun CodeWorkspaceModel.closeIntelligence() {
    clearLightbulb()
    navigationJob?.cancel()
    navigationJob = null
    locations = null
    intelligenceNotice = null
    peekJob?.cancel()
    peekJob = null
    peek = null
    peekShown = false
    renaming = null
    codeActions = null
}

/**
 * The notice over the editor: what the command was, why it did nothing, and (with no running server) the way to the server
 * sheet. Every button has its icon and label. `code.notice`.
 */
@Composable
fun CodeIntelligenceNoticeBar(notice: CodeIntelligenceNotice, onServer: () -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).testTag("code.notice")) {
        Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 10.dp), verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(if (notice.offersServer) Icons.Outlined.Dns else Icons.Outlined.Info, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
            Column(Modifier.weight(1f)) {
                Text(stringResource(CodeKeys.title(notice.command)), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurface)
                Text(notice.message.resolve(context), Modifier.testTag("code.notice.message"), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurface)
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            if (notice.offersServer) CodeEditButton(R.string.code_server_palette, Icons.Outlined.Dns, "code.notice.server", onClick = onServer)
            CodeEditButton(R.string.code_close, Icons.Outlined.Close, "code.notice.close", onClick = onClose)
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
    Spacer(Modifier.size(0.dp))
}
