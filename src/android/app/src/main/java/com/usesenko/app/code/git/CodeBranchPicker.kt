package com.usesenko.app.code.git

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodePrimaryAction
import com.usesenko.app.code.ui.CodeSheetField
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.launch

/**
 * The branches: local ones (the current one checked), then the remote-tracking ones, and New branch. A tap switches (a
 * remote branch becomes a local one of the same name). Branch names are the repository's, drawn plain and left to right.
 * iOS twin: Code/Git/CodeBranchPicker.swift.
 */
@Composable
internal fun CodeBranchPicker(git: CodeGitModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var creating by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    LaunchedEffect(Unit) { git.loadBranches() }
    fun create() {
        val wanted = name.trim()
        if (wanted.isEmpty()) return
        scope.launch { if (git.createBranch(wanted)) onDismiss() }
    }
    SenkoSheetScaffold(stringResource(if (creating) R.string.code_git_new_branch else R.string.code_git_branches), "code.git.branches.close", onDismiss,
        footer = {
            if (creating) CodePrimaryAction(stringResource(R.string.code_git_create_switch), Icons.Outlined.Add, { create() }, "code.git.branch.create",
                enabled = name.isNotBlank() && !git.busy)
            else CodePrimaryAction(stringResource(R.string.code_git_new_branch), Icons.Outlined.Add, { creating = true }, "code.git.branch.new",
                enabled = git.status?.head != null)
        }) {
        if (creating) {
            Text(stringResource(R.string.code_git_new_branch_note), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            CodeSheetField(stringResource(R.string.code_git_branch_name), name, { name = it }, "code.git.branch.name", monospace = true,
                imeAction = ImeAction.Done, onImeAction = { create() })
            CodeGitNotices(git, showsMerging = false)
        } else {
            CodeGitNotices(git, showsMerging = false)
            val local = git.branches.filter { !it.remote }
            val remote = git.branches.filter { it.remote }
            CodeGitRows("code.git.branches") {
                local.forEach { branch -> BranchRow(git, branch) { scope.launch { if (switchTo(git, branch)) onDismiss() } } }
            }
            if (remote.isNotEmpty()) {
                CodeGitSectionHeader(stringResource(R.string.code_git_remote_branches))
                CodeGitRows("code.git.branches.remote") {
                    remote.forEach { branch -> BranchRow(git, branch) { scope.launch { if (switchTo(git, branch)) onDismiss() } } }
                }
            }
        }
    }
}

/** True when the branch is (now) the current one. */
private suspend fun switchTo(git: CodeGitModel, branch: GitBranch): Boolean {
    if (branch.current) return true
    if (branch.remote) git.checkoutRemote(branch) else git.checkout(branch.name)
    val wanted = if (branch.remote) branch.name.substringAfter('/') else branch.name
    return git.status?.branch == wanted
}

@Composable
private fun BranchRow(git: CodeGitModel, branch: GitBranch, onTap: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(enabled = !git.busy, role = Role.Button, onClick = onTap)
        .semantics(mergeDescendants = true) { selected = branch.current }.padding(horizontal = 12.dp).testTag("code.git.branch.${branch.name}"),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(when {
            branch.current -> Icons.Outlined.CheckCircle
            branch.remote -> Icons.Outlined.Cloud
            else -> ImageVector.vectorResource(R.drawable.ic_code_branch)
        }, null, Modifier.size(SenkoIconSize.control), tint = if (branch.current) colors.primary else colors.onSurfaceVariant)
        Spacer(Modifier.width(10.dp))
        CodeLeftToRight {
            Text(CodeVisibleText.plain(branch.name), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace).leftToRight(),
                color = colors.onSurface)
        }
        if (branch.ahead > 0) { Spacer(Modifier.width(SenkoSpace.s6)); SenkoBadge(stringResource(R.string.code_git_to_push, branch.ahead), SenkoTone.Neutral, icon = Icons.Outlined.ArrowUpward) }
        if (branch.behind > 0) { Spacer(Modifier.width(SenkoSpace.s6)); SenkoBadge(stringResource(R.string.code_git_to_pull, branch.behind), SenkoTone.Neutral, icon = Icons.Outlined.ArrowDownward) }
    }
    HorizontalDivider(color = colors.outlineVariant, thickness = 0.5.dp)
}
