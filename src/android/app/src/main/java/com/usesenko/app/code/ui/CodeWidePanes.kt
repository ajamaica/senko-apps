package com.usesenko.app.code.ui

import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodePhoneTab
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.ViewSidebar
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeColumns
import com.usesenko.app.code.core.CodeFold
import com.usesenko.app.code.core.CodeLayout
import com.usesenko.app.code.core.CodeRect
import com.usesenko.app.code.core.CodeSearchMatch
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.direction.readingDelta
import com.usesenko.app.ui.editor.EditorPanelTab
import com.usesenko.app.code.senko.CodeSenkoLoading
import com.usesenko.app.code.senko.CodeSenkoScreen
import com.usesenko.app.ui.editor.EditorPanelTabs

/**
 * The wide layout (tablets, an unfolded foldable): Files (or project search, until it closes) | the middle column (Code
 * with the collapsed terminal slot under it, Git or Run; the replace preview while it is open) | Senko. Widths come from
 * [CodeLayout.columns]; the dividers drag (48 dp targets) and save to the project's pane widths. A book fold (in window
 * dp, [fold]) keeps every pane and divider off it: Files fills the side before it. iOS twin: Code/UI/CodeWidePanes.swift.
 */
@Composable
fun CodeWidePanes(model: CodeWorkspaceModel, commands: CodeCommands, fold: CodeFold?, onOpenMatch: (CodeSearchMatch) -> Unit,
                  onOpenTerminal: () -> Unit, modifier: Modifier = Modifier) {
    var origin by remember { mutableStateOf(Offset.Zero) }
    val density = LocalDensity.current
    BoxWithConstraints(modifier.fillMaxSize().onGloballyPositioned { origin = it.positionInWindow() }) {
        val width = maxWidth.value
        val local = fold?.let {
            val dx = with(density) { origin.x.toDp().value }
            val dy = with(density) { origin.y.toDp().value }
            it.copy(rect = CodeRect(it.rect.left - dx, it.rect.top - dy, it.rect.right - dx, it.rect.bottom - dy))
        }
        val search = commands.search
        val searching = search.shown
        val panes = model.panes
        val columns = CodeLayout.columns(width, filesOpen = !panes.filesHidden || searching, files = panes.files?.toFloat(),
            senko = panes.senko?.toFloat(), fold = local)
        LaunchedEffect(columns.senkoInMiddle) { model.senkoInMiddle = columns.senkoInMiddle }
        Row(Modifier.fillMaxSize()) {
            Box(Modifier.width(columns.files.coerceAtLeast(0f).dp).fillMaxHeight().clipToBounds()) { Leading(model, commands, searching, onOpenMatch) }
            if (columns.filesDrags && !searching) {
                CodePaneDivider("code.pane.divider.files", columns.files, CodeLayout.FILES_MIN..CodeLayout.FILES_MAX, growsTowardEnd = true) {
                    model.panes = model.panes.copy(files = it.toDouble())
                }
            } else Gap(columns.filesGap)
            Box(Modifier.width(columns.editor.coerceAtLeast(0f).dp).fillMaxHeight().clipToBounds()) {
                Middle(model, commands, columns, onOpenTerminal)
            }
            if (columns.senko > 0) {
                if (columns.senkoDrags) {
                    CodePaneDivider("code.pane.divider.senko", columns.senko, CodeLayout.SENKO_MIN..maxOf(CodeLayout.SENKO_MIN, kotlin.math.floor(width / 2)),
                        growsTowardEnd = false) { model.panes = model.panes.copy(senko = it.toDouble()) }
                } else Gap(columns.senkoGap)
                // The panel's own header (Senko mark, title, context line, model) is the column's header.
                Box(Modifier.width(columns.senko.dp).fillMaxHeight().clipToBounds()) {
                    model.senko?.let { CodeSenkoScreen(it) } ?: CodeSenkoLoading()
                }
            }
        }
    }
}

/** Project search while it shows; else Files, or the strip with Show files while Files is hidden. */
@Composable
private fun Leading(model: CodeWorkspaceModel, commands: CodeCommands, searching: Boolean, onOpenMatch: (CodeSearchMatch) -> Unit) {
    val search = commands.search
    when {
        searching -> Column(Modifier.fillMaxSize()) {
            CodePaneHeader(stringResource(R.string.code_search_title), Icons.Outlined.Search) {
                com.usesenko.app.ui.components.SenkoCloseButton({ search.hide() }, Modifier.testTag("code.search.close"),
                    description = stringResource(R.string.code_search_close))
            }
            CodeSearchPane(search, onOpen = onOpenMatch, onClose = { search.hide() }, Modifier.weight(1f))
        }
        model.panes.filesHidden -> Column(Modifier.fillMaxSize().padding(top = 4.dp)) {
            SenkoCircleButton(Icons.Outlined.ViewSidebar, stringResource(R.string.code_files_show), { model.panes = model.panes.copy(filesHidden = false) },
                Modifier.testTag("code.files.expand"))
        }
        else -> Column(Modifier.fillMaxSize()) {
            CodePaneHeader(stringResource(R.string.code_tab_files), Icons.Outlined.Folder) {
                SenkoCircleButton(Icons.Outlined.ViewSidebar, stringResource(R.string.code_files_hide), { model.panes = model.panes.copy(filesHidden = true) },
                    Modifier.testTag("code.files.collapse"))
            }
            CodeFileTree(model, onSearch = { commands.run(com.usesenko.app.code.core.CodeCommandID.PROJECT_SEARCH) },
                onOpened = { model.phoneTab = CodePhoneTab.CODE }, Modifier.weight(1f))
        }
    }
}

/** Code, Git or Run (Senko too when its column doesn't fit); the replace preview while it is open. */
@Composable
private fun Middle(model: CodeWorkspaceModel, commands: CodeCommands, columns: CodeColumns, onOpenTerminal: () -> Unit) {
    val search = commands.search
    val plan = search.plan
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        if (plan != null) {
            CodePaneHeader(stringResource(R.string.code_replace_preview), Icons.Outlined.FindReplace) {
                SenkoCircleButton(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.code_replace_back), { search.cancelPreview() },
                    Modifier.testTag("code.replace.back"), enabled = !search.applying)
            }
            CodeReplacePreview(search, plan, Modifier.weight(1f))
            return@Column
        }
        val tabs = codeMiddleTabs(columns.senkoInMiddle)
        val shown = com.usesenko.app.code.core.CodeLayout.middle(model.phoneTab, columns.senkoInMiddle)
        EditorPanelTabs(tabs, tabs.first { it.tab == shown }, onSelect = { model.phoneTab = it.tab },
            Modifier.padding(horizontal = 10.dp, vertical = 6.dp))
        when (shown) {
            CodePhoneTab.GIT -> model.git?.let { com.usesenko.app.code.git.CodeGitTab(it, Modifier.weight(1f)) } ?: CodeGitPane(model.gitBranch, Modifier.weight(1f))
            CodePhoneTab.RUN -> model.run?.let { com.usesenko.app.code.run.CodeRunTab(it, onOpenTerminal, Modifier.weight(1f)) } ?: CodeRunPane(onOpenTerminal, Modifier.weight(1f))
            CodePhoneTab.SENKO -> model.senko?.let { CodeSenkoScreen(it, Modifier.weight(1f)) } ?: CodeSenkoLoading(Modifier.weight(1f))
            CodePhoneTab.CODE, CodePhoneTab.FILES -> {
                if (model.tabs.isNotEmpty() || model.peek != null) CodeTabStrip(model)
                if (!model.peekShown) model.active?.let { tab ->
                    CodeBreadcrumb(tab.path, onReveal = { path ->
                        model.panes = model.panes.copy(filesHidden = false)
                        model.tree.reveal(path)
                    })
                }
                CodeEditorPane(model, Modifier.weight(1f), find = commands.find, onServer = { commands.run(CodeCommandID.LANGUAGE_SERVER) })
                // Problems: a panel over the terminal slot, opened by the slot's toggle or the status line's counts.
                if (model.problemsShown && model.language != null) CodeProblemsPanel(model, onClose = { model.problemsShown = false })
                CodeTerminalSlot(onOpenTerminal, problems = if (model.language != null) ({ CodeProblemsToggle(model) }) else null)
            }
        }
        // Senko is a tab of this column and another tab shows: the bar that takes the person to the request.
        val senko = model.senko
        val request = senko?.agentTools?.broker?.current?.collectAsState()?.value
        if (columns.senkoInMiddle && shown != CodePhoneTab.SENKO && senko != null && request != null) {
            com.usesenko.app.code.senko.cards.CodeApprovalBanner(request, onReview = {
                model.phoneTab = CodePhoneTab.SENKO
                senko.reviewApproval()
            })
        }
    }
}

/** A tab of the wide middle column ([EditorPanelTabs]): Code, Git, Run, and Senko when its column doesn't fit. */
data class CodeMiddleTab(val tab: CodePhoneTab, override val titleRes: Int, override val icon: ImageVector, override val tag: String,
                         override val senkoMark: Boolean = false) : EditorPanelTab

@Composable
private fun codeMiddleTabs(senkoInMiddle: Boolean): List<CodeMiddleTab> {
    val branch = ImageVector.vectorResource(R.drawable.ic_code_branch)
    val mark = ImageVector.vectorResource(R.drawable.senko_mark)
    return buildList {
        add(CodeMiddleTab(CodePhoneTab.CODE, R.string.code_title, Icons.Outlined.Code, "code.pane.code"))
        add(CodeMiddleTab(CodePhoneTab.GIT, R.string.code_tab_git, branch, "code.pane.git"))
        add(CodeMiddleTab(CodePhoneTab.RUN, R.string.code_tab_run, Icons.Outlined.PlayArrow, "code.pane.run"))
        if (senkoInMiddle) add(CodeMiddleTab(CodePhoneTab.SENKO, R.string.code_tab_senko, mark, "code.pane.senko", senkoMark = true))
    }
}

/** The line where a fold or a divider that doesn't drag sits: the fold's width of background, or a 1 dp line. */
@Composable
private fun Gap(width: Float) {
    if (width > CodeLayout.DIVIDER) Spacer(Modifier.width(width.dp).fillMaxHeight())
    else Box(Modifier.width(1.dp).fillMaxHeight().background(MaterialTheme.colorScheme.outlineVariant))
}

/**
 * A 1 dp line between two wide panes with a 48 dp touch target centred on it. Dragging moves it: toward the end widens
 * the pane it sizes when [growsTowardEnd] (Files), toward the start otherwise (Senko); right-to-left mirrors both.
 * TalkBack adjusts it as a slider. iOS twin: CodePaneDivider.swift.
 */
@Composable
private fun CodePaneDivider(tag: String, width: Float, range: ClosedFloatingPointRange<Float>, growsTowardEnd: Boolean, onWidth: (Float) -> Unit) {
    val density = LocalDensity.current
    val direction = LocalLayoutDirection.current
    val current by rememberUpdatedState(width)
    val set by rememberUpdatedState(onWidth)
    var dragged by remember { mutableStateOf<Float?>(null) }
    val label = stringResource(R.string.code_pane_resize)
    Box(Modifier.width(1.dp).fillMaxHeight().zIndex(1f).background(MaterialTheme.colorScheme.outlineVariant)) {
        Box(Modifier.wrapContentWidth(unbounded = true).requiredWidth(CodeLayout.DIVIDER_TARGET.dp).fillMaxHeight()
            .draggable(rememberDraggableState { deltaPx ->
                val delta = with(density) { deltaPx.toDp().value }
                val towardEnd = readingDelta(delta, direction)
                val next = ((dragged ?: current) + if (growsTowardEnd) towardEnd else -towardEnd)
                dragged = next
                set(next.coerceIn(range))
            }, Orientation.Horizontal, onDragStopped = { dragged = null })
            .semantics {
                contentDescription = label
                progressBarRangeInfo = ProgressBarRangeInfo(current, range)
                setProgress { value -> set(value.coerceIn(range)); true }
            }
            .testTag(tag))
    }
}
