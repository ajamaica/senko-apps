package com.usesenko.app.code.ui

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeFold
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodeLayout
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeRect
import com.usesenko.app.code.core.CodeSearchMatch
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeTabs
import com.usesenko.app.code.senko.cards.CodeApprovalBanner
import com.usesenko.app.images.ui.ImagesWindowFold
import com.usesenko.app.office.editor.rememberHardwareKeyboard
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoToolStripMetrics
import com.usesenko.app.ui.direction.startAlignedLeft
import com.usesenko.app.ui.shell.rememberShellMenuState
import com.usesenko.app.ui.shell.studio.StudioForm
import com.usesenko.app.ui.shell.studio.StudioShell
import com.usesenko.app.ui.shell.studio.StudioSizes
import com.usesenko.app.ui.shell.studio.StudioTools
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.launch

/**
 * The open project's screen, in the studio app shell (docs/design/senko-style.md, "Studio app shell"): the shell's bar and
 * Project menu over one mode at a time with the tool strip (the phone layout), or beside the mode column and Files, with Senko
 * in a column of its own (wide), as [CodeLayout] decides from the window and its [folds]. Everything shown (tabs, cursors, the
 * mode, Senko's panel, pane widths) lives in the model, so a fold or an unfold loses nothing; a layout switch drops an open
 * composition first (never sent). ✕ and Back save what is pending and close the buffers before [onClosed]; a tab still
 * unsaved after that asks first (Save my version / Discard / Cancel). Back takes what covers the stage away first: Senko's
 * panel, the replace preview, Search. The model follows the activity's lifecycle (ON_STOP saves). Hardware keys the focused
 * children leave go to [CodeKeys]; the keyboard bar is the last row (over the keyboard) while the editor has focus and no
 * hardware keyboard is attached. [title]: the project's name until the model has read it. iOS twin:
 * Code/UI/CodeWorkspaceView.swift.
 */
@Composable
fun CodeWorkspaceScreen(model: CodeWorkspaceModel, title: String, onClosed: () -> Unit, folds: List<ImagesWindowFold> = emptyList()) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    // The workspace's own focus target: it has the keys whenever the editor doesn't (a fresh workspace, Files, no tab or a
    // binary tab, after Hide keyboard), so the workspace shortcuts always reach CodeKeys.
    val keysFocus = remember { FocusRequester() }
    val hardwareKeyboard = rememberHardwareKeyboard()
    // Shortcuts, bar keys and palette rows; which of Go to file and the palette is up survives a recreation.
    val commands = rememberSaveable(model, saver = Saver<CodeCommands, List<Boolean>>(
        save = { listOf(it.quickOpen, it.palette, it.languageServer, it.outline) },
        restore = { saved ->
            CodeCommands(model, CodeShortcutTable.shared(context), CodeKeyboardBarLayout.shared(context)).apply {
                quickOpen = saved[0]
                palette = saved[1]
                languageServer = saved.getOrElse(2) { false }
                outline = saved.getOrElse(3) { false }
            }
        },
    )) { CodeCommands(model, CodeShortcutTable.shared(context), CodeKeyboardBarLayout.shared(context)) }
    SideEffect {
        commands.scope = scope
        commands.followModes()
    }
    val search = commands.search
    val stage = commands.stage
    // Whether the root or anything inside it has focus. The root takes focus only when nothing does: once the project
    // has loaded, and when what had it leaves the screen (another mode or layout, no tab, a binary tab, Senko's panel), never
    // from a field that took focus from the editor.
    var rootHasFocus by remember { mutableStateOf(false) }
    LaunchedEffect(model.loading, stage, model.showsEditor, model.layout, model.senkoOpen, search.shown) {
        if (!model.loading && !rootHasFocus) runCatching { keysFocus.requestFocus() }
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, model) {
        lifecycle.addObserver(model.lifecycleObserver)
        onDispose { lifecycle.removeObserver(model.lifecycleObserver) }
    }
    /** Delete, or a Remove from recents that would discard kept edits, waits for the person's answer. */
    var confirming by rememberSaveable { mutableStateOf<CodeRemoval?>(null) }
    val closing = rememberCodeClosing(commands)
    LaunchedEffect(model.left) { if (model.left) onClosed() }
    BackHandler {
        when {
            // While a replace runs, Back does nothing: its report must show.
            search.applying -> Unit
            stage == CodeStage.SENKO -> commands.toggleSenko()
            stage == CodeStage.REPLACE_PREVIEW -> search.cancelPreview()
            search.shown -> search.hide()
            else -> closing.close()
        }
    }
    // Find follows the buffer: typing, undo and another tab move its matches.
    LaunchedEffect(model.active?.revision, model.activeTab) { commands.find.bufferChanged() }
    val openTerminal = { openCodeTerminal(context, model.run?.guestRoot) }
    LaunchedEffect(stage) {
        // The editor's lists and cards go with it: left open unseen, one would take the next Escape.
        if (stage != CodeStage.CODE) model.dismissPopups()
        // A shell or a run may have made or removed files since the list was read: Files shows the folder as it is now.
        if (stage == CodeStage.FILES) model.foregrounded()
    }
    // A finished run's files (a build, a migration) reach the tree and the open tabs.
    val running = model.run?.state?.isActive
    var ran by remember { mutableStateOf(false) }
    LaunchedEffect(running) {
        if (running == true) ran = true
        else if (ran) { ran = false; model.foregrounded() }
    }
    // On wide the replace preview takes the stage, from Senko too where its panel is there.
    val previewing = search.plan != null
    LaunchedEffect(previewing) { if (previewing && model.layout == CodeLayoutMode.WIDE && model.senkoInMiddle) model.senkoOpen = false }

    CodeWorkspaceShell(commands, title, folds, keysFocus, hardwareKeyboard, onRootFocus = { rootHasFocus = it }, onClose = { closing.close() },
        onDelete = { confirming = CodeRemoval.DELETE },
        // Asked first when it would discard edits kept from an earlier close, as in the library.
        onForget = { model.scope.launch { if (model.coordinator.hasUnsavedWork(model.project)) confirming = CodeRemoval.FORGET else closing.close(CodeRemoval.FORGET) } },
        onOpenTerminal = openTerminal)

    CodeFilePromptDialogs(model)
    if (commands.quickOpen) {
        CodeQuickOpen(model, onChoose = { path ->
            commands.quickOpen = false
            model.openLater(path, preview = true) { if (model.active?.path == path) model.choose(CodePhoneTab.CODE) }
        }, onDismiss = { commands.quickOpen = false })
    }
    if (commands.palette) CodeCommandPalette(commands, onDismiss = { commands.palette = false })
    if (commands.outline) CodeOutlineSheet(model, onDismiss = { commands.outline = false })
    CodeProblemsHost(model)
    // Phase 5 Android-C: the locations panel, the rename sheet, the code actions sheet (each the person's own).
    model.locations?.let { shown ->
        CodeLocationsSheet(shown, onOpen = { location ->
            model.locations = null
            model.scope.launch { model.navigate(location, shown.client) }
        }, onDismiss = { model.locations = null })
    }
    model.renaming?.let { rename -> CodeRenameSheet(rename, onDismiss = { model.renaming = null }) }
    model.codeActions?.let { actions -> CodeActionsSheet(actions, onDismiss = { model.codeActions = null }) }
    if (commands.languageServer) {
        val service = model.language
        val tab = model.active
        // No service or tab (process death before the project loaded): the sheet closes, outside composition.
        if (service == null || tab == null) LaunchedEffect(Unit) { commands.languageServer = false }
        else CodeServerSheet(service, tab.language, onOutline = { commands.run(CodeCommandID.OUTLINE) },
            onDismiss = { commands.languageServer = false })
    }

    if (model.unsaved != null) {
        val answer = { choice: CodeUnsavedChoice ->
            closing.answer(choice)
        }
        SenkoDialog(stringResource(R.string.code_editor_unsaved_title), stringResource(R.string.code_editor_unsaved_message), listOf(
            SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.editor.unsaved.cancel") { answer(CodeUnsavedChoice.CANCEL) },
            SenkoDialogAction(stringResource(R.string.code_editor_save_mine), Icons.Outlined.Check, SenkoActionKind.Primary,
                tag = "code.editor.unsaved.save") { answer(CodeUnsavedChoice.SAVE_MINE) },
            SenkoDialogAction(stringResource(R.string.code_editor_discard), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                tag = "code.editor.unsaved.discard") { answer(CodeUnsavedChoice.DISCARD) },
        ), onDismiss = { answer(CodeUnsavedChoice.CANCEL) })
    }
    model.error?.let { failure ->
        val text = if (failure is CodeTabLimitException) stringResource(R.string.code_tabs_limit, CodeTabs.LIMIT)
        else stringResource(codeErrorString(failure))
        SenkoDialog(stringResource(R.string.code_title), text, listOf(
            SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close) { model.error = null },
            SenkoDialogAction(stringResource(R.string.code_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { model.error = null },
        ), onDismiss = { model.error = null })
    }
    confirming?.let { removal ->
        CodeRemovalDialog(removal, model.title, onConfirm = { confirming = null; closing.close(removal) }, onCancel = { confirming = null })
    }
    // The project is closed by now: reading why is all that is left to do here.
    model.leaveFailure?.let { failure ->
        SenkoDialog(stringResource(R.string.code_title), stringResource(codeErrorString(failure)), listOf(
            SenkoDialogAction(stringResource(R.string.code_ok), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = onClosed),
        ), onDismiss = onClosed)
    }
}

/** ✕, and what the Project menu leaves with: one close at a time, on the workspace's scope, so it ends whatever the window does. */
@Stable
private class CodeClosing(private val commands: CodeCommands, private val context: Context) {
    private val model = commands.model
    private var running = false

    /** Saves and closes, then [removal]; a tab still unsaved asks first, but for a Delete, which takes the edits too. */
    fun close(removal: CodeRemoval? = null) {
        if (running) return
        running = true
        model.scope.launch {
            try {
                if (!commands.replaceSettled()) return@launch
                model.removal = removal
                if (removal == CodeRemoval.DELETE) model.close(answered = true) else if (!model.requestClose()) return@launch
                leave()
            } finally {
                running = false
            }
        }
    }

    /** The answer about the unsaved edits. */
    fun answer(choice: CodeUnsavedChoice) {
        val request = model.unsaved
        model.scope.launch { if (model.resolveUnsaved(choice) && request == CodeCloseRequest.Project) leave() }
    }

    private suspend fun leave() {
        val removal = model.removal
        model.leave()
        // A project that left the recents no longer needs the folder it was opened from.
        if (removal != null && model.left) CodeTreeGrants(context).releaseFor(model.project)
    }
}

@Composable
private fun rememberCodeClosing(commands: CodeCommands): CodeClosing {
    val context = LocalContext.current.applicationContext
    return remember(commands) { CodeClosing(commands, context) }
}

/** Delete's confirmation, and Remove from recents' where it would discard edits: the library's own words. */
@Composable
// style: exception (Style composition: composes SenkoDialog with its Cancel and destructive actions; draws no control look of its own)
private fun CodeRemovalDialog(removal: CodeRemoval, title: String, onConfirm: () -> Unit, onCancel: () -> Unit) {
    val deletes = removal == CodeRemoval.DELETE
    val tag = if (deletes) "code.workspace.delete" else "code.workspace.forget"
    SenkoDialog(
        if (deletes) stringResource(R.string.code_delete_project) else stringResource(R.string.code_forget_unsaved_title, title),
        if (deletes) stringResource(R.string.code_delete_message, title) else stringResource(R.string.code_forget_unsaved_message),
        listOf(
            SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "$tag.cancel", onClick = onCancel),
            SenkoDialogAction(stringResource(if (deletes) R.string.code_delete else R.string.code_remove_from_recents),
                if (deletes) Icons.Outlined.Delete else Icons.Outlined.RemoveCircleOutline, SenkoActionKind.Destructive, tag = "$tag.confirm", onClick = onConfirm),
        ), onDismiss = onCancel)
}

/** The workspace in the shell's slots, laid out for the window, its [folds] and the keyboard. */
@Composable
private fun CodeWorkspaceShell(commands: CodeCommands, title: String, folds: List<ImagesWindowFold>, keysFocus: FocusRequester, hardwareKeyboard: Boolean,
                               onRootFocus: (Boolean) -> Unit, onClose: () -> Unit, onDelete: () -> Unit, onForget: () -> Unit, onOpenTerminal: () -> Unit) {
    val model = commands.model
    val density = LocalDensity.current
    val direction = LocalLayoutDirection.current
    val accessibility = density.fontScale >= CodeLayout.ACCESSIBILITY_FONT_SCALE
    val menuState = rememberShellMenuState()
    val openMatch = { match: CodeSearchMatch ->
        model.scope.launch {
            model.show(match.path, CodeSel(CodePos(match.line, match.start), CodePos(match.line, match.end)))
            if (model.active?.path == match.path) model.choose(CodePhoneTab.CODE)
        }
        Unit
    }
    /** Something on the stage has the keyboard. */
    var stageFocus by remember { mutableStateOf(false) }
    fun typing() = stageFocus && commands.stage != CodeStage.SENKO

    // The whole window (outside the keyboard's padding, so the keyboard never switches the layout) and its fold.
    BoxWithConstraints(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        val fold = remember(folds, density) { folds.firstOrNull()?.let { codeFold(it, density) } }
        val mode = CodeLayout.mode(maxWidth.value, maxHeight.value, accessibility, fold)
        LaunchedEffect(mode) {
            if (model.layout != mode) {
                // The editor is rebuilt in its new place: a composition still open is dropped, never sent.
                model.editor.discardComposing()
                if (mode == CodeLayoutMode.PHONE) commands.keepTypingInFront(typing())
                model.layout = mode
                if (mode == CodeLayoutMode.PHONE) model.senkoInMiddle = false
            }
        }
        val wide = model.layout == CodeLayoutMode.WIDE
        val book = fold?.takeIf { it.isBook && it.rect.left > 0 && it.rect.right < maxWidth.value }
        val safe = WindowInsets.systemBars.union(WindowInsets.displayCutout)
        val edges = safe.asPaddingValues()
        val startInset = edges.calculateStartPadding(direction)
        // On a book fold the phone layout keeps to the side before it, away from the window's end.
        val endInset = if (wide || book == null) edges.calculateEndPadding(direction) else 0.dp
        // The keyboard's own height, not isImeVisible: a window that gets no insets (decor fitting them) reports that as up.
        val ime = WindowInsets.ime.getBottom(density)
        val keyboardUp = ime > safe.getBottom(density)
        val bottomInset = if (keyboardUp) 0.dp else edges.calculateBottomPadding()
        // How far in the reading direction the fold is, from the shell's start: panes, the title and the notice keep off it.
        val foldStart = book?.takeIf { wide }?.let { startAlignedLeft(it.rect.left, it.rect.width, maxWidth.value, direction) - startInset.value }
        val room = (maxWidth - startInset - endInset).value - SenkoToolStripMetrics.COLUMN
        fun panes(senkoOpen: Boolean) = CodeLayout.studioColumns(room, filesOpen = commands.pane != null, files = model.panes.files?.toFloat(),
            senko = model.panes.senko?.toFloat(), fold = foldStart?.let { start ->
                val left = start - SenkoToolStripMetrics.COLUMN
                book.copy(rect = CodeRect(left, book.rect.top, left + book.rect.width, book.rect.bottom))
            }, senkoOpen = senkoOpen)
        val inMiddle = wide && panes(senkoOpen = true).senko == 0f
        LaunchedEffect(inMiddle) {
            if (model.senkoInMiddle == inMiddle) return@LaunchedEffect
            if (inMiddle) commands.keepTypingInFront(typing())
            model.senkoInMiddle = inMiddle
        }
        // One place for Senko's panel at a time: no column until the stage has let it go.
        val columns = panes(senkoOpen = model.senkoOpen && !model.senkoInMiddle)
        val stage = commands.stage
        val request = waitingRequest(model)
        val keyboardBar: (@Composable (Modifier) -> Unit)? = if (!commands.editorShows || !model.showsEditor || !model.editor.focused || hardwareKeyboard) null
            else ({ bar -> CodeKeyboardBar(commands, onHideKeyboard = { keysFocus.requestFocus() }, bar) })
        Column((if (wide) Modifier.fillMaxSize() else Modifier.width(CodeLayout.phoneWidth(maxWidth.value, fold).dp).fillMaxHeight())
            .padding(bottom = if (keyboardUp) with(density) { ime.toDp() } else 0.dp).consumeWindowInsets(safe.union(WindowInsets.ime))
            .onKeyEvent { CodeKeys.handle(it.nativeKeyEvent, commands) }
            // Key focus without semantics: no accessibility node, no merging, no Tab stop of its own.
            .onFocusChanged { onRootFocus(it.hasFocus) }.focusRequester(keysFocus).focusTarget()
            .testTag("code.workspace")) {
            StudioShell(
                form = if (wide) StudioForm.Wide else StudioForm.Compact,
                document = codeDocument(model, title),
                commands = codeCommands(commands, onClose),
                menu = commands.shellMenu(LocalContext.current, keyboardUp, onDelete, onForget),
                menuState = menuState,
                ids = codeShellIds,
                tools = StudioTools(codeModes(commands), stringResource(R.string.code_title), "code.tabs.modes", column = codeColumnModes(commands)),
                modifier = Modifier.weight(1f),
                // The divider is in the gap, where the shell draws its line.
                sizes = StudioSizes(inspectorWidth = (columns.senko + columns.senkoGap).dp, titleEnd = foldStart?.dp, groundFoot = true),
                stageBarAbove = true,
                keyboardUp = keyboardUp,
                insets = PaddingValues(startInset, edges.calculateTopPadding(), endInset, if (wide && keyboardBar != null) 0.dp else bottomInset),
                notice = if (model.droppedAtRestore.isEmpty()) null else ({
                    // The slot is as wide as the shell: the notice keeps before the fold in a box of its own.
                    Box(Modifier.fillMaxWidth()) {
                        Box(foldStart?.let { Modifier.width((it.dp - SenkoSpace.s8).coerceAtLeast(SenkoSpace.s0)) } ?: Modifier) {
                            CodeRestoreNotice(model.droppedAtRestore.map { it.substringAfterLast('/') }) { model.dismissRestoreNotice() }
                        }
                    }
                }),
                stageBar = if (!commands.hasStageBar(stage)) null else ({ CodeStageBar(commands, stage, onOpenTerminal) }),
                workspace = if (!wide || (request == null && !commands.editorShows)) null else ({ CodeWideWorkspace(commands, request, onOpenTerminal) }),
                // Above the strip: the banner for a request that waits, the editor's status line, then the keys over the keyboard.
                contextBar = if (request == null && keyboardBar == null && !commands.showsStatusLine(keyboardUp)) null else ({
                    Column(Modifier.background(MaterialTheme.colorScheme.background)) {
                        if (request != null) CodeApprovalBanner(request, onReview = commands::showApproval)
                        if (commands.showsStatusLine(keyboardUp)) CodeStatusLine(commands)
                        keyboardBar?.invoke(Modifier)
                    }
                }),
                columnFoot = if (!commands.hasColumnFoot) null else ({ CodeColumnFoot(commands) }),
                leadingPane = commands.pane?.let { pane -> { CodeFilesPane(commands, pane, columns, openMatch) } },
                inspector = if (columns.senko <= 0f) null else ({ CodeSenkoColumn(model, columns, room) }),
            ) {
                Column(Modifier.fillMaxSize().onFocusChanged { stageFocus = it.hasFocus }) {
                    Box(Modifier.weight(1f)) { CodeStageView(commands, stage, openMatch, onOpenTerminal) }
                    if (wide && commands.showsStatusLine(keyboardUp)) CodeStatusLine(commands)
                }
            }
            if (wide) keyboardBar?.invoke(Modifier.padding(start = startInset, end = endInset, bottom = bottomInset))
        }
    }
}

/** A selection-menu command (the same as its key and palette row). */
private fun runEditorCommand(model: CodeWorkspaceModel, id: CodeCommandID) = when (id) {
    CodeCommandID.GO_TO_DEFINITION -> model.goToDefinition()
    CodeCommandID.FIND_REFERENCES -> model.findReferences()
    CodeCommandID.RENAME -> model.startRename()
    CodeCommandID.CODE_ACTIONS -> model.startCodeActions()
    CodeCommandID.FORMAT_DOCUMENT -> model.formatDocument()
    else -> Unit
}

/** A window fold (px) in the workspace's dp. */
private fun codeFold(fold: ImagesWindowFold, density: Density): CodeFold = with(density) {
    val bounds = fold.fold.bounds
    CodeFold(CodeRect(bounds.left.toDp().value, bounds.top.toDp().value, bounds.right.toDp().value, bounds.bottom.toDp().value),
        vertical = !fold.fold.horizontal, halfOpened = fold.fold.halfOpened, separating = fold.separating)
}

/**
 * The Code column for the active tab: its notice ([CodeEditorBanner]), the editor (or, for a binary file, an empty
 * state). iOS twin: Code/UI/CodeEditorView.swift.
 */
@Composable
fun CodeEditorPane(model: CodeWorkspaceModel, modifier: Modifier = Modifier, find: CodeFindModel? = null, onServer: () -> Unit = {}) {
    Column(modifier.fillMaxWidth()) {
        val tab = model.active
        // A lookup that found nothing, a command with no server: the quiet line over the editor (Phase 5).
        model.intelligenceNotice?.let { notice ->
            CodeIntelligenceNoticeBar(notice, onServer = { model.dismissIntelligenceNotice(); onServer() },
                onClose = { model.dismissIntelligenceNotice() })
        }
        val peek = model.peek
        if (model.peekShown && peek != null) {
            CodePeekView(peek, Modifier.weight(1f))
            return@Column
        }
        when {
            tab != null -> {
                val notice = tab.notice
                if (notice != null && notice != CodeNotice.Binary) {
                    Box(Modifier.padding(horizontal = 8.dp, vertical = 4.dp)) {
                        CodeEditorBanner(notice, tab.name, onReload = { model.scope.launch { model.reload() } },
                            onKeepMine = { model.scope.launch { model.keepMine() } }, onRetry = { model.scope.launch { model.retrySave() } })
                    }
                }
                val scope = rememberCoroutineScope()
                if (tab.kind == CodeFileKind.BINARY) {
                    CodeBinaryNotice(onClose = { scope.launch { model.closeTab(tab.id) } }, Modifier.weight(1f))
                } else {
                    model.senko?.let { senko -> CodePendingSuggestionBar(senko, model, tab.path, tab.revision) }
                    if (find?.isOpen == true) CodeFindBar(find)
                    // The selection menu's Ask Senko: a selected range goes on Senko's chip.
                    val context = LocalContext.current
                    ProvideCodeTextToolbar(askSenko = {
                        val host = model.senko
                        if (host != null && model.editor.selections.firstOrNull()?.isCaret == false) ({ host.askAboutSelection() }) else null
                    }, commands = {
                        // The language-server commands (each says so itself when no server runs), as the palette has them.
                        if (model.language == null) emptyList() else listOf(CodeCommandID.GO_TO_DEFINITION, CodeCommandID.FIND_REFERENCES,
                            CodeCommandID.RENAME, CodeCommandID.CODE_ACTIONS, CodeCommandID.FORMAT_DOCUMENT)
                            .map { id -> context.getString(CodeKeys.title(id)) to { model.keepEditorState(); runEditorCommand(model, id) } }
                    }) {
                        Box(Modifier.weight(1f)) {
                            // The lightbulb's lane before the line numbers while a server serves this tab: one width while
                            // it serves, so the text doesn't move as the bulb comes and goes; the lane itself comes and goes
                            // with the server (the text moves once when it starts or stops: an open decision).
                            val lane = with(LocalDensity.current) { LIGHTBULB_LANE.toPx() }
                            val serving = model.serverRunning
                            SideEffect { model.editor.gutterLead = if (serving) lane else 0f }
                            CodeEditor(model.editor, onCommand = model::perform)
                            CodeLightbulbButton(model)
                            CodeWordCompletionOverlay(model)
                            // A running server's list, the signature banner and the Info card (Phase 5).
                            CodeSignatureBanner(model)
                            CodeCompletionPopup(model)
                            CodeHoverCard(model)
                        }
                    }
                }
            }
            model.loading -> Box(Modifier.fillMaxSize().testTag("code.editor.loading"), contentAlignment = Alignment.Center) {
                SenkoSpinner()
            }
            else -> SenkoEmptyState(stringResource(R.string.code_editor_no_file_title), stringResource(R.string.code_editor_no_file_message),
                Icons.Outlined.Description, Modifier.testTag("code.editor.empty")) {}
        }
    }
}
