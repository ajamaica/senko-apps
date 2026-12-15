package com.usesenko.app.code.git

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AddCircleOutline
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material.icons.outlined.Unarchive
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

/**
 * Staged and unstaged files, each with its status badge and Stage or Unstage; a row opens its diff. Paths are the
 * repository's, drawn plain and left to right. iOS twin: Code/Git/CodeChangesList.swift.
 */
@Composable
internal fun CodeChangesList(git: CodeGitModel) {
    val status = git.status ?: return
    val scope = rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (status.files.isEmpty()) {
            CodeGitCard(Icons.Outlined.TaskAlt, stringResource(R.string.code_git_clean), emptyList(), "code.git.clean") {}
        }
        if (status.staged.isNotEmpty()) {
            CodeGitSectionHeader(stringResource(R.string.code_git_staged)) {
                CodeOutlinedAction(stringResource(R.string.code_git_unstage_all), Icons.Outlined.RemoveCircleOutline,
                    { scope.launch { git.unstageAll() } }, "code.git.unstageAll", enabled = !git.busy)
            }
            CodeGitFileRows("code.git.staged", status.staged) { ChangeRow(git, it, staged = true) }
        }
        if (status.unstaged.isNotEmpty()) {
            CodeGitSectionHeader(stringResource(R.string.code_git_changes)) {
                StashMenu(git)
                CodeOutlinedAction(stringResource(R.string.code_git_stage_all), Icons.Outlined.AddCircleOutline,
                    { scope.launch { git.stageAll() } }, "code.git.stageAll", enabled = !git.busy)
            }
            CodeGitFileRows("code.git.changes", status.unstaged) { ChangeRow(git, it, staged = false) }
        }
        if (status.truncated) Text(stringResource(R.string.code_git_truncated), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * A change list's rows: all at once while short; past [LAZY_ROWS] (the status lists up to 5,000 files) a lazy list of its
 * own height, so only the rows on screen are composed.
 */
@Composable
private fun CodeGitFileRows(tag: String, files: List<GitFileStatus>, row: @Composable (GitFileStatus) -> Unit) {
    if (files.size <= LAZY_ROWS) return CodeGitRows(tag) { files.forEach { row(it) } }
    androidx.compose.foundation.lazy.LazyColumn(Modifier.fillMaxWidth().height(480.dp).senkoCard().testTag(tag)) {
        items(files.size, key = { files[it].path }) { row(files[it]) }
    }
}

/** Rows past this many render lazily. */
internal const val LAZY_ROWS = 100

/** Rows on one surface card with hairlines between them. */
@Composable
internal fun CodeGitRows(tag: String, rows: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().senkoCard().testTag(tag)) { rows() }
}

@OptIn(ExperimentalComposeUiApi::class)
@Composable
// style: exception (Style composition: composes the Code secondary action opening a SenkoMenu with its rows; draws no control look of its own)
private fun StashMenu(git: CodeGitModel) {
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    Box {
        CodeOutlinedAction(stringResource(R.string.code_git_stash), Icons.Outlined.Archive, { open = true }, "code.git.stash",
            enabled = !git.busy && git.status?.merging != true)
        SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }) {
            SenkoMenuItem(
                stringResource(R.string.code_git_stash_changes),
                onClick = { open = false; scope.launch { git.stash(StashOp.Push(null, includeUntracked = false)) } },
                modifier = Modifier.testTag("code.git.stash.push"),
                icon = Icons.Outlined.Archive,
            )
            SenkoMenuItem(
                stringResource(R.string.code_git_stash_untracked),
                onClick = { open = false; scope.launch { git.stash(StashOp.Push(null, includeUntracked = true)) } },
                modifier = Modifier.testTag("code.git.stash.pushUntracked"),
                icon = Icons.Outlined.Inventory2,
            )
        }
    }
}

@Composable
private fun ChangeRow(git: CodeGitModel, file: GitFileStatus, staged: Boolean) {
    val scope = rememberCoroutineScope()
    val change = if (staged) file.index else file.worktree
    val tag = (if (staged) "code.git.staged." else "code.git.file.") + file.path
    val shown = CodeVisibleText.plain(file.path)
    val spoken = shown + ", " + stringResource(codeGitChangeName(change))
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(start = 12.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        CodeLeftToRight {
            Row(Modifier.weight(1f).heightIn(min = 48.dp).clickable(role = Role.Button) { scope.launch { git.openDiff(file.path, staged) } }
                .semantics(mergeDescendants = true) { contentDescription = spoken }.testTag(tag), verticalAlignment = Alignment.CenterVertically) {
                CodeGitChangeBadge(change)
                Spacer(Modifier.width(SenkoSpace.s10))
                Text(shown, style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace).leftToRight(),
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Spacer(Modifier.width(8.dp))
        CodeOutlinedAction(stringResource(if (staged) R.string.code_git_unstage else R.string.code_git_stage),
            if (staged) Icons.Outlined.RemoveCircleOutline else Icons.Outlined.AddCircleOutline,
            { scope.launch { if (staged) git.unstage(file.path) else git.stage(file.path) } }, tag + if (staged) ".unstage" else ".stage",
            enabled = !git.busy)
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant, thickness = 0.5.dp)
}

/** A file's change as git's letter (M, A, D, R, T, U for new); the row says its name aloud. */
@Composable
internal fun CodeGitChangeBadge(change: GitChange) {
    val colors = MaterialTheme.colorScheme
    Box(Modifier.size(24.dp).background(colors.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm)), contentAlignment = Alignment.Center) {
        Text(codeGitChangeLetter(change), style = SenkoType.emphasis(SenkoType.caption).copy(fontFamily = FontFamily.Monospace),
            color = if (change == GitChange.DELETED) colors.error else colors.primary)
    }
}

internal fun codeGitChangeLetter(change: GitChange): String = when (change) {
    GitChange.ADDED -> "A"
    GitChange.MODIFIED, GitChange.NONE -> "M"
    GitChange.DELETED -> "D"
    GitChange.RENAMED -> "R"
    GitChange.TYPECHANGE -> "T"
    GitChange.UNTRACKED -> "U"
}

internal fun codeGitChangeName(change: GitChange): Int = when (change) {
    GitChange.ADDED -> R.string.code_git_added
    GitChange.MODIFIED, GitChange.NONE -> R.string.code_git_modified
    GitChange.DELETED -> R.string.code_git_deleted
    GitChange.RENAMED -> R.string.code_git_renamed
    GitChange.TYPECHANGE -> R.string.code_git_type_changed
    GitChange.UNTRACKED -> R.string.code_git_new
}

/** The stash's entries, newest first; each opens Apply, Apply and remove, and Remove. */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun CodeStashList(git: CodeGitModel) {
    if (git.stashes.isEmpty()) return
    val scope = rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        CodeGitSectionHeader(stringResource(R.string.code_git_stashes))
        git.stashes.forEach { entry ->
            var open by remember { mutableStateOf(false) }
            Box {
                Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).senkoCard()
                    .clickable(enabled = !git.busy, role = Role.Button) { open = true }
                    .padding(horizontal = 12.dp).testTag("code.git.stash.${entry.index}"), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Inventory2, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.width(SenkoSpace.s10))
                    CodeLeftToRight {
                        Text(CodeVisibleText.plain(entry.message), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium.leftToRight(),
                            color = MaterialTheme.colorScheme.onSurface, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    Icon(Icons.Outlined.MoreHoriz, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }) {
                    SenkoMenuItem(
                        stringResource(R.string.code_git_apply),
                        onClick = { open = false; scope.launch { git.stash(StashOp.Apply(entry.index)) } },
                        modifier = Modifier.testTag("code.git.stash.${entry.index}.apply"),
                        icon = Icons.Outlined.Unarchive,
                    )
                    SenkoMenuItem(
                        stringResource(R.string.code_git_apply_remove),
                        onClick = { open = false; scope.launch { git.stash(StashOp.Pop(entry.index)) } },
                        modifier = Modifier.testTag("code.git.stash.${entry.index}.pop"),
                        icon = Icons.Outlined.Unarchive,
                    )
                    SenkoMenuItem(
                        stringResource(R.string.code_git_remove),
                        onClick = { open = false; scope.launch { git.stash(StashOp.Drop(entry.index)) } },
                        modifier = Modifier.testTag("code.git.stash.${entry.index}.drop"),
                        icon = Icons.Outlined.Delete,
                        tone = SenkoMenuTone.Destructive,
                    )
                }
            }
        }
    }
}

