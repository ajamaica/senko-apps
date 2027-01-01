package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeDiagnostic
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodeUntrustedText
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.launch

/** "Error on line 41": Senko's own words for a diagnostic on the chip (never the server's text). */
internal fun CodeDiagnostic.chipLabel(context: android.content.Context): String = context.getString(when (severity) {
    CodeDiagnostic.Severity.ERROR -> R.string.code_diagnostic_error_line
    CodeDiagnostic.Severity.WARNING -> R.string.code_diagnostic_warning_line
    else -> R.string.code_diagnostic_note_line
}, start.line + 1)

/**
 * Problems: the open files' diagnostics, grouped by file (files with errors first, then tab order), each file's worst
 * first. A row shows its severity's icon, the message (plain, three lines) and "Ln x, Col y · source code"; a tap closes
 * the sheet and puts the caret at the problem (its file opened if needed); "Ask Senko to fix" (the ember Senko mark)
 * puts it on Senko's chip and shows Senko. Ids `code.problems`, `.list`, `.file.<i>`, `.row.<n>`, `.ask.<n>`, `.empty`,
 * `.truncated`. iOS twin: Code/UI/CodeProblemsPanel.swift.
 */
@Composable
fun CodeProblemsList(model: CodeWorkspaceModel, onDone: () -> Unit, modifier: Modifier = Modifier) {
    val groups = model.diagnostics.groups
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    if (groups.isEmpty()) {
        SenkoEmptyState(stringResource(R.string.code_problems_empty_title), stringResource(R.string.code_problems_empty_message),
            Icons.Outlined.CheckCircle, modifier.testTag("code.problems.empty")) {}
        return
    }
    val goLabel = stringResource(R.string.code_problems_go)
    val askLabel = stringResource(R.string.code_problems_ask)
    LazyColumn(modifier.fillMaxWidth().testTag("code.problems.list")) {
        var number = 0
        groups.forEachIndexed { fileIndex, group ->
            item(key = "file:${group.path}") {
                Text(CodeVisibleText.isolatingRightToLeft(CodeVisibleText.plain(group.path)), Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp)
                    .semantics { heading() }.testTag("code.problems.file.$fileIndex"),
                    style = MaterialTheme.typography.labelLarge.copy(textDirection = TextDirection.Ltr),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            val first = number
            number += group.items.size
            items(group.items.size, key = { "row:${group.path}:$it" }) { offset ->
                val index = first + offset
                val diagnostic = group.items[offset]
                val go = {
                    onDone()
                    scope.launch { model.jumpTo(diagnostic) }
                    Unit
                }
                val ask = {
                    onDone()
                    model.senko?.askToFix(diagnostic, diagnostic.chipLabel(context))
                    Unit
                }
                ProblemRow(index, diagnostic, go, ask, goLabel, askLabel, canAsk = model.senko != null)
            }
        }
        if (model.diagnostics.truncated) item {
            Text(stringResource(R.string.code_problems_truncated), Modifier.padding(16.dp).testTag("code.problems.truncated"),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun ProblemRow(index: Int, diagnostic: CodeDiagnostic, onGo: () -> Unit, onAsk: () -> Unit, goLabel: String, askLabel: String,
                       canAsk: Boolean) {
    val title = stringResource(diagnostic.severity.title())
    val message = CodeUntrustedText.shown(diagnostic.message, CodeUntrustedText.DIAGNOSTIC_BYTES)
    val where = stringResource(R.string.code_editor_caret, diagnostic.start.line + 1, diagnostic.start.col + 1)
    val origin = listOfNotNull(diagnostic.source, diagnostic.code).filter { it.isNotEmpty() }
        .joinToString(" ") { CodeUntrustedText.shown(it, CodeUntrustedText.SOURCE_BYTES) }
    // l10n-ok: a separator between the place and the server's name for the problem.
    val place = if (origin.isEmpty()) where else "$where · $origin"
    Column(Modifier.fillMaxWidth().clickable(onClick = onGo)
        .semantics(mergeDescendants = true) {
            contentDescription = "$title: $message, $place"
            customActions = listOfNotNull(CustomAccessibilityAction(goLabel) { onGo(); true },
                if (canAsk) CustomAccessibilityAction(askLabel) { onAsk(); true } else null)
        }
        .padding(horizontal = 16.dp, vertical = 8.dp).testTag("code.problems.row.$index")) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(diagnostic.severity.icon(), null, Modifier.size(SenkoIconSize.control).padding(top = 1.dp),
                tint = diagnostic.severity.color(MaterialTheme.colorScheme.background.luminanceDark(), MaterialTheme.colorScheme.onSurfaceVariant))
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(message, style = serverTextStyle(MaterialTheme.typography.bodyMedium), color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 3, overflow = TextOverflow.Ellipsis)
                Text(place, style = serverTextStyle(MaterialTheme.typography.bodySmall), color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (canAsk) {
            // Senko's own action: the ember Senko mark on a compact secondary action.
            SenkoActionButton(askLabel, ImageVector.vectorResource(R.drawable.senko_mark), onAsk, kind = SenkoActionKind.Secondary,
                size = SenkoActionSize.Compact, emberIcon = true, modifier = Modifier.padding(start = 28.dp).testTag("code.problems.ask.$index"))
        }
    }
    HorizontalDivider(Modifier.padding(start = 44.dp), color = MaterialTheme.colorScheme.outlineVariant)
}

/** Problems on a phone: a sheet with its title and ✕ (`code.problems.close`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeProblemsSheet(model: CodeWorkspaceModel, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }.testTag("code.problems")) {
            ProblemsHeader(onDismiss, sheet = true)
            CodeProblemsList(model, onDone = onDismiss, Modifier.weight(1f))
        }
    }
}

/** Problems on wide windows: a panel over the terminal slot, with its title and ✕, at most [PANEL_MOST] tall. */
@Composable
fun CodeProblemsPanel(model: CodeWorkspaceModel, onClose: () -> Unit, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().heightIn(max = PANEL_MOST).background(MaterialTheme.colorScheme.background).testTag("code.problems")) {
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        ProblemsHeader(onClose)
        CodeProblemsList(model, onDone = {}, Modifier.weight(1f))
    }
}

/** The most the wide panel takes from the editor. */
private val PANEL_MOST = 260.dp

@Composable
private fun ProblemsHeader(onClose: () -> Unit, sheet: Boolean = false) {
    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        // A sheet's title is the size of every other Code sheet's (Go to file, Command palette, Rename); the wide panel's
        // stays a pane header's.
        Text(stringResource(R.string.code_problems), Modifier.weight(1f).semantics { heading() },
            style = if (sheet) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleMedium)
        SenkoCloseButton(onClose, Modifier.testTag("code.problems.close"), description = stringResource(R.string.code_problems_close))
    }
}

/** The terminal slot's Problems toggle on wide windows (icon and label; with the counts when there are some). */
@Composable
fun CodeProblemsToggle(model: CodeWorkspaceModel) {
    val counts = model.diagnostics.counts
    val hint = stringResource(R.string.code_problems_opens)
    // The label and the count stay what is spoken; "Opens Problems" is the action's own description.
    SenkoActionButton(stringResource(R.string.code_problems) + if (counts.isEmpty) "" else " ${counts.total}", Icons.Outlined.WarningAmber,
        { model.problemsShown = !model.problemsShown }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, dense = true,
        modifier = Modifier.testTag("code.problems.toggle"), singleLine = true, onClickLabel = hint)
}

/**
 * The status line's counts ("2 errors, 3 warnings"), a button that opens Problems. [compact]: the icon and one number
 * (every problem), for a narrow line; the full words stay its spoken label. `code.status.problems`.
 */
@Composable
fun CodeProblemCounts(counts: CodeDiagnosticsModel.Counts, compact: Boolean, onOpen: () -> Unit) {
    val errors = pluralStringResource(R.plurals.code_problems_errors, counts.errors, counts.errors)
    val warnings = pluralStringResource(R.plurals.code_problems_warnings, counts.warnings, counts.warnings)
    val notes = pluralStringResource(R.plurals.code_problems_notes, counts.others, counts.others)
    val label = CodeDiagnosticsModel.label(counts) { severity, _ ->
        when (severity) {
            CodeDiagnostic.Severity.ERROR -> errors
            CodeDiagnostic.Severity.WARNING -> warnings
            else -> notes
        }
    } ?: return
    val worst = when {
        counts.errors > 0 -> CodeDiagnostic.Severity.ERROR
        counts.warnings > 0 -> CodeDiagnostic.Severity.WARNING
        else -> CodeDiagnostic.Severity.INFO
    }
    Row(Modifier.heightIn(min = 30.dp).clickable(onClick = onOpen)
        .semantics(mergeDescendants = true) { contentDescription = label }
        .padding(horizontal = 4.dp).testTag("code.status.problems"), verticalAlignment = Alignment.CenterVertically) {
        Icon(worst.icon(), null, Modifier.size(SenkoIconSize.inline),
            tint = worst.color(MaterialTheme.colorScheme.background.luminanceDark(), MaterialTheme.colorScheme.onSurfaceVariant))
        Spacer(Modifier.width(4.dp))
        Text(if (compact) counts.total.toString() else label, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1, softWrap = false)
    }
}

/** Problems for this layout: the phone's sheet (the wide panel is [CodeWideWorkspace]'s). */
@Composable
fun CodeProblemsHost(model: CodeWorkspaceModel) {
    if (!model.problemsShown || model.layout == CodeLayoutMode.WIDE) return
    CodeProblemsSheet(model, onDismiss = { model.problemsShown = false })
}
