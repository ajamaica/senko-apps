package com.usesenko.app.code.git

import android.text.format.DateUtils
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.CallMerge
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Lan
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.outlined.WarningAmber
import com.usesenko.app.R
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.code.ui.CodePrimaryAction
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.launch

/**
 * The branch's history, newest first, a page at a time; a shallow clone's ends with Fetch full history. Messages and
 * authors are the repository's, drawn plain. iOS twin: Code/Git/CodeHistoryView.swift.
 */
@Composable
internal fun CodeHistoryView(git: CodeGitModel) {
    if (git.history.isEmpty()) return
    val scope = rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        CodeGitSectionHeader(stringResource(R.string.code_git_history))
        CodeGitRows("code.git.history") { git.history.forEachIndexed { index, commit -> CommitRow(commit, index) } }
        if (!git.historyEnded) {
            CodeOutlinedAction(stringResource(R.string.code_git_older), Icons.Outlined.ArrowDownward, { scope.launch { git.loadHistory(reset = false) } },
                "code.git.history.more")
        } else if (git.status?.shallow == true) {
            Text(stringResource(R.string.code_git_history_stops), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            CodeOutlinedAction(stringResource(R.string.code_git_fetch_full), Icons.Outlined.History, { git.fetch(unshallow = true) },
                "code.git.fetchFullHistory", enabled = git.canFetch)
        }
    }
}

@Composable
private fun CommitRow(commit: GitCommit, index: Int) {
    val colors = MaterialTheme.colorScheme
    val time = DateUtils.getRelativeTimeSpanString(commit.time * 1000, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString()
    CodeLeftToRight {
        Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp).semantics(mergeDescendants = true) {}
            .testTag("code.git.history.$index"), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(CodeVisibleText.plain(commit.summary), style = MaterialTheme.typography.bodyMedium.leftToRight(), color = colors.onSurface, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                val meta = MaterialTheme.typography.bodySmall.leftToRight()
                Text(commit.oid.take(7), style = meta.copy(fontFamily = FontFamily.Monospace), color = colors.onSurfaceVariant)
                Text(CodeVisibleText.plain(commit.authorName), Modifier.widthIn(max = 160.dp), style = meta, color = colors.onSurfaceVariant, maxLines = 1,
                    overflow = TextOverflow.Ellipsis)
                Text(time, style = meta, color = colors.onSurfaceVariant, maxLines = 1)
                if (commit.parents.size > 1) {
                    Icon(Icons.AutoMirrored.Outlined.CallMerge, null, Modifier.size(SenkoIconSize.inline), tint = colors.onSurfaceVariant)
                    Text(stringResource(R.string.code_git_merge), style = meta, color = colors.onSurfaceVariant)
                }
            }
        }
    }
    HorizontalDivider(color = colors.outlineVariant, thickness = 0.5.dp)
}

/**
 * The remotes: the ones Code uses (stored for the project), and the ones only the repository's config names, which Code
 * doesn't use until the person checks where they go ("Use this remote?").
 */
@Composable
internal fun CodeRemotesList(git: CodeGitModel) {
    val unstored = git.repoRemotes.filter { it.name !in git.storedRemotes }
    if (git.storedRemotes.isEmpty() && unstored.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        CodeGitSectionHeader(stringResource(R.string.code_git_remotes))
        git.storedRemotes.keys.sorted().forEach { name ->
            RemoteRow(name, git.storedRemotes[name].orEmpty(), null, "code.git.remote.$name")
        }
        unstored.forEach { remote ->
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                RemoteRow(remote.name, remote.url, stringResource(R.string.code_git_not_used), "code.git.remote.${remote.name}")
                CodeOutlinedAction(stringResource(R.string.code_git_check_use), Icons.Outlined.VerifiedUser, { git.askRemote = remote },
                    "code.git.remote.${remote.name}.use")
            }
        }
    }
}

@Composable
private fun RemoteRow(name: String, url: String, note: String?, tag: String) {
    val colors = MaterialTheme.colorScheme
    CodeLeftToRight {
        // The same card and fine outline as the Changes and History cards above it.
        Column(Modifier.fillMaxWidth().senkoCard().padding(SenkoSpace.s12)
            .semantics(mergeDescendants = true) {}.testTag(tag), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Lan, null, Modifier.size(SenkoIconSize.inline), tint = colors.onSurfaceVariant)
                Spacer(Modifier.width(SenkoSpace.s6))
                Text(CodeVisibleText.plain(name), style = MaterialTheme.typography.titleSmall.leftToRight(), color = colors.onSurface)
                if (note != null) {
                    Spacer(Modifier.width(8.dp))
                    Text(note, style = MaterialTheme.typography.labelSmall, color = colors.primary)
                }
            }
            // The whole stored address: every later push uses it.
            Text(CodeVisibleText.plain(url), style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace).leftToRight(),
                color = colors.onSurfaceVariant)
        }
    }
}

/**
 * "Use this remote?": a remote the repository's own config names, shown part by part (name, scheme, user, host, port,
 * path; every character exactly as stored, hidden ones as escapes, left to right) before Code connects to it; Use stores
 * exactly that address for the project ([onUse] gets the remote shown, by value). The config is never trusted on its own:
 * the project can change it. An address that can't be shown exactly part by part, or that names no host, is never offered.
 */
@Composable
internal fun CodeRemoteAsk(remote: GitRemote, testRemotes: Boolean, onUse: (GitRemote) -> Unit, onCancel: () -> Unit) {
    val parts = GitRemoteParts.of(remote.url)
    val usable = parts?.usable(testRemotes) == true
    SenkoSheetScaffold(stringResource(R.string.code_git_use_remote_title), "code.git.remote.close", onCancel, footer = {
        CodePrimaryAction(stringResource(R.string.code_git_use_remote), Icons.Outlined.Check, { onUse(remote) }, "code.git.remote.use", enabled = usable)
    }) {
        Column(Modifier.fillMaxWidth().testTag("code.git.remote.ask"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(stringResource(R.string.code_git_use_remote_note), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            CodeGitRows("code.git.remote.parts") {
                Part(stringResource(R.string.code_name), remote.name, "code.git.remote.name")
                Part(stringResource(R.string.code_git_scheme), parts?.scheme.orEmpty(), "code.git.remote.scheme")
                Part(stringResource(R.string.code_git_remote_user), parts?.user.orEmpty(), "code.git.remote.user")
                Part(stringResource(R.string.code_git_host), parts?.host.orEmpty(), "code.git.remote.host")
                Part(stringResource(R.string.code_git_remote_port), parts?.port.orEmpty(), "code.git.remote.port")
                Part(stringResource(R.string.code_git_path), parts?.path.orEmpty(), "code.git.remote.path")
            }
            if (!usable) {
                Row(Modifier.testTag("code.git.remote.unusable").semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.Top) {
                    Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.error)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.code_git_remote_unusable), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
                }
            }
        }
    }
}

@Composable
private fun Part(label: String, value: String, tag: String) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp).semantics(mergeDescendants = true) {}.testTag(tag),
        verticalAlignment = Alignment.Top) {
        Text(label, Modifier.width(80.dp), style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
        CodeLeftToRight {
            // An empty part reads "None" (ours, not the repository's text).
            if (value.isEmpty()) Text(stringResource(R.string.code_git_remote_none), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium,
                color = colors.onSurfaceVariant)
            else Text(CodeVisibleText.annotated(value, colors.primary), Modifier.weight(1f),
                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace).leftToRight(), color = colors.onSurface)
        }
    }
    HorizontalDivider(color = colors.outlineVariant, thickness = 0.5.dp)
}
