package com.usesenko.app.code.git

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.CallMerge
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.WarningAmber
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.code.ui.CodePrimaryAction
import com.usesenko.app.code.ui.CodeSheetField
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.launch

/**
 * The commit form: the message, who the commit is by (the project's identity, with Edit), a merge commit's parents as the
 * engine's status names them (the source its commit uses; `.git/MERGE_HEAD` is agent-writable and never read), or a note
 * while merging when it names none, and Commit. iOS twin: Code/Git/CodeCommitForm.swift.
 */
@Composable
internal fun CodeCommitForm(git: CodeGitModel) {
    val status = git.status ?: return
    val scope = rememberCoroutineScope()
    var editing by remember { mutableStateOf(false) }
    val merging = status.merging
    // A merge started outside Senko: its parents are never used; the commit refuses until the person discards its state.
    val outside = status.outsideMerge
    if (status.staged.isNotEmpty() || merging || outside) {
        val canCommit = !git.busy && git.identity != null && git.message.isNotBlank() && !outside &&
            (if (merging) git.conflicts.isEmpty() else status.staged.isNotEmpty())
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            CodeGitSectionHeader(stringResource(R.string.code_git_commit_section))
            SenkoField(stringResource(R.string.code_git_message_label), git.message, { git.message = it },
                placeholder = stringResource(R.string.code_git_message_hint), singleLine = false, minLines = 1, maxLines = 6,
                testTag = "code.git.commitMessage")
            if (outside) OutsideMerge(git) else if (git.mergeParents.isNotEmpty()) MergeParents(git.mergeParents) else if (merging) MergeNote()
            Identity(git) { editing = true }
            SenkoActionButton(stringResource(R.string.code_git_commit), Icons.Outlined.CheckCircle, { scope.launch { git.commit() } },
                enabled = canCommit, modifier = Modifier.testTag("code.git.commit"))
        }
    } else {
        Identity(git) { editing = true }
    }
    if (editing) CodeIdentitySheet(git.identity, onSave = { name, email -> scope.launch { git.saveIdentity(name, email) } }, onDismiss = { editing = false })
}

/** A merge started outside Senko: what it is, and the person's Discard outside merge state (never any parents). */
@Composable
private fun OutsideMerge(git: CodeGitModel) {
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.md)).padding(10.dp)
        .testTag("code.git.outsideMerge"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.Top) {
            Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.code_git_outside_merge), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
        }
        CodeOutlinedAction(stringResource(R.string.code_git_discard_outside_merge), Icons.Outlined.Delete, { git.discardOutsideMergeTap() },
            "code.git.discardOutsideMerge", enabled = !git.busy)
    }
}

/** The merge commit's parents as the engine names them: short id and summary, plain, left to right. */
@Composable
private fun MergeParents(parents: List<CodeGitModel.Parent>) {
    CodeLeftToRight {
        Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.md)).padding(10.dp)
            .semantics(mergeDescendants = true) {}.testTag("code.git.commit.parents"), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(stringResource(R.string.code_git_merge_parents), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            parents.forEach { parent ->
                Text(CodeVisibleText.plain(parent.oid.take(7) + "  " + parent.summary),
                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace).leftToRight(),
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** While merging and the engine names no parents (the commit would refuse): the commit finishes the merge (what the engine reports; no parent is named, see [CodeCommitForm]). */
@Composable
private fun MergeNote() {
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.md)).padding(10.dp)
        .semantics(mergeDescendants = true) {}.testTag("code.git.commit.merge"), verticalAlignment = Alignment.Top) {
        Icon(Icons.AutoMirrored.Outlined.CallMerge, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(8.dp))
        Text(stringResource(R.string.code_git_merge_commit), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
private fun Identity(git: CodeGitModel, onEdit: () -> Unit) {
    val identity = git.identity
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.AccountCircle, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(10.dp))
        CodeLeftToRight {
            Text(identity?.let { CodeVisibleText.plain("${it.name} <${it.email}>") } ?: stringResource(R.string.code_git_no_author),
                Modifier.weight(1f).testTag("code.git.identity"), style = MaterialTheme.typography.bodySmall.leftToRight(),
                color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.width(8.dp))
        CodeOutlinedAction(stringResource(if (identity == null) R.string.code_git_add_author else R.string.code_git_edit),
            if (identity == null) Icons.Outlined.PersonAdd else Icons.Outlined.Edit, onEdit, "code.git.identity.edit")
    }
}

/** Who the project's commits are by: a name and an email, kept in the project's settings (app data). */
@Composable
internal fun CodeIdentitySheet(identity: com.usesenko.app.code.senko.CodeCommitIdentity?, onSave: (String, String) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(identity?.name.orEmpty()) }
    var email by remember { mutableStateOf(identity?.email.orEmpty()) }
    val n = name.trim()
    val e = email.trim()
    val valid = n.isNotEmpty() && e.isNotEmpty() && n.toByteArray().size <= 256 && e.toByteArray().size <= 256 &&
        (n + e).none { it == '<' || it == '>' || it == '\n' || it == '\r' || it.isISOControl() }
    SenkoSheetScaffold(stringResource(R.string.code_git_author_title), "code.git.identity.close", onDismiss, footer = {
        CodePrimaryAction(stringResource(R.string.code_git_save), Icons.Outlined.Check, { onSave(name, email); onDismiss() }, "code.git.identity.save",
            enabled = valid)
    }) {
        Text(stringResource(R.string.code_git_author_note), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        CodeSheetField(stringResource(R.string.code_name), name, { name = it }, "code.git.identity.name")
        CodeSheetField(stringResource(R.string.code_git_email), email, { email = it }, "code.git.identity.email",
            keyboard = KeyboardOptions(keyboardType = KeyboardType.Email, autoCorrectEnabled = false), imeAction = ImeAction.Done)
    }
}
