package com.usesenko.app.code.git

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.automirrored.outlined.CallMerge
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.ArrowCircleDown
import androidx.compose.material.icons.outlined.ArrowCircleUp
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DoNotDisturbOn
import androidx.compose.material.icons.outlined.FastForward
import androidx.compose.material.icons.outlined.GppMaybe
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.ReportProblem
import androidx.compose.material.icons.outlined.Save
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.FileCopy
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoMenuItem

/**
 * The Git tab (the phone's Git tab and the wide middle column's Git): the branch with what is to push and pull, Pull,
 * Push and Open pull request, then notices, the changes, the commit form, stashes, history and remotes. Everything from
 * the repository is drawn through CodeVisibleText as plain text, left to right (never markdown, never a link). Leaving
 * the tab never stops a tapped fetch, pull or push (only closing the project does); on return the tab shows it running,
 * or how it ended. An SSH remote's host-key question opens the shared host-key sheet. Android has no side rail: the top actions are a row of icon-and-label
 * buttons. iOS twin: Code/Git/CodeGitTabView.swift.
 */
@Composable
fun CodeGitTab(git: CodeGitModel, modifier: Modifier = Modifier) {
    LaunchedEffect(git) { git.refresh() }
    val tapScope = rememberCoroutineScope()
    var branchPicker by remember { mutableStateOf(false) }
    var pullRequest by remember { mutableStateOf(false) }
    when (val phase = git.phase) {
        CodeGitModel.Phase.Loading -> Box(modifier.fillMaxSize().testTag("code.git.tab"), contentAlignment = Alignment.Center) { SenkoSpinner() }
        // The first read failed: why, and Retry (never a spinner that waits forever).
        CodeGitModel.Phase.Failed -> Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp).testTag("code.git.tab"),
            verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.widthIn(max = 720.dp)) { CodeGitNotices(git) }
            SenkoActionButton(stringResource(R.string.code_git_retry), Icons.Outlined.Refresh, { tapScope.launch { git.refresh() } },
                modifier = Modifier.testTag("code.git.retry"))
        }
        CodeGitModel.Phase.NotRepo -> SenkoEmptyState(stringResource(R.string.code_git_not_repo_title), stringResource(R.string.code_git_not_repo),
            ImageVector.vectorResource(R.drawable.ic_code_branch), modifier.testTag("code.git.tab")) {
            SenkoActionButton(stringResource(R.string.code_git_create_repo), Icons.Outlined.Add, { git.createRepositoryTap() },
                modifier = Modifier.testTag("code.git.create"), enabled = !git.busy)
        }
        is CodeGitModel.Phase.Unsafe -> SenkoEmptyState(stringResource(R.string.code_git_unsafe_title), stringResource(R.string.code_git_unsafe),
            Icons.Outlined.GppMaybe, modifier.testTag("code.git.tab")) { CodeGitPaths(phase.paths) }
        CodeGitModel.Phase.Ready -> Column(modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)
            .verticalScroll(rememberScrollState()).testTag("code.git.tab")) {
            Column(Modifier.fillMaxWidth().widthIn(max = 720.dp).padding(horizontal = 16.dp, vertical = 12.dp).align(Alignment.CenterHorizontally),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                CodeGitHeader(git, onBranches = { branchPicker = true }, onPullRequest = { pullRequest = true })
                CodeGitNotices(git)
                CodeChangesList(git)
                CodeCommitForm(git)
                CodeStashList(git)
                CodeHistoryView(git)
                CodeRemotesList(git)
            }
        }
    }
    if (git.diffTarget != null) CodeDiffView(git)
    if (branchPicker) CodeBranchPicker(git, onDismiss = { branchPicker = false })
    if (git.showConflicts) CodeConflictView(git, onDismiss = { git.showConflicts = false })
    git.askRemote?.let { remote -> CodeRemoteAsk(remote, git.testRemotes, onUse = { git.useRemote(it) }, onCancel = { git.cancelRemote() }) }
    // The workspace's scope runs Trust and Forget (the dialog's own ends as soon as it closes).
    git.hostKey?.let { question ->
        com.usesenko.app.code.run.CodeHostKeySheet(question, com.usesenko.app.code.run.CodeHostKeySubject.SERVER,
            onTrust = { shown -> git.hostKeyTap { trustHostKey(shown) } },
            onForget = { shown -> git.hostKeyTap { forgetHostKey(shown) } },
            onDismiss = { git.dismissHostKey() })
    }
    if (pullRequest) {
        val target = git.pullRequestTarget
        if (target == null) pullRequest = false else {
            val (owner, repo, head) = target
            val model = remember(target) {
                CodePullRequestModel(CodeGitHub.client(), owner, repo, head,
                    bases = git.branches.filter { !it.remote && it.name != head }.map { it.name }, title = git.history.firstOrNull()?.summary.orEmpty())
            }
            CodePullRequestSheet(model, onDismiss = { pullRequest = false })
        }
    }
}

/** The branch shown: its name, "Detached at …", or "No branch" before anything. */
@Composable
internal fun codeGitBranchText(status: GitStatus?): String = when {
    status?.branch != null -> CodeVisibleText.plain(status.branch)
    status?.head != null -> stringResource(R.string.code_git_detached, status.head.take(7))
    else -> stringResource(R.string.code_git_no_branch)
}

@OptIn(ExperimentalLayoutApi::class, ExperimentalComposeUiApi::class)
@Composable
private fun CodeGitHeader(git: CodeGitModel, onBranches: () -> Unit, onPullRequest: () -> Unit) {
    val status = git.status
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp),
            itemVerticalAlignment = Alignment.CenterVertically) {
            val branch = codeGitBranchText(status)
            CodeLeftToRight {
                CodeOutlinedAction(branch, ImageVector.vectorResource(R.drawable.ic_code_branch), onBranches, "code.git.branchPicker",
                    enabled = !git.busy && git.running == null)
            }
            if (status != null && status.ahead > 0) {
                SenkoBadge(pluralSafe(R.string.code_git_to_push, status.ahead), SenkoTone.Neutral, Modifier.testTag("code.git.ahead"), Icons.Outlined.ArrowUpward)
            }
            if (status != null && status.behind > 0) {
                SenkoBadge(pluralSafe(R.string.code_git_to_pull, status.behind), SenkoTone.Neutral, Modifier.testTag("code.git.behind"), Icons.Outlined.ArrowDownward)
            }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Box {
                var open by remember { mutableStateOf(false) }
                CodeOutlinedAction(stringResource(R.string.code_git_pull), Icons.Outlined.ArrowCircleDown, { open = true }, "code.git.pull",
                    enabled = git.canPull)
                SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }) {
                    SenkoMenuItem(
                        stringResource(R.string.code_git_fast_forward),
                        onClick = { open = false; git.pull(PullMode.FF) },
                        modifier = Modifier.testTag("code.git.pull.ff"),
                        icon = Icons.Outlined.FastForward,
                    )
                    SenkoMenuItem(
                        stringResource(R.string.code_git_merge),
                        onClick = { open = false; git.pull(PullMode.MERGE) },
                        modifier = Modifier.testTag("code.git.pull.merge"),
                        icon = Icons.AutoMirrored.Outlined.CallMerge,
                    )
                    SenkoMenuItem(
                        stringResource(R.string.code_git_fetch_only),
                        onClick = { open = false; git.fetch() },
                        modifier = Modifier.testTag("code.git.fetch"),
                        icon = Icons.Outlined.Refresh,
                        enabled = git.canFetch,
                    )
                }
            }
            SenkoActionButton(stringResource(R.string.code_card_push), Icons.Outlined.ArrowCircleUp, { git.push() },
                enabled = git.pushState == CodeGitModel.PushState.Ready, modifier = Modifier.testTag("code.git.push"))
            if (git.pullRequestTarget != null) {
                CodeOutlinedAction(stringResource(R.string.code_card_open_pr), Icons.AutoMirrored.Outlined.CallMerge, onPullRequest, "code.git.openPR",
                    enabled = git.running == null)
            }
        }
        git.running?.let { CodeGitProgress(it) }
        val push = git.pushState
        if (push is CodeGitModel.PushState.Blocked && git.running == null) {
            Row(Modifier.testTag("code.git.push.reason").semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Info, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(SenkoSpace.s6))
                Text(stringResource(push.reason), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/** "%1$d to push" (iOS has one string for every count, so Android does too). */
@Composable
private fun pluralSafe(id: Int, count: Int): String = stringResource(id, count)

/** A running fetch, pull or push, with its phase's count when the engine knows it. */
@Composable
private fun CodeGitProgress(running: CodeGitModel.Running) {
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s12)
        .semantics(mergeDescendants = true) {}.testTag("code.git.progress"), verticalAlignment = Alignment.CenterVertically) {
        SenkoSpinner()
        Spacer(Modifier.width(SenkoSpace.s10))
        Column {
            Text(stringResource(when (running.kind) {
                CodeGitModel.JobKind.FETCH -> R.string.code_git_fetching
                CodeGitModel.JobKind.PULL -> R.string.code_git_pulling
                CodeGitModel.JobKind.PUSH -> R.string.code_git_pushing
            }), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface)
            running.progress?.takeIf { it.total > 0 }?.let { progress ->
                Text(stringResource(R.string.code_git_progress_count, progress.done.toInt(), progress.total.toInt()),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/** Repository paths a notice names: plain, left to right, at most eight. */
@Composable
internal fun CodeGitPaths(paths: List<String>, modifier: Modifier = Modifier) {
    if (paths.isEmpty()) return
    CodeLeftToRight {
        Column(modifier.testTag("code.git.paths"), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            paths.take(8).forEach { path ->
                Text(CodeVisibleText.plain(path), style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace).leftToRight(),
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (paths.size > 8) Text(stringResource(R.string.code_git_and_more, paths.size - 8), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** The notices: a failure or what to do next, a checkout that stopped partway, a merge in progress, files an abort kept. */
@Composable
internal fun CodeGitNotices(git: CodeGitModel, showsMerging: Boolean = true) {
    val scope = rememberCoroutineScope()
    var abortAsk by remember { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        git.incomplete?.let { incomplete ->
            CodeGitCard(Icons.Outlined.ReportProblem, stringResource(if (incomplete.pull) R.string.code_git_pull_stopped else R.string.code_git_checkout_incomplete),
                incomplete.paths, "code.git.incomplete") {
                if (incomplete.pull) {
                    CodeOutlinedAction(stringResource(R.string.code_git_put_back), Icons.AutoMirrored.Outlined.Undo,
                        { scope.launch { git.finishIncomplete(back = true) } }, "code.git.incomplete.abort", enabled = !git.busy)
                } else {
                    incomplete.from?.let { from ->
                        CodeOutlinedAction(stringResource(R.string.code_git_go_back, CodeVisibleText.plain(from)), Icons.AutoMirrored.Outlined.Undo,
                            { scope.launch { git.finishIncomplete(back = true) } }, "code.git.incomplete.abort", enabled = !git.busy)
                    }
                    incomplete.to?.let { to ->
                        CodeOutlinedAction(stringResource(R.string.code_git_finish_switching, CodeVisibleText.plain(to)), Icons.Outlined.Check,
                            { scope.launch { git.finishIncomplete(back = false) } }, "code.git.incomplete.finish", enabled = !git.busy)
                    }
                }
            }
        }
        if (showsMerging && git.status?.merging == true) {
            CodeGitCard(Icons.AutoMirrored.Outlined.CallMerge,
                stringResource(if (git.conflicts.isEmpty()) R.string.code_git_merging_commit else R.string.code_git_merging_settle), emptyList(), "code.git.merging") {
                if (git.conflicts.isNotEmpty()) {
                    CodeOutlinedAction(stringResource(R.string.code_git_conflicts_count, git.conflicts.size), Icons.Outlined.WarningAmber,
                        { git.showConflicts = true }, "code.git.conflicts.open")
                }
                CodeOutlinedAction(stringResource(R.string.code_git_abort_merge), Icons.Outlined.DoNotDisturbOn, { abortAsk = true },
                    "code.git.merging.abort", enabled = !git.busy)
            }
        }
        git.notice?.let { notice ->
            CodeGitCard(Icons.Outlined.ErrorOutline, stringResource(notice.text), notice.paths, "code.git.notice.${notice.kind}") {
                if (notice.offersPull) CodeOutlinedAction(stringResource(R.string.code_git_pull), Icons.Outlined.ArrowCircleDown,
                    { git.pull(PullMode.MERGE) }, "code.git.notice.pull", enabled = git.canPull)
                if (notice.offersSaveAll) CodeOutlinedAction(stringResource(R.string.code_git_save_all), Icons.Outlined.Save,
                    { scope.launch { git.saveAllAndRetry(notice) } }, "code.git.saveAll", enabled = !git.busy)
                CodeOutlinedAction(stringResource(R.string.code_dismiss), Icons.Outlined.Close, { if (git.notice === notice) git.notice = null },
                    "code.git.notice.dismiss")
            }
        }
        if (git.kept.isNotEmpty()) {
            CodeGitCard(Icons.Outlined.FileCopy, stringResource(R.string.code_git_kept), git.kept, "code.git.kept") {
                CodeOutlinedAction(stringResource(R.string.code_dismiss), Icons.Outlined.Close, { git.dismissKept() }, "code.git.kept.dismiss")
            }
        }
    }
    if (abortAsk) CodeAbortMergeDialog(onAbort = { abortAsk = false; scope.launch { git.abortMerge() } }, onCancel = { abortAsk = false })
}

/** "Abort the merge?": Abort merge or Cancel (each with its icon), in a dialog whose buttons tests find by tag. */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
// style: exception (Style composition: composes SenkoDialog with its Cancel and destructive Abort merge actions; draws no control look of its own)
internal fun CodeAbortMergeDialog(onAbort: () -> Unit, onCancel: () -> Unit) {
    SenkoDialog(stringResource(R.string.code_git_abort_title), stringResource(R.string.code_git_abort_message), listOf(
        SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.git.abortMerge.cancel", onClick = onCancel),
        SenkoDialogAction(stringResource(R.string.code_git_abort_merge), Icons.Outlined.DoNotDisturbOn, SenkoActionKind.Destructive,
            tag = "code.git.abortMerge.confirm", onClick = onAbort),
    ), onDismiss = onCancel, modifier = Modifier.semantics { testTagsAsResourceId = true })
}

/** A notice card: its glyph and sentence, the paths it names, and its buttons (icon and label each). */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CodeGitCard(icon: ImageVector, text: String, paths: List<String>, tag: String, actions: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().senkoCard().padding(SenkoSpace.s12).testTag(tag), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
            Spacer(Modifier.width(SenkoSpace.s10))
            Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface)
        }
        CodeGitPaths(paths, Modifier.padding(start = 28.dp))
        FlowRow(Modifier.padding(start = 28.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { actions() }
    }
}

/** A section's title with its buttons. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CodeGitSectionHeader(title: String, actions: @Composable () -> Unit = {}) {
    FlowRow(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.CenterVertically) {
        Text(title.uppercase(), Modifier.semantics { heading() }.weight(1f, fill = false).widthIn(min = 80.dp),
            style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        actions()
    }
}
