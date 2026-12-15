package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.HighlightOff
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.SwipeVertical
import androidx.compose.material.icons.outlined.Update
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.code.git.CodePullRequestModel
import com.usesenko.app.code.git.CodePullRequestSheet
import com.usesenko.app.code.git.GitChange
import com.usesenko.app.code.git.GitHubNames
import com.usesenko.app.code.senko.CodeActionCards
import kotlinx.coroutines.delay
import com.usesenko.app.ui.components.SenkoMenuItem

/** What an action card's buttons reach on the host: the cards' controller (every tap goes through it) and the ways out. */
class CodeActionCardActions(
    val cards: CodeActionCards,
    /** Open in Run on a command card: the Run tab shows that command; nothing runs. */
    val openInRun: (CodeCommandCard) -> Unit = {},
    /** Push on a made commit: the Git tab. */
    val showGit: () -> Unit = {},
    /** The pull-request sheet's model for the checked-out branch, or null (no github.com remote stored). */
    val pullRequest: () -> CodePullRequestModel? = { null },
)

/**
 * A card for something only the person's tap does (CodeActionCard): what it will do, whole, then Cancel (or Don't run) and
 * the action. Every value from the model, the repository, GitHub or a machine (message, title, body, branch, paths, URL,
 * command, names) is drawn as plain text with hidden characters escaped (CodeVisibleText), left to right, never as markdown
 * or a link, and never cut short: no line limit, no ellipsis. TalkBack reads the same plain text. The title, labels and
 * buttons are the host's own words, so nothing in the content can make the card look approved or hide what it does. When
 * it appears the transcript brings its top on screen; its main button stays off until the whole card has been on screen,
 * top first (CodeActionCards.look, the same gate as Phase 3's approval card); Cancel is always on. [actions] null (a DEBUG
 * fixture): drawn as it is, nothing acts. iOS twin: Code/Senko/Cards/CodeActionCardView.swift.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun CodeActionCardView(key: String, card: CodeActionCard, actions: CodeActionCardActions?, busy: Boolean = false) {
    val controller = actions?.cards
    val readKey = CodeActionCard.readKey(key, card.version)
    val live = controller != null && card.state == CodeActionCard.State.READY && controller.isLive(key, card.version)
    val wholeRead = controller?.read?.contains(readKey) == true
    // A card whose content changed: its button waits out the re-arm window from the new content's first layout (the
    // controller's clock decides; this only redraws when the window ends).
    var armed by remember(readKey) { mutableStateOf(controller?.isArmed(key, card.version) ?: false) }
    LaunchedEffect(readKey, live) {
        if (controller == null || !live) return@LaunchedEffect
        // Backs off while the new content hasn't been laid out yet (never a 50 ms wake-up for as long as it is composed).
        var idle = 50L
        while (!controller.isArmed(key, card.version)) {
            val left = controller.armsIn(key, card.version)
            delay(if (left > 0) left.coerceIn(50, 1_000) else idle)
            if (left <= 0) idle = (idle * 2).coerceAtMost(1_000)
        }
        armed = true
    }
    var editing by remember(readKey) { mutableStateOf(false) }
    var pullRequest by remember { mutableStateOf<CodePullRequestModel?>(null) }
    val requester = remember { BringIntoViewRequester() }
    val density = LocalDensity.current
    // Its top on screen when it appears, and again for each new version (the list may have followed the bottom first).
    LaunchedEffect(readKey, live) {
        if (!live) return@LaunchedEffect
        val top = with(density) { Rect(0f, 0f, 1f, 160.dp.toPx()) }
        repeat(2) {
            delay(if (it == 0) 16 else 250)
            runCatching { requester.bringIntoView(top) }
        }
    }
    Column(
        Modifier.bringIntoViewRequester(requester).codeCardSurface(accent = live).testTag("code.card.${card.kind.family}"),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.control).padding(top = SenkoSpace.s2),
                tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(SenkoSpace.s8))
            Text(title(card), Modifier.semantics { heading() }.testTag("code.card.action.title"),
                style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface)
        }
        // What changed since the person last saw this card: it must be reviewed again (host words, never content).
        card.changed?.takeIf { card.state == CodeActionCard.State.READY || card.state == CodeActionCard.State.BLOCKED }?.let { changed ->
            Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.primary.copy(alpha = 0.10f), RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s8)
                .semantics(mergeDescendants = true) {}.testTag("code.card.action.changed"), verticalAlignment = Alignment.Top) {
                Icon(Icons.Outlined.Update, null, Modifier.size(SenkoIconSize.inline).padding(top = 1.dp), tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(6.dp))
                Text(changedText(changed), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
            }
        }
        if (live && !wholeRead) {
            Row(Modifier.testTag("code.card.action.more"), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.SwipeVertical, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.code_action_scroll_hint), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
            }
        }
        CodeLeftToRight {
            Column(
                Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s10)
                    .onGloballyPositioned { c -> if (live) edgesOnScreen(c)?.let { (top, end) -> controller?.look(readKey, top, end) } }
                    .testTag("code.card.action.detail"),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                when (card.kind) {
                    CodeActionCard.Kind.COMMIT -> card.commit?.let { CommitDetails(key, card, it, editing && live, controller) }
                    CodeActionCard.Kind.PUSH -> card.push?.let { PushDetails(card, it) }
                    CodeActionCard.Kind.PULL_REQUEST -> card.pullRequest?.let { PullRequestDetails(key, it, editing && live, controller) }
                    CodeActionCard.Kind.MACHINE_RUN -> card.machineRun?.let { MachineDetails(it) }
                }
            }
        }
        card.note?.let { note ->
            Row(Modifier.semantics(mergeDescendants = true) {}.testTag("code.card.action.note"), verticalAlignment = Alignment.Top) {
                Icon(Icons.Outlined.Info, null, Modifier.size(SenkoIconSize.inline).padding(top = 1.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(6.dp))
                Text(CodeActionNotes.text(note), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
            }
        }
        Footer(key, card, actions, live, wholeRead && armed && !busy, editing, onEdit = { editing = !editing }, onPullRequest = { pullRequest = it })
    }
    pullRequest?.let { model -> CodePullRequestSheet(model, onDismiss = { pullRequest = null }) }
}

@Composable
private fun changedText(changed: String): String = stringResource(when (changed) {
    CodeActionCard.CHANGED_COMMIT -> R.string.code_action_changed_commit
    CodeActionCard.CHANGED_PUSH -> R.string.code_action_changed_push
    CodeActionCard.CHANGED_COMMITS -> R.string.code_action_changed_commits
    CodeActionCard.CHANGED_PULL_REQUEST -> R.string.code_action_changed_pr
    else -> R.string.code_action_changed_machine
})

@Composable
private fun title(card: CodeActionCard): String = stringResource(when (card.kind) {
    CodeActionCard.Kind.COMMIT -> when {
        card.state == CodeActionCard.State.DONE -> R.string.code_action_title_committed
        card.commit?.isMerge == true -> R.string.code_action_title_merge
        else -> R.string.code_action_title_commit
    }
    CodeActionCard.Kind.PUSH -> if (card.state == CodeActionCard.State.DONE) R.string.code_action_title_pushed else R.string.code_action_title_push
    CodeActionCard.Kind.PULL_REQUEST -> if (card.state == CodeActionCard.State.DONE) R.string.code_action_title_pr_opened else R.string.code_action_title_pr
    CodeActionCard.Kind.MACHINE_RUN -> when (card.state) {
        CodeActionCard.State.WORKING -> R.string.code_action_title_running
        // It ended: never "Running" on a card whose run is over.
        CodeActionCard.State.DONE -> R.string.code_action_title_ran
        else -> R.string.code_action_title_machine
    }
})

// What it does

@Composable
private fun Label(text: String) {
    Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** A value compared glyph by glyph (an id, a branch, a URL, a command): monospaced, hidden characters escaped, whole. */
@Composable
private fun Exact(value: String, tag: String) {
    val plain = remember(value) { CodeVisibleText.plain(value) }
    // A one-word value (a commit id, a fingerprint) that wraps does so evenly: no last line of one or two characters.
    if (value.length in 4..256 && value.none { it.isWhitespace() } && plain == value) {
        com.usesenko.app.code.run.CodeBalancedText(value, SenkoType.footnote.copy(fontFamily = FontFamily.Monospace,
            textDirection = TextDirection.Ltr), MaterialTheme.colorScheme.onSurface,
            Modifier.semantics { contentDescription = plain }.testTag(tag))
        return
    }
    Text(CodeVisibleText.annotated(value, MaterialTheme.colorScheme.primary),
        Modifier.fillMaxWidth().semantics { contentDescription = plain }.testTag(tag),
        color = MaterialTheme.colorScheme.onSurface,
        style = SenkoType.footnote.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr), softWrap = true, overflow = TextOverflow.Clip)
}

/** Free text (a message, a body): every hidden character escaped, line breaks shown, whole. */
@Composable
private fun Prose(value: String, tag: String) = Exact(value, tag)

@Composable
private fun CommitDetails(key: String, card: CodeActionCard, plan: CodeActionCard.Commit, editing: Boolean, controller: CodeActionCards?) {
    Label(stringResource(R.string.code_git_message_label))
    if (editing && controller != null) {
        SenkoField(stringResource(R.string.code_git_message_label), plan.message,
            { text -> controller.set(key) { it.copy(commit = it.commit?.copy(message = text)) } }, singleLine = false, minLines = 2, maxLines = 12,
            textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr),
            testTag = "code.card.commit.messageField", showsLabel = false)
    } else {
        Prose(plan.message, "code.card.commit.message")
    }
    Label(stringResource(R.string.code_action_branch))
    Exact(plan.branch ?: stringResource(R.string.code_action_detached), "code.card.commit.branch")
    Label(stringResource(R.string.code_action_author))
    Exact("${plan.author.name} <${plan.author.email}>", "code.card.commit.author")
    // Over a merge started outside Senko none of it would be true: no parents, tree or files.
    if (card.outsideMerge) return
    Label(stringResource(if (plan.isMerge) R.string.code_action_parents else R.string.code_action_parent))
    if (plan.parents.isEmpty()) Text(stringResource(R.string.code_action_first_commit), style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurface)
    plan.parents.forEachIndexed { index, parent -> Exact(parent, "code.card.commit.parent.$index") }
    Label(stringResource(R.string.code_action_tree))
    Exact(plan.tree, "code.card.commit.tree")
    Label(stringResource(R.string.code_action_files, plan.files.size))
    Column(Modifier.semantics(mergeDescendants = true) {}.testTag("code.card.commit.files"), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        for (file in plan.files) {
            Text(changeLetter(file.change) + "  " + CodeVisibleText.plain(file.path), style = SenkoType.caption.copy(fontFamily = FontFamily.Monospace),
                color = MaterialTheme.colorScheme.onSurface)
        }
        if (plan.filesTruncated) Text(stringResource(R.string.code_action_more_files), style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun changeLetter(change: GitChange): String = when (change) {
    GitChange.ADDED, GitChange.UNTRACKED -> "A"
    GitChange.DELETED -> "D"
    GitChange.RENAMED -> "R"
    GitChange.TYPECHANGE -> "T"
    GitChange.MODIFIED, GitChange.NONE -> "M"
}

@Composable
private fun PushDetails(card: CodeActionCard, plan: CodeActionCard.Push) {
    Label(stringResource(R.string.code_action_remote))
    Exact(plan.remoteName, "code.card.push.remote")
    Exact(shownUrl(plan.url), "code.card.push.url")
    Label(stringResource(R.string.code_action_branch))
    Exact(plan.branch, "code.card.push.branch")
    Label(stringResource(R.string.code_action_commit_to_push))
    Exact(plan.head, "code.card.push.head")
    val check = card.pushCheck
    if (check == null) {
        Text(stringResource(R.string.code_action_push_unchecked), Modifier.testTag("code.card.push.unchecked"),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        return
    }
    Label(stringResource(R.string.code_action_remote_branch))
    Exact(check.remoteOid ?: stringResource(R.string.code_action_new_remote_branch), "code.card.push.remoteOid")
    when (check.state) {
        "new", "ahead" -> {
            Text(stringResource(if (check.state == "new") R.string.code_action_push_new else R.string.code_action_push_ahead),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
            Label(stringResource(R.string.code_action_commits, check.count))
            Column(Modifier.semantics(mergeDescendants = true) {}.testTag("code.card.push.commits"), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                for (line in check.commits) {
                    Text(line.oid.take(12) + "  " + CodeVisibleText.plain(line.summary), style = SenkoType.caption.copy(fontFamily = FontFamily.Monospace),
                        color = MaterialTheme.colorScheme.onSurface)
                }
                // Never 0 when more exist; "at least" when the engine stopped counting.
                if (check.unlisted > 0 || !check.countExact) {
                    val more = maxOf(check.unlisted, 1)
                    Text(stringResource(if (check.countExact) R.string.code_action_more_commits else R.string.code_action_more_commits_at_least, more),
                        Modifier.testTag("code.card.push.more"), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        "upToDate" -> Text(stringResource(R.string.code_git_nothing_to_push), Modifier.testTag("code.card.push.upToDate"),
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
        else -> Text(stringResource(R.string.code_git_rejected), Modifier.testTag("code.card.push.diverged"),
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
    }
}

/** The stored URL as the card shows it: whole, with any user part left out (the engine refuses one anyway). */
internal fun shownUrl(url: String): String {
    val scheme = url.indexOf("://").takeIf { it > 0 } ?: return url
    val rest = url.substring(scheme + 3)
    val slash = rest.indexOf('/').let { if (it < 0) rest.length else it }
    val at = rest.lastIndexOf('@', slash - 1)
    return if (at < 0) url else url.substring(0, scheme + 3) + rest.substring(at + 1)
}

@Composable
private fun PullRequestDetails(key: String, plan: CodeActionCard.PullRequest, editing: Boolean, controller: CodeActionCards?) {
    Label(stringResource(R.string.code_github_repository))
    Exact("github.com/${plan.owner}/${plan.repo}", "code.card.pr.repo")
    Label(stringResource(R.string.code_github_from_branch))
    Exact(plan.head, "code.card.pr.head")
    Exact(plan.headOid, "code.card.pr.headOid")
    Label(stringResource(R.string.code_github_into_branch))
    if (editing && controller != null && plan.bases.size > 1) {
        var open by remember { mutableStateOf(false) }
        Box {
            com.usesenko.app.code.ui.CodeOutlinedAction(CodeVisibleText.plain(plan.base), Icons.Outlined.History, { open = true }, "code.card.pr.basePicker")
            SenkoMenu(open, { open = false }) {
                for (base in plan.bases) SenkoMenuItem(
                    CodeVisibleText.plain(base),
                    onClick = {
                    open = false
                    controller.set(key) { it.copy(pullRequest = it.pullRequest?.copy(base = base)) }
                },
                )
            }
        }
    } else {
        Exact(plan.base, "code.card.pr.base")
    }
    Label(stringResource(R.string.code_github_pr_title))
    if (editing && controller != null) {
        SenkoField(stringResource(R.string.code_github_pr_title), plan.title,
            { text -> controller.set(key) { it.copy(pullRequest = it.pullRequest?.copy(title = text)) } }, singleLine = false, minLines = 1, maxLines = 6,
            textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr),
            testTag = "code.card.pr.titleField", showsLabel = false)
    } else {
        Prose(plan.title, "code.card.pr.title")
    }
    Label(stringResource(R.string.code_github_pr_body))
    if (editing && controller != null) {
        SenkoField(stringResource(R.string.code_github_pr_body), plan.body,
            { text -> controller.set(key) { it.copy(pullRequest = it.pullRequest?.copy(body = text)) } }, singleLine = false, minLines = 3, maxLines = 14,
            textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr),
            testTag = "code.card.pr.bodyField", showsLabel = false)
    } else {
        Prose(plan.body.ifEmpty { " " }, "code.card.pr.body")
    }
}

@Composable
private fun MachineDetails(plan: CodeActionCard.MachineRun) {
    Label(stringResource(R.string.code_machines_machine))
    Exact(plan.name, "code.card.machine.name")
    Exact(plan.address, "code.card.machine.address")
    Label(stringResource(R.string.code_machines_work_folder))
    Exact(plan.workFolder, "code.card.machine.folder")
    Label(stringResource(R.string.code_run_command))
    Exact(plan.command, "code.card.machine.command")
    Text(stringResource(R.string.code_action_machine_warning), style = MaterialTheme.typography.labelSmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}

// Buttons and state

@Composable
private fun Footer(key: String, card: CodeActionCard, actions: CodeActionCardActions?, live: Boolean, read: Boolean, editing: Boolean,
                   onEdit: () -> Unit, onPullRequest: (CodePullRequestModel) -> Unit) {
    val cards = actions?.cards
    val version = card.version
    when (card.state) {
        CodeActionCard.State.READY -> CodeCardButtonRow {
            CodeCardButton(declineAction(card.kind), enabled = cards != null) { cards?.decline(key, version) }
            if (card.kind == CodeActionCard.Kind.COMMIT || card.kind == CodeActionCard.Kind.PULL_REQUEST) {
                CodeCardButton(CodeCardAction.ACTION_EDIT, enabled = live) { onEdit() }
            }
            if (card.kind == CodeActionCard.Kind.PUSH && card.pushCheck == null) {
                // First step: nothing of what goes is known yet; the person asks the remote.
                CodeCardButton(CodeCardAction.PUSH_CHECK, primary = true, enabled = live && (card.changed == null || read)) {
                    cards?.tap { checkPush(key, version) }
                }
            } else if (card.kind != CodeActionCard.Kind.PUSH || card.pushCheck?.allowsPush == true) {
                CodeCardButton(confirmAction(card.kind), primary = true, enabled = live && read && !editing && canConfirm(card)) {
                    cards?.tap { confirm(key, version) }
                }
            }
        }
        CodeActionCard.State.RESTORED -> {
            StateLine(stringResource(R.string.code_action_restored), Icons.Outlined.History)
            CodeCardButtonRow {
                CodeCardButton(CodeCardAction.ACTION_DISMISS, enabled = cards != null) { cards?.decline(key, version) }
                CodeCardButton(CodeCardAction.ACTION_REFRESH, primary = true, enabled = cards != null) { cards?.tap { refresh(key, version) } }
            }
        }
        CodeActionCard.State.BLOCKED -> CodeCardButtonRow {
            CodeCardButton(CodeCardAction.ACTION_DISMISS, enabled = cards != null) { cards?.dismiss(key, version) }
            if (card.outsideMerge) {
                CodeCardButton(CodeCardAction.COMMIT_DISCARD_MERGE, primary = true, enabled = cards != null && cards.isLive(key, version)) {
                    cards?.tap { discardOutsideMerge(key, version) }
                }
            }
        }
        CodeActionCard.State.WORKING -> Row(Modifier.testTag("code.card.action.working"), verticalAlignment = Alignment.CenterVertically) {
            SenkoSpinner(size = SenkoControl.Spinner.small)
            Spacer(Modifier.width(SenkoSpace.s8))
            Text(stringResource(R.string.code_action_working), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        CodeActionCard.State.DONE -> {
            card.result?.let { StateLine(doneText(card.kind, it), Icons.Outlined.CheckCircle) }
            if (card.kind == CodeActionCard.Kind.COMMIT && actions != null) {
                val offersPullRequest = remember(key) { actions.pullRequest() != null }
                CodeCardButtonRow {
                    CodeCardButton(CodeCardAction.COMMIT_PUSH) { actions.showGit() }
                    if (offersPullRequest) CodeCardButton(CodeCardAction.COMMIT_OPEN_PR) { actions.pullRequest()?.let(onPullRequest) }
                }
            }
        }
        CodeActionCard.State.DECLINED -> StateLine(stringResource(R.string.code_action_declined), Icons.Outlined.HighlightOff)
        CodeActionCard.State.FAILED -> StateLine(stringResource(R.string.code_action_failed), Icons.Outlined.ErrorOutline)
    }
}

@Composable
private fun StateLine(text: String, icon: ImageVector) {
    Row(Modifier.semantics(mergeDescendants = true) {}.testTag("code.card.action.state"), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(6.dp))
        Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun doneText(kind: CodeActionCard.Kind, result: String): String = when (kind) {
    CodeActionCard.Kind.COMMIT -> stringResource(R.string.code_action_commit_made, result.take(12))
    CodeActionCard.Kind.PUSH -> stringResource(R.string.code_action_pushed, result.take(12))
    CodeActionCard.Kind.PULL_REQUEST -> stringResource(R.string.code_action_pr_opened, result)
    CodeActionCard.Kind.MACHINE_RUN -> result.removePrefix("exit:").toIntOrNull()?.let { stringResource(R.string.code_card_exit_code, it) }
        ?: stringResource(R.string.code_card_stopped)
}

private fun declineAction(kind: CodeActionCard.Kind) = when (kind) {
    CodeActionCard.Kind.COMMIT -> CodeCardAction.COMMIT_CANCEL
    CodeActionCard.Kind.PUSH -> CodeCardAction.PUSH_CANCEL
    CodeActionCard.Kind.PULL_REQUEST -> CodeCardAction.PR_CANCEL
    CodeActionCard.Kind.MACHINE_RUN -> CodeCardAction.MACHINE_DENY
}

private fun confirmAction(kind: CodeActionCard.Kind) = when (kind) {
    CodeActionCard.Kind.COMMIT -> CodeCardAction.COMMIT_CONFIRM
    CodeActionCard.Kind.PUSH -> CodeCardAction.PUSH_CONFIRM
    CodeActionCard.Kind.PULL_REQUEST -> CodeCardAction.PR_CONFIRM
    CodeActionCard.Kind.MACHINE_RUN -> CodeCardAction.MACHINE_ONCE
}

/** The editable values can go as they are: a message, a title, a base that isn't the head. */
private fun canConfirm(card: CodeActionCard): Boolean = when (card.kind) {
    CodeActionCard.Kind.COMMIT -> card.commit?.message?.isNotBlank() == true
    CodeActionCard.Kind.PULL_REQUEST -> card.pullRequest?.let { it.title.isNotBlank() && it.base != it.head && GitHubNames.isBranch(it.base) } == true
    else -> true
}
