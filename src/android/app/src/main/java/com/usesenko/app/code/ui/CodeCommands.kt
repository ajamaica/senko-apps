package com.usesenko.app.code.ui

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.code.core.CodeBarKey
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeShortcuts
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * Runs a [CodeCommandID] from any of its three places (a hardware key, a keyboard-bar key, a palette row) through what
 * the workspace already has: editor commands into SE_COMMAND ([CodeWorkspaceModel.perform]), Undo and Redo through the
 * model's SE_UNDO / SE_REDO, arrows through the editor's selection, Ctrl+S as the autosave flush, Ctrl+W through the tab
 * close that asks about unsaved edits, and the tab order for next and previous. It also holds which sheet the workspace
 * shows (Go to file, the palette) and owns find and project search ([find], [search]). An open composition is dropped first (never sent, the IME starts over), as on iOS,
 * so no half-converted text reaches the engine. Main thread only. iOS twin: Code/UI/CodeCommands.swift.
 */
@Stable
class CodeCommands(val model: CodeWorkspaceModel, val table: CodeShortcutTable, val bar: List<CodeBarKey>) {
    /** Go to file is up. */
    var quickOpen by mutableStateOf(false)
    /** The command palette is up. */
    var palette by mutableStateOf(false)
    /** The active file's outline is up (Phase 5). */
    var outline by mutableStateOf(false)
    /** The language-server sheet is up (the status chip, the palette). */
    var languageServer by mutableStateOf(false)
    /** Where saves and tab closes run (the screen's scope). */
    var scope: CoroutineScope? = null
    /** In-file find (Ctrl+F, Ctrl+Alt+F, the bar's Find key). */
    val find = CodeFindModel(model)
    /** Project search and replace (Ctrl+Shift+F, Search in the Files tab), on the workspace's coordinator and scope. */
    val search = CodeSearchModel(model, model.coordinator, model.scope).also { search -> model.closing += { search.cancel() } }

    private val editor get() = model.editor

    /** A chosen mode leaves the phone's Search, and on wide the replace preview that had the stage. */
    fun followModes() {
        model.onChoose = { if (model.layout == CodeLayoutMode.PHONE) search.hide() else search.cancelPreview() }
    }

    /**
     * Off for later phases ([CodeShortcuts.UNAVAILABLE]), while a close waits for an answer, and where it has nothing to
     * act on: edits need a text tab shown in the editor (read-only and binary tabs take none; nothing edits from the
     * Files mode or a Git or Run pane), caret moves a shown editor, tab keys a tab. On wide windows the editor shows beside
     * Files and Senko ([editorShows]).
     */
    fun canRun(id: CodeCommandID): Boolean {
        if (!CodeShortcuts.isAvailable(id) || model.unsaved != null || model.session == null) return false
        val shown = editorShows && model.showsEditor
        // Recovered edits waiting for an answer take no edits either.
        val text = shown && model.active?.kind == CodeFileKind.TEXT && model.active?.notice != CodeNotice.Recovered
        return when (id) {
            CodeCommandID.QUICK_OPEN, CodeCommandID.COMMAND_PALETTE, CodeCommandID.PROJECT_SEARCH -> true
            CodeCommandID.SAVE -> model.tabs.any { it.dirty && it.kind == CodeFileKind.TEXT && it.notice != CodeNotice.Recovered }
            CodeCommandID.CLOSE_TAB -> model.activeTab != null
            CodeCommandID.NEXT_TAB, CodeCommandID.PREVIOUS_TAB -> model.tabs.size > 1
            CodeCommandID.CARET_LEFT, CodeCommandID.CARET_RIGHT, CodeCommandID.CARET_UP, CodeCommandID.CARET_DOWN,
            CodeCommandID.FIND, CodeCommandID.HOVER -> shown
            // Offered whenever a text tab is in the editor and the language service exists: with no running server they say
            // so themselves (the notice and the way to the server sheet), never a silent no-op.
            CodeCommandID.GO_TO_DEFINITION, CodeCommandID.FIND_REFERENCES ->
                shown && model.language != null && model.active?.kind != CodeFileKind.BINARY && model.active?.buffer != 0L
            // Their result is an edit: a tab that takes edits now (`text`: no read-only, no recovered edits waiting).
            CodeCommandID.RENAME, CodeCommandID.CODE_ACTIONS, CodeCommandID.FORMAT_DOCUMENT, CodeCommandID.ORGANIZE_IMPORTS ->
                text && model.language != null && model.active?.buffer != 0L
            // This window's history (also from the peek).
            CodeCommandID.NAVIGATE_BACK -> model.language != null && model.navigationVersion >= 0 && model.navigation.canGoBack
            CodeCommandID.NAVIGATE_FORWARD -> model.language != null && model.navigationVersion >= 0 && model.navigation.canGoForward
            // The selection goes on Senko's chip (a caret clears it), so the editor must be in view with the chat there.
            CodeCommandID.ASK_SENKO -> shown && model.senko != null
            CodeCommandID.OUTLINE -> model.language != null && model.active?.kind == CodeFileKind.TEXT && model.active?.buffer != 0L
            CodeCommandID.LANGUAGE_SERVER -> model.language != null && model.active != null
            CodeCommandID.PROBLEMS -> model.language != null
            else -> text
        }
    }

    /** Runs [id] now (a bar key, a palette row, a key): nothing when it can't run. */
    fun run(id: CodeCommandID) {
        if (!canRun(id)) return
        dropComposing()
        when (id) {
            CodeCommandID.QUICK_OPEN -> { palette = false; quickOpen = true }
            CodeCommandID.COMMAND_PALETTE -> { quickOpen = false; palette = true }
            CodeCommandID.TOGGLE_COMMENT -> model.perform(CodeCommand.Named.TOGGLE_LINE_COMMENT)
            CodeCommandID.MOVE_LINE_UP -> model.perform(CodeCommand.Named.MOVE_LINE_UP)
            CodeCommandID.MOVE_LINE_DOWN -> model.perform(CodeCommand.Named.MOVE_LINE_DOWN)
            CodeCommandID.DUPLICATE_LINE -> model.perform(CodeCommand.Named.DUPLICATE_LINE)
            CodeCommandID.SELECT_NEXT_MATCH -> model.perform(CodeCommand.Named.SELECT_NEXT_MATCH)
            CodeCommandID.INDENT -> model.perform(CodeCommand.Named.INDENT)
            CodeCommandID.OUTDENT -> model.perform(CodeCommand.Named.OUTDENT)
            CodeCommandID.TAB -> model.perform(CodeCommand.Named.INSERT_TAB)
            CodeCommandID.BRACE_OPEN, CodeCommandID.BRACE_CLOSE, CodeCommandID.PAREN_OPEN, CodeCommandID.PAREN_CLOSE,
            CodeCommandID.BRACKET_OPEN, CodeCommandID.BRACKET_CLOSE, CodeCommandID.QUOTE, CodeCommandID.SEMICOLON -> {
                val key = bar.firstOrNull { it.command == id } ?: return
                val text = key.insert ?: return
                model.perform(key.close?.let { CodeCommand.InsertPair(text, it) } ?: CodeCommand.Insert(text))
            }
            CodeCommandID.UNDO -> model.undo()
            CodeCommandID.REDO -> model.redo()
            CodeCommandID.SAVE -> scope?.launch { runCatching { model.saveNow() } }
            CodeCommandID.CLOSE_TAB -> model.activeTab?.let { tab -> scope?.launch { model.closeTab(tab) } }
            CodeCommandID.NEXT_TAB, CodeCommandID.PREVIOUS_TAB -> {
                val tabs = model.tabs
                val index = tabs.indexOfFirst { it.id == model.activeTab }
                if (index >= 0) model.activate(tabs[(index + if (id == CodeCommandID.NEXT_TAB) 1 else tabs.size - 1) % tabs.size].id)
            }
            CodeCommandID.CARET_LEFT -> moveCaret(editor, CodeCaretMove.LEFT)
            CodeCommandID.CARET_RIGHT -> moveCaret(editor, CodeCaretMove.RIGHT)
            CodeCommandID.CARET_UP -> moveCaret(editor, CodeCaretMove.UP)
            CodeCommandID.CARET_DOWN -> moveCaret(editor, CodeCaretMove.DOWN)
            CodeCommandID.FIND -> find.open(replace = false)
            CodeCommandID.REPLACE -> find.open(replace = true)
            CodeCommandID.PROJECT_SEARCH -> {
                quickOpen = false
                palette = false
                // On the phone Search has the stage, which Senko's panel would cover.
                if (model.layout == CodeLayoutMode.PHONE) model.senkoOpen = false
                search.show()
            }
            CodeCommandID.ASK_SENKO -> model.senko?.askAboutSelection()
            CodeCommandID.OUTLINE -> { model.dismissWords(); palette = false; outline = true }
            CodeCommandID.LANGUAGE_SERVER -> { model.dismissWords(); palette = false; languageServer = true }
            CodeCommandID.HOVER -> model.showHover()
            CodeCommandID.PROBLEMS -> {
                model.dismissWords()
                palette = false
                // On wide they open under the editor, which comes into view for them.
                if (model.layout == CodeLayoutMode.WIDE) model.choose(CodePhoneTab.CODE)
                model.problemsShown = true
            }
            CodeCommandID.GO_TO_DEFINITION -> model.goToDefinition()
            CodeCommandID.FIND_REFERENCES -> model.findReferences()
            CodeCommandID.RENAME -> model.startRename()
            CodeCommandID.CODE_ACTIONS -> model.startCodeActions()
            CodeCommandID.FORMAT_DOCUMENT -> model.formatDocument()
            CodeCommandID.ORGANIZE_IMPORTS -> model.startCodeActions(organize = true)
            // On the workspace's scope: a step opening outlives the sheet or menu that asked for it.
            CodeCommandID.NAVIGATE_BACK -> model.scope.launch { model.travel(back = true) }
            CodeCommandID.NAVIGATE_FORWARD -> model.scope.launch { model.travel(back = false) }
        }
    }

    /** Escape outside a field: closes a completion list, the banner or the Info card, then find, else Search. True when it closed something. */
    fun escape(): Boolean = when {
        model.dismissPopups() -> true
        model.intelligenceNotice != null -> { model.dismissIntelligenceNotice(); true }
        editorShows && find.isOpen -> { find.close(); true }
        search.shown -> { search.hide(); true }
        else -> false
    }

    /** A palette row: the palette closes and the command runs. */
    fun choose(id: CodeCommandID) {
        palette = false
        run(id)
    }

    /** A composition still open is dropped (nothing reaches the engine) and the IME starts over. */
    private fun dropComposing() = editor.discardComposing()
}
