package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.LibraryBooks
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.code.core.CodeCloneFailure
import com.usesenko.app.code.core.CodeClonePhase
import com.usesenko.app.code.core.CodeCloneState
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.git.CodeGitHub
import com.usesenko.app.code.git.CodeIntegrationsOverlay
import com.usesenko.app.code.git.CodeRepoPicker
import com.usesenko.app.code.git.CodeRepoPickerModel
import com.usesenko.app.code.git.GitHubClient
import com.usesenko.app.code.git.GitHubRepo
import com.usesenko.app.code.senko.CodeCommitIdentity
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.direction.leftToRight
import java.net.URI
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch

/**
 * A project name from a repository address: its last path segment without `.git` (and without a leading dot), made free
 * in the library with " 2", " 3"… Empty when the address has no usable segment. iOS twin: `CodeCloneSheet.suggestedName`.
 */
internal fun suggestedCloneName(address: String, taken: Set<String>): String {
    val trimmed = address.trim()
    val path = runCatching { URI(trimmed).rawPath }.getOrNull() ?: trimmed
    var base = path.split('/').lastOrNull { it.isNotEmpty() } ?: return ""
    base = percentDecoded(base) ?: base   // percent-escapes only: "+" stays "+" (as iOS's removingPercentEncoding)
    if (base.lowercase().endsWith(".git")) base = base.dropLast(4)
    return freeName(base, taken)
}

/** [text] with its %XX escapes decoded as UTF-8; null when an escape is malformed or the bytes are no UTF-8. */
internal fun percentDecoded(text: String): String? {
    if ('%' !in text) return text
    val bytes = java.io.ByteArrayOutputStream()
    var index = 0
    while (index < text.length) {
        val char = text[index]
        if (char == '%') {
            if (index + 2 >= text.length) return null
            val value = text.substring(index + 1, index + 3).toIntOrNull(16) ?: return null
            bytes.write(value)
            index += 3
        } else {
            bytes.write(char.toString().toByteArray(Charsets.UTF_8))
            index += 1
        }
    }
    val decoder = Charsets.UTF_8.newDecoder()
    return runCatching { decoder.decode(java.nio.ByteBuffer.wrap(bytes.toByteArray())).toString() }.getOrNull()
}

/** The clone failure a coordinator error stands for; anything without its own case reads as a write failure. */
internal fun cloneFailureOf(error: Throwable): CodeCloneFailure = when (val failure = (error as? CodeFailureException)?.failure) {
    is CodeFailure.Clone -> failure.failure
    CodeFailure.NameTaken -> CodeCloneFailure.NAME_TAKEN
    else -> CodeCloneFailure.IO
}

private sealed interface ClonePhase {
    data object Idle : ClonePhase
    data class Running(val state: CodeCloneState) : ClonePhase
    data class Failed(val failure: CodeCloneFailure) : ClonePhase
}

/**
 * + › Clone from URL: a repository address, a project name taken from it, then the clone's progress and phases, or one
 * sentence for each failure. The address never appears in a message or the log: it can hold a user name or password.
 * Clone from GitHub switches the sheet to the account's repositories (CodeRepoPicker): a tap clones that one with the
 * GitHub token (`"auth":"github"`), named after it; [cloneFromGitHub] null hides it. Connect GitHub opens Settings ›
 * Integrations over it (CodeIntegrationsOverlay).
 * iOS twin: Code/UI/CodeCloneSheet.swift.
 */
@Composable
// style: exception (Style composition: composes SenkoSheetScaffold with SenkoField rows (CodeSheetField), SenkoActionButton footers and the clone's progress; draws no control look of its own)
internal fun CodeCloneDialog(taken: Set<String>, clone: (String, String) -> Flow<CodeCloneState>, onCloned: (String) -> Unit,
                             onDismiss: () -> Unit,
                             cloneFromGitHub: ((String, String, CodeCommitIdentity?) -> Flow<CodeCloneState>)? = null,
                             gitHub: () -> GitHubClient = { CodeGitHub.client() }) {
    // Not saved with the instance state: the address can carry a user name or password.
    var url by remember { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    var nameEdited by rememberSaveable { mutableStateOf(false) }
    var phase by remember { mutableStateOf<ClonePhase>(ClonePhase.Idle) }
    var job by remember { mutableStateOf<Job?>(null) }
    var fromGitHub by rememberSaveable { mutableStateOf(false) }
    var connecting by remember { mutableStateOf(false) }
    /** The repository Clone from GitHub is cloning (or last tried). */
    var chosen by remember { mutableStateOf<GitHubRepo?>(null) }
    val picker = remember { CodeRepoPickerModel(gitHub()) }
    val scope = rememberCoroutineScope()
    val running = phase is ClonePhase.Running
    val ready = url.isNotBlank() && runCatching { CodeStore.checkName(name) }.isSuccess
    DisposableEffect(Unit) { onDispose { job?.cancel() } }

    fun follow(project: String, start: () -> Flow<CodeCloneState>) {
        phase = ClonePhase.Running(CodeCloneState(CodeClonePhase.CONNECTING))
        job = scope.launch {
            try {
                start().collect { phase = ClonePhase.Running(it) }
                onDismiss()
                onCloned(project)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                phase = ClonePhase.Failed(cloneFailureOf(error))
            }
        }
    }

    fun start() {
        if (!ready || running) return
        val address = url.trim()
        val project = name
        follow(project) { clone(address, project) }
    }

    fun startGitHub(repo: GitHubRepo) {
        val cloneWithToken = cloneFromGitHub ?: return
        if (running) return
        val project = freeName(repo.name, taken).takeIf { it.isNotEmpty() } ?: return
        chosen = repo
        name = project
        val identity = picker.account.value?.let(CodeGitHub::identity)
        val address = CodeGitHub.cloneUrl(repo)
        follow(project) { cloneWithToken(address, project, identity) }
    }

    fun switchTo(github: Boolean) {
        if (running) return
        fromGitHub = github
        phase = ClonePhase.Idle
        if (!github && !nameEdited) name = suggestedCloneName(url, taken)
    }

    if (fromGitHub && cloneFromGitHub != null) {
        SenkoSheetScaffold(stringResource(R.string.code_clone_from_github), "code.clone.close", { job?.cancel(); onDismiss() }, footer = {
            val current = phase
            when {
                current is ClonePhase.Running -> CodeSecondaryAction(stringResource(R.string.code_cancel_clone), Icons.Outlined.Close,
                    { job?.cancel(); job = null; phase = ClonePhase.Failed(CodeCloneFailure.CANCELLED) }, "code.clone.cancel")
                current is ClonePhase.Failed && current.failure != CodeCloneFailure.CANCELLED && chosen != null ->
                    CodePrimaryAction(stringResource(R.string.code_try_again), Icons.Outlined.Refresh, { chosen?.let(::startGitHub) }, "code.clone.retry")
                else -> CodeSecondaryAction(stringResource(R.string.code_clone_from_url), Icons.Outlined.Link, { switchTo(false) }, "code.clone.fromURL")
            }
        }) {
            val current = phase
            val repo = chosen
            if (current is ClonePhase.Running && repo != null) {
                Row(Modifier.testTag("code.clone.repo"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
                    Icon(if (repo.isPrivate) Icons.Outlined.Lock else Icons.AutoMirrored.Outlined.MenuBook, null, Modifier.size(SenkoIconSize.control))
                    Text(CodeVisibleText.plain(repo.fullName), style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).leftToRight(),
                        color = MaterialTheme.colorScheme.onSurface)
                }
                CloneProgress(current.state)
            } else {
                if (current is ClonePhase.Failed) {
                    val (title, message) = cloneFailureStrings(current.failure)
                    val text = if (current.failure == CodeCloneFailure.AUTH_REQUIRED) stringResource(R.string.code_clone_github_auth)
                        else stringResource(message, name)
                    CloneNotice(cloneFailureIcon(current.failure), stringResource(title), text, Modifier.testTag(cloneFailureTag(current.failure)))
                }
                CodeRepoPicker(picker, ::startGitHub) { connecting = true }
            }
        }
        if (connecting) CodeIntegrationsOverlay { connecting = false; scope.launch { picker.load() } }
        return
    }

    SenkoSheetScaffold(stringResource(R.string.code_clone_from_url), "code.clone.close", { job?.cancel(); onDismiss() }, footer = {
        when (val current = phase) {
            is ClonePhase.Running -> CodeSecondaryAction(stringResource(R.string.code_cancel_clone), Icons.Outlined.Close,
                { job?.cancel(); job = null; phase = ClonePhase.Failed(CodeCloneFailure.CANCELLED) }, "code.clone.cancel")
            is ClonePhase.Failed -> if (current.failure != CodeCloneFailure.CANCELLED)
                CodePrimaryAction(stringResource(R.string.code_try_again), Icons.Outlined.Refresh, ::start, "code.clone.retry", enabled = ready)
                else CodePrimaryAction(stringResource(R.string.code_clone), Icons.Outlined.Download, ::start, "code.clone.start", enabled = ready)
            ClonePhase.Idle -> CodePrimaryAction(stringResource(R.string.code_clone), Icons.Outlined.Download, ::start, "code.clone.start", enabled = ready)
        }
    }) {
        if (cloneFromGitHub != null) CodeSecondaryAction(stringResource(R.string.code_clone_from_github), Icons.AutoMirrored.Outlined.LibraryBooks,
            { switchTo(true) }, "code.clone.fromGitHub", enabled = !running)
        CodeSheetField(stringResource(R.string.code_repository_address), url, { value ->
            url = value
            if (!nameEdited) name = suggestedCloneName(value, taken)
            if (phase is ClonePhase.Failed) phase = ClonePhase.Idle
        }, "code.clone.url", enabled = !running, monospace = true,
            keyboard = KeyboardOptions(keyboardType = KeyboardType.Uri, capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false))
        CodeSheetField(stringResource(R.string.code_project_name), name, { value ->
            name = value; nameEdited = true
            if (phase is ClonePhase.Failed) phase = ClonePhase.Idle
        }, "code.clone.name", enabled = !running)
        when (val current = phase) {
            ClonePhase.Idle -> CloneNotice(Icons.Outlined.Info, null, stringResource(R.string.code_clone_note))
            is ClonePhase.Running -> CloneProgress(current.state)
            is ClonePhase.Failed -> {
                val (title, message) = cloneFailureStrings(current.failure)
                CloneNotice(cloneFailureIcon(current.failure), stringResource(title), stringResource(message, name),
                    Modifier.testTag(cloneFailureTag(current.failure)))
            }
        }
    }
}

@Composable
private fun CloneNotice(icon: ImageVector, title: String?, text: String, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Row(modifier.fillMaxWidth().background(colors.primary.copy(alpha = SenkoOpacity.bannerTint), RoundedCornerShape(SenkoRadius.md))
        .border(SenkoBorder.regular, colors.primary.copy(alpha = 0.22f), RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s14)
        .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            if (title != null) Text(title, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = colors.onSurface)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface)
        }
    }
}

@Composable
private fun CloneProgress(state: CodeCloneState) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val line = when (state.phase) {
        CodeClonePhase.CONNECTING -> stringResource(R.string.code_connecting_progress)
        CodeClonePhase.RECEIVING -> {
            val size = android.text.format.Formatter.formatShortFileSize(context, state.receivedBytes)
            if (state.totalObjects > 0) stringResource(R.string.code_receiving_count, "%,d".format(state.objects), "%,d".format(state.totalObjects), size)
            else stringResource(R.string.code_receiving_size, size)
        }
        CodeClonePhase.RESOLVING -> stringResource(R.string.code_resolving)
        else -> stringResource(R.string.code_checking_out)
    }
    val fraction = when (state.phase) {
        CodeClonePhase.CONNECTING -> 0f
        CodeClonePhase.RECEIVING -> if (state.totalObjects > 0) (state.objects.toFloat() / state.totalObjects).coerceIn(0f, 1f) else 0f
        else -> 1f
    }
    val current = when (state.phase) {
        CodeClonePhase.CONNECTING -> 0
        CodeClonePhase.RECEIVING -> 1
        CodeClonePhase.RESOLVING -> 2
        CodeClonePhase.CHECKING_OUT -> 3
        else -> 4
    }
    Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Column(Modifier.testTag("code.clone.progress").semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(line, style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
            SenkoProgressBar(progress = { fraction }, modifier = Modifier.fillMaxWidth())
        }
        val steps = listOf(R.string.code_connecting to R.string.code_connected, R.string.code_receiving to R.string.code_received,
            R.string.code_resolving to R.string.code_resolved, R.string.code_checking_out to R.string.code_checked_out)
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            steps.forEachIndexed { index, (now, done) ->
                val isDone = index < current
                val isNow = index == current
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.semantics(mergeDescendants = true) {}) {
                    Box(Modifier.size(22.dp).border(SenkoBorder.strong, if (isDone || isNow) colors.primary else colors.outlineVariant, CircleShape),
                        contentAlignment = Alignment.Center) {
                        if (isDone) Icon(Icons.Outlined.Check, null, Modifier.size(SenkoIconSize.inline), tint = colors.primary)
                    }
                    Text(stringResource(if (isDone) done else now), style = MaterialTheme.typography.bodyLarge.copy(
                        fontWeight = if (isNow) FontWeight.Medium else FontWeight.Normal),
                        color = if (isDone || isNow) colors.onSurface else colors.onSurfaceVariant)
                }
            }
        }
    }
}
