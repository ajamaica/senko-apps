package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeColumns
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeLayout
import com.usesenko.app.code.core.CodeSearchMatch
import com.usesenko.app.code.senko.CodeApprovalRequest
import com.usesenko.app.code.senko.CodeSenkoLoading
import com.usesenko.app.code.senko.CodeSenkoScreen
import com.usesenko.app.code.senko.cards.CodeApprovalBanner
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.direction.readingDelta
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoSpace

// What a wide window (a tablet, an unfolded foldable) has around the stage in the studio shell (docs/design/senko-style.md,
// "Studio app shell"): Files' pane, the panels under the editor, Senko's column and the foot of the mode column. Widths come
// from [CodeLayout.studioColumns]; the dividers drag (48 dp targets) and save to the project's pane widths. A book fold keeps
// every pane and divider off it. The stage itself is [CodeStageView]. iOS twin: Code/UI/CodeWidePanes.swift.

/** The pane beside the stage: Files, or project search until it closes; then its divider. */
@Composable
internal fun CodeFilesPane(commands: CodeCommands, pane: CodeStage, columns: CodeColumns, onOpenMatch: (CodeSearchMatch) -> Unit) {
    val model = commands.model
    Row(Modifier.fillMaxHeight()) {
        Column(Modifier.width(columns.files.coerceAtLeast(0f).dp).fillMaxHeight().clipToBounds()) {
            CodeStageBar(commands, pane, onOpenTerminal = {})
            Box(Modifier.weight(1f)) { CodeStageView(commands, pane, onOpenMatch, onOpenTerminal = {}) }
        }
        if (columns.filesDrags && pane == CodeStage.FILES) {
            CodePaneDivider("code.pane.divider.files", columns.files, CodeLayout.FILES_MIN..CodeLayout.FILES_MAX, growsTowardEnd = true) {
                model.panes = model.panes.copy(files = it.toDouble())
            }
        } else Gap(columns.filesGap)
    }
}

/**
 * Senko's column, after its divider; blank paper where only the page after a book fold is left for it and Senko is closed.
 * [width]: what the panes share, for the most the column can take.
 */
@Composable
internal fun CodeSenkoColumn(model: CodeWorkspaceModel, columns: CodeColumns, width: Float) {
    Row(Modifier.fillMaxSize()) {
        if (columns.senkoDrags) {
            CodePaneDivider("code.pane.divider.senko", columns.senko, CodeLayout.SENKO_MIN..maxOf(CodeLayout.SENKO_MIN, kotlin.math.floor(width / 2)),
                growsTowardEnd = false) { model.panes = model.panes.copy(senko = it.toDouble()) }
        } else Gap(columns.senkoGap)
        Box(Modifier.weight(1f).fillMaxHeight().clipToBounds()) {
            // The panel's own header (Senko mark, title, context line, model) is the column's header.
            if (model.senkoOpen) model.senko?.let { CodeSenkoScreen(it) } ?: CodeSenkoLoading()
        }
    }
}

/**
 * Under the stage: the bar that takes the person to a request while Senko is away, then with the editor Problems, while it is
 * open, and the terminal's slot, which has its toggle. Problems gives way in a short window.
 */
@Composable
internal fun CodeWideWorkspace(commands: CodeCommands, request: CodeApprovalRequest?, onOpenTerminal: () -> Unit) {
    val model = commands.model
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background)) {
        if (request != null) CodeApprovalBanner(request, onReview = commands::showApproval)
        if (commands.editorShows) {
            if (model.problemsShown && model.language != null) CodeProblemsPanel(model, onClose = { model.problemsShown = false }, Modifier.weight(1f, fill = false))
            CodeTerminalSlot(onOpenTerminal, problems = if (model.language != null) ({ CodeProblemsToggle(model) }) else null)
        }
    }
}

/**
 * The foot of the mode column: Search while the Files pane, whose bar has it, is hidden, and Go to file while the stage has no
 * file tabs, whose bar has it. Never a second place for either.
 */
@Composable
internal fun CodeColumnFoot(commands: CodeCommands) {
    val open = commands.model.session != null
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        HorizontalDivider(thickness = SenkoBorder.regular, color = MaterialTheme.colorScheme.outlineVariant)
        Column(Modifier.padding(vertical = SenkoSpace.s4)) {
            if (!commands.editorShows) SenkoIconButton(Icons.Outlined.FindInPage, stringResource(R.string.code_go_to_file),
                { commands.run(CodeCommandID.QUICK_OPEN) }, enabled = open, modifier = Modifier.testTag("code.workspace.quickOpen"))
            if (commands.pane == null) SenkoIconButton(Icons.Outlined.Search, stringResource(R.string.code_search_title),
                { commands.run(CodeCommandID.PROJECT_SEARCH) }, enabled = open, modifier = Modifier.testTag("code.files.search"))
        }
    }
}

/** Whether the mode column has a foot ([CodeColumnFoot]). */
internal val CodeCommands.hasColumnFoot: Boolean get() = pane == null || !editorShows

/** The line where a fold or a divider that doesn't drag sits: the fold's width of background, or a 1 dp line. */
@Composable
private fun Gap(width: Float) {
    if (width <= 0f) return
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
