package com.usesenko.app.code.git

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.DoNotDisturbOn
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.core.CodeSyntaxPalette
import com.usesenko.app.code.senko.cards.CodeDiffColors
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.code.ui.CodeSecondaryAction
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.launch

/**
 * A merge's conflicts, file by file: both versions, then Take mine, Take theirs, Edit in Code (the file in the editor, to
 * settle by hand) and Mark resolved (the folder's copy, refused while conflict markers remain); and Abort merge, which
 * asks first. The texts are the repository's, drawn plain. When the last one is settled the sheet closes and the merge
 * commit waits in the Git tab. iOS twin: Code/Git/CodeConflictView.swift.
 */
@Composable
internal fun CodeConflictView(git: CodeGitModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var abortAsk by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { git.refresh() }
    SenkoSheetScaffold(stringResource(R.string.code_git_conflicts), "code.git.conflicts.close", onDismiss, footer = {
        CodeSecondaryAction(stringResource(R.string.code_git_abort_merge), Icons.Outlined.DoNotDisturbOn, { abortAsk = true }, "code.git.abortMerge",
            enabled = !git.busy)
    }) {
        Column(Modifier.fillMaxWidth().testTag("code.git.conflicts"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(stringResource(R.string.code_git_conflicts_note), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            CodeGitNotices(git, showsMerging = false)
            git.conflicts.forEach { ConflictCard(git, it) }
        }
    }
    if (abortAsk) CodeAbortMergeDialog(onAbort = {
        abortAsk = false
        scope.launch {
            git.abortMerge()
            onDismiss()
        }
    }, onCancel = { abortAsk = false })
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ConflictCard(git: CodeGitModel, conflict: GitConflict) {
    val scope = rememberCoroutineScope()
    val tag = "code.git.conflict.${conflict.path}"
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().senkoCard().padding(SenkoSpace.s12).testTag(tag), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
        CodeLeftToRight {
            Text(CodeVisibleText.plain(conflict.path), style = MaterialTheme.typography.titleSmall.copy(fontFamily = FontFamily.Monospace).leftToRight(),
                color = colors.onSurface, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (conflict.binary || conflict.truncated) {
            Text(stringResource(R.string.code_git_not_text), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        } else {
            Side(stringResource(R.string.code_git_mine), if (conflict.present.ours) conflict.ours else null)
            Side(stringResource(R.string.code_git_theirs), if (conflict.present.theirs) conflict.theirs else null)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            CodeOutlinedAction(stringResource(R.string.code_git_take_mine), Icons.AutoMirrored.Outlined.ArrowBack,
                { scope.launch { git.resolve(conflict.path, ConflictTake.OURS) } }, "$tag.ours", enabled = !git.busy)
            CodeOutlinedAction(stringResource(R.string.code_git_take_theirs), Icons.AutoMirrored.Outlined.ArrowForward,
                { scope.launch { git.resolve(conflict.path, ConflictTake.THEIRS) } }, "$tag.theirs", enabled = !git.busy)
            if (!conflict.binary) CodeOutlinedAction(stringResource(R.string.code_git_edit_in_code), Icons.Outlined.Code,
                { scope.launch { git.edit(conflict.path) } }, "$tag.edit", enabled = !git.busy)
            CodeOutlinedAction(stringResource(R.string.code_git_mark_resolved), Icons.Outlined.TaskAlt,
                { scope.launch { git.resolve(conflict.path, ConflictTake.WORKING) } }, "$tag.resolved", enabled = !git.busy)
        }
    }
}

/** One version's first lines (a side that deleted the file says so). */
@Composable
private fun Side(title: String, text: String?) {
    val dark = CodeDiffColors.dark()
    val palette = CodeSyntaxPalette.shared(LocalContext.current)
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (text == null) {
            Text(stringResource(R.string.code_git_deleted), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            val lines = text.split('\n').take(8).joinToString("\n") { CodeVisibleText.plain(it) }
            CodeLeftToRight {
                // style: exception (Markdown and code: a version's first lines of code on the syntax palette's background)
                Text(lines, Modifier.fillMaxWidth().background(palette.background.of(dark), RoundedCornerShape(8.dp)).padding(8.dp),
                    // style: exception (Markdown and code: the code's own monospaced 12 face, as the diff draws it)
                    fontFamily = FontFamily.Monospace, fontSize = 12.sp, color = palette.text.of(dark),
                    style = MaterialTheme.typography.bodySmall.leftToRight())
            }
        }
    }
}
