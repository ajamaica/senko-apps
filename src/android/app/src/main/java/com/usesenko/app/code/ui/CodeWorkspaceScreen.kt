package com.usesenko.app.code.ui

import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.code.core.CodePhoneTab
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.outlined.KeyboardCommandKey
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Density
import com.usesenko.app.code.core.CodeFold
import com.usesenko.app.code.core.CodeLayout
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodeRect
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.images.ui.ImagesWindowFold
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialog
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeTabs
import com.usesenko.app.office.editor.rememberHardwareKeyboard
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCloseButton
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * The open project's screen: the project's title and branch, ✕, Go to file and ⋯ (and Search on wide windows), over the
 * phone tabs ([CodePhoneTabs]) or the wide panes ([CodeWidePanes]), as [CodeLayout] decides from the window and its
 * [folds]. Everything shown (tabs, cursors, the phone tab, pane widths) lives in the model, so a fold or an unfold loses
 * nothing; a layout switch drops an open composition first (never sent). While the phone shows Search, the bar carries
 * its own title and ✕ (‹ back from the replace preview). ✕ and Back save what is pending and close the buffers before
 * [onClosed]; a tab still unsaved after that asks first (Save my version / Discard / Cancel). The model follows the
 * activity's lifecycle (ON_STOP saves). Hardware keys the focused children leave go to [CodeKeys]; the keyboard bar is
 * the last row (over the keyboard, through `imePadding`) while the editor has focus and no hardware keyboard is attached.
 * iOS twin: Code/UI/CodeWorkspaceView.swift.
 */
@Composable
fun CodeWorkspaceScreen(model: CodeWorkspaceModel, title: String, onClosed: () -> Unit, folds: List<ImagesWindowFold> = emptyList()) {
    val scope = rememberCoroutineScope()
    var closing by remember { mutableStateOf(false) }
    val context = LocalContext.current
    // The workspace's own focus target: it has the keys whenever the editor doesn't (a fresh workspace, the Files tab, no
    // tab or a binary tab, after Hide keyboard), so the workspace shortcuts always reach CodeKeys.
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
    SideEffect { commands.scope = scope }
    // Whether the root or anything inside it has focus. The root takes focus only when nothing does: once the project
    // has loaded, and when the editor leaves the screen (another tab or layout, no tab, a binary tab), never from a field
    // that took focus from the editor.
    var rootHasFocus by remember { mutableStateOf(false) }
    val editorShown = model.editorOnScreen && model.showsEditor
    LaunchedEffect(model.loading, editorShown, model.layout) {
        if (!model.loading && !rootHasFocus) runCatching { keysFocus.requestFocus() }
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, model) {
        lifecycle.addObserver(model.lifecycleObserver)
        onDispose { lifecycle.removeObserver(model.lifecycleObserver) }
    }
    val close = {
        if (!closing) {
            closing = true
            scope.launch {
                if (model.requestClose()) onClosed() else closing = false
            }
        }
    }
    BackHandler {
        when {
            // While a replace runs, Back does nothing: its report must show.
            commands.search.applying -> Unit
            commands.search.plan != null -> commands.search.cancelPreview()
            commands.search.shown -> commands.search.hide()
            else -> close()
        }
    }
    // Find follows the buffer: typing, undo and another tab move its matches.
    LaunchedEffect(model.active?.revision, model.activeTab) { commands.find.bufferChanged() }
    val search = commands.search
    val density = LocalDensity.current
    val accessibility = density.fontScale >= CodeLayout.ACCESSIBILITY_FONT_SCALE
    val openTerminal = { openCodeTerminal(context, model.run?.guestRoot) }
    // A shell or a run may have made or removed files since the list was read: Files shows the folder as it is now,
    // and a finished run's files (a build, a migration) reach the tree and the open tabs.
    LaunchedEffect(model.phoneTab) { if (model.phoneTab == CodePhoneTab.FILES) model.foregrounded() }
    val running = model.run?.state?.isActive
    var ran by remember { mutableStateOf(false) }
    LaunchedEffect(running) {
        if (running == true) ran = true
        else if (ran) { ran = false; model.foregrounded() }
    }

    // The whole window (outside the keyboard's padding, so the keyboard never switches the layout) and its fold.
    BoxWithConstraints(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        val fold = remember(folds, density) { folds.firstOrNull()?.let { codeFold(it, density) } }
        val mode = CodeLayout.mode(maxWidth.value, maxHeight.value, accessibility, fold)
        LaunchedEffect(mode) {
            if (model.layout != mode) {
                // The editor is rebuilt in its new place: a composition still open is dropped, never sent.
                model.editor.discardComposing()
                model.layout = mode
                if (mode == CodeLayoutMode.PHONE) model.senkoInMiddle = false
            }
        }
        val wide = model.layout == CodeLayoutMode.WIDE
        val phoneWidth = CodeLayout.phoneWidth(maxWidth.value, fold)
        // Wide on a book fold: the bar's title and actions and the notice keep to either side of it. (The phone layout on a
        // book fold is already as wide as the side before the fold: its bar lays out as on any phone.)
        val bookLeft = if (!wide) null
        else fold?.takeIf { it.isBook && it.rect.left > 0 && it.rect.right < maxWidth.value }?.rect?.left
        // The keyboard's own height, not isImeVisible: a window that gets no insets (decor fitting them) reports that as up.
        val imeUp = WindowInsets.ime.getBottom(density) > 0
        Column(Modifier.then(if (wide) Modifier.fillMaxSize() else Modifier.width(phoneWidth.dp).fillMaxHeight())
            .statusBarsPadding().navigationBarsPadding().imePadding()
            .onKeyEvent { CodeKeys.handle(it.nativeKeyEvent, commands) }
            // Key focus without semantics: no accessibility node, no merging, no Tab stop of its own.
            .onFocusChanged { rootHasFocus = it.hasFocus }.focusRequester(keysFocus).focusTarget()
            .testTag("code.workspace")) {
            if (search.shown && !wide) {
                CodeSearchBar(search, title)
            } else {
                CodeTopBar(model, commands, title, wide, bookLeft, onClose = { close() }, onOpenTerminal = openTerminal)
            }
            if (model.droppedAtRestore.isNotEmpty()) {
                Box(if (bookLeft != null) Modifier.width((bookLeft - 8).dp) else Modifier.fillMaxWidth()) {
                    CodeRestoreNotice(model.droppedAtRestore.map { it.substringAfterLast('/') }) { model.dismissRestoreNotice() }
                }
            }
            if (wide) {
                CodeWidePanes(model, commands, fold, onOpenMatch = { match ->
                    model.scope.launch {
                        model.show(match.path, CodeSel(CodePos(match.line, match.start), CodePos(match.line, match.end)))
                        if (model.active?.path == match.path) model.phoneTab = CodePhoneTab.CODE
                    }
                }, onOpenTerminal = openTerminal, modifier = Modifier.weight(1f))
            } else {
                CodePhoneTabs(model, commands, imeUp, onOpenTerminal = openTerminal, Modifier.weight(1f))
            }
            if (model.editorOnScreen && model.showsEditor && model.editor.focused && !hardwareKeyboard) {
                CodeKeyboardBar(commands, onHideKeyboard = { keysFocus.requestFocus() })
            }
        }
    }
    if (commands.quickOpen) {
        CodeQuickOpen(model, onChoose = { path ->
            commands.quickOpen = false
            model.openLater(path, preview = true) { if (model.active?.path == path) model.phoneTab = CodePhoneTab.CODE }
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
            val request = model.unsaved
            scope.launch {
                if (model.resolveUnsaved(choice) && request == CodeCloseRequest.Project) onClosed()
            }
            Unit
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

/** The bar while the phone shows Search: its own title, ✕ (or ‹ back to the results from the preview). */
@Composable
private fun CodeSearchBar(search: CodeSearchModel, title: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        if (search.plan != null) {
            SenkoCircleButton(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.code_replace_back), { search.cancelPreview() },
                Modifier.padding(start = 12.dp).testTag("code.replace.back"), enabled = !search.applying)
        } else {
            SenkoCloseButton({ search.hide() }, Modifier.padding(start = 12.dp).testTag("code.search.close"),
                description = stringResource(R.string.code_search_close))
        }
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(stringResource(if (search.plan != null) R.string.code_replace_preview else R.string.code_search_title),
                Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1)
            Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.size(60.dp))
    }
}

/**
 * The workspace's bar: ✕, the title and branch, then Go to file and ⋯ (wide: Go to file and Search as icon-and-label
 * actions, then ⋯).
 */
@Composable
private fun CodeTopBar(model: CodeWorkspaceModel, commands: CodeCommands, title: String, wide: Boolean, bookLeft: Float?,
                       onClose: () -> Unit, onOpenTerminal: () -> Unit) {
    val close: @Composable () -> Unit = {
        SenkoCloseButton(onClose, Modifier.testTag("code.workspace.close"), description = stringResource(R.string.code_close_project))
    }
    val heading: @Composable () -> Unit = {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, Modifier.testTag("code.workspace.title").semantics { heading() },
                textAlign = TextAlign.Center, style = SenkoType.headline,
                color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            model.gitBranch?.let { branch ->
                // Spoken as shown: the escaped name, never the raw one.
                val label = stringResource(R.string.code_git_branch, com.usesenko.app.code.senko.cards.CodeVisibleText.plain(branch))
                Row(Modifier.semantics(mergeDescendants = true) { contentDescription = label }, verticalAlignment = Alignment.CenterVertically) {
                    Icon(ImageVector.vectorResource(R.drawable.ic_code_branch), null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.width(SenkoSpace.s4))
                    // The repository's name for it: plain, hidden characters as escapes, left to right.
                    Text(com.usesenko.app.code.senko.cards.CodeVisibleText.plain(branch),
                        style = SenkoType.caption.copy(textDirection = androidx.compose.ui.text.style.TextDirection.Ltr),
                        color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
    val actions: @Composable () -> Unit = {
        SenkoCircleButton(Icons.Outlined.FindInPage, stringResource(R.string.code_go_to_file), { commands.quickOpen = true },
            Modifier.testTag("code.workspace.quickOpen"), enabled = model.session != null)
        if (wide) SenkoCircleButton(Icons.Outlined.Search, stringResource(R.string.code_search_title), { commands.run(CodeCommandID.PROJECT_SEARCH) },
            Modifier.testTag("code.workspace.search"), enabled = model.session != null)
        CodeMoreMenu(model, commands, wide, onOpenTerminal, Modifier)
    }
    if (bookLeft == null) {
        SenkoNavigationBar(title = heading, insetTop = false, navigationIcon = close) { actions() }
    } else {
        // Keep the heading and actions on opposite sides of a physical hinge.
        Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16), verticalAlignment = Alignment.CenterVertically) {
            close()
            Box(Modifier.width((bookLeft.dp - SenkoSpace.s16 - SenkoControl.hitArea).coerceAtLeast(SenkoSpace.s0)),
                contentAlignment = Alignment.Center) { heading() }
            Spacer(Modifier.weight(1f))
            actions()
        }
    }
}

/** ⋯: the command palette, project search (the phone's bar has no Search) and the Terminal. */
@Composable
// style: exception (Style composition: composes SenkoCircleButton and a SenkoMenu with its rows; draws no control look of its own)
private fun CodeMoreMenu(model: CodeWorkspaceModel, commands: CodeCommands, wide: Boolean, onOpenTerminal: () -> Unit, modifier: Modifier) {
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        SenkoCircleButton(Icons.Outlined.MoreHoriz, stringResource(R.string.code_more), { open = true }, Modifier.testTag("code.workspace.more"),
            enabled = model.session != null)
        SenkoMenu(open, { open = false }, alignEnd = true) {
            SenkoMenuItem(
                stringResource(R.string.code_cmd_command_palette),
                onClick = { open = false; commands.run(CodeCommandID.COMMAND_PALETTE) },
                modifier = Modifier.testTag("code.workspace.more.palette"),
                icon = Icons.Outlined.KeyboardCommandKey,
            )
            if (!wide) SenkoMenuItem(
                stringResource(R.string.code_cmd_project_search),
                onClick = { open = false; commands.run(CodeCommandID.PROJECT_SEARCH) },
                modifier = Modifier.testTag("code.workspace.more.search"),
                icon = Icons.Outlined.Search,
            )
            SenkoMenuItem(
                stringResource(R.string.code_open_terminal),
                onClick = { open = false; onOpenTerminal() },
                modifier = Modifier.testTag("code.workspace.more.terminal"),
                icon = Icons.Outlined.Terminal,
            )
        }
    }
}

/**
 * The Code column for the active tab: its notice ([CodeEditorBanner]), the editor (or, for a binary file, an empty
 * state), and the status line. iOS twin: Code/UI/CodeEditorView.swift.
 */
@Composable
fun CodeEditorPane(model: CodeWorkspaceModel, modifier: Modifier = Modifier, find: CodeFindModel? = null, onServer: () -> Unit = {},
                   onProblems: () -> Unit = { model.problemsShown = !model.problemsShown }) {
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
                val binary = tab.kind == CodeFileKind.BINARY
                CodeStatusLine(
                    language = if (binary) stringResource(R.string.code_editor_binary)
                    else languageName(tab.language) ?: stringResource(R.string.code_editor_plain_text),
                    caret = if (binary) null else tab.selections.firstOrNull()?.head,
                    readOnly = tab.kind == CodeFileKind.READ_ONLY,
                    state = when {
                        tab.kind != CodeFileKind.TEXT -> CodeSaveState.NONE
                        tab.notice == CodeNotice.DiskChanged || tab.notice == CodeNotice.DeletedOnDisk ||
                            tab.notice == CodeNotice.LinkInPath -> CodeSaveState.NOT_SAVED
                        tab.dirty -> CodeSaveState.EDITED
                        else -> CodeSaveState.SAVED
                    },
                    server = if (binary) null else model.language?.status(tab.language),
                    onServer = onServer,
                    problems = if (model.language != null) model.diagnostics.counts else null,
                    onProblems = onProblems,
                )
            }
            model.loading -> Box(Modifier.fillMaxSize().testTag("code.editor.loading"), contentAlignment = Alignment.Center) {
                SenkoSpinner()
            }
            else -> SenkoEmptyState(stringResource(R.string.code_editor_no_file_title), stringResource(R.string.code_editor_no_file_message),
                Icons.Outlined.Description, Modifier.testTag("code.editor.empty")) {}
        }
    }
}
