package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.CallMerge
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.Upload
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Verified
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.git.CodeChecksModel
import com.usesenko.app.code.git.GitHubCheckRun
import com.usesenko.app.code.senko.CodeApprovalRequest

/**
 * What a row's cards can do, on the host: every button calls one of these directly, never a link. [waiting]: the request
 * waiting for an answer now (only its card has live buttons); [busy]: an action runs for the card (its buttons are off).
 */
class CodeCardActions(
    val waiting: (CodeApprovalRequest) -> Boolean = { false },
    val busy: (String) -> Boolean = { false },
    val undoOffered: (String, CodeDiffCard) -> Boolean = { _, card -> card.hasHunks },
    val transcript: (String) -> String? = { null },
    val answer: (CodeApprovalRequest, Boolean) -> Unit = { _, _ -> },
    val open: (key: String, edit: Boolean) -> Unit = { _, _ -> },
    val keep: (String) -> Unit = {},
    val undo: (String) -> Unit = {},
    val accept: (String) -> Unit = {},
    val reject: (String) -> Unit = {},
    /** An approval card (by card key) came on screen or left it (the Senko tab's banner). */
    val approvalShown: (String, Boolean) -> Unit = { _, _ -> },
    /** Bumped by the banner's Review: the waiting card brings its top on screen again. */
    val reviewSignal: () -> Int = { 0 },
    /** A checks card's live checks (by card key), or null: the card's own checks. */
    val checksModel: (String, CodeChecksCard) -> CodeChecksModel? = { _, _ -> null },
    /** Fix this on a failed check run; null leaves it off. */
    val fixCheck: (suspend (GitHubCheckRun, CodeChecksCard) -> Unit)? = null,
    /** What action cards (commit, push, pull request, build machine) and command cards' Open in Run reach; null: nothing acts. */
    val action: CodeActionCardActions? = null,
    /** The start card a language-server question raised on the row (by card key), or null: none to draw (Phase 5 Task 10). */
    val serverCard: (String) -> com.usesenko.app.code.ui.CodeServerStartCard? = { null },
) {
    /** The same, with no action card acting (DEBUG fixtures draw through this). */
    fun withoutActionCards() = CodeCardActions(waiting, busy, undoOffered, transcript, answer, open, keep, undo, accept, reject, approvalShown,
        reviewSignal, checksModel, fixCheck, null)
}

/** A tool row's cards: the approval it asked for, then what it did. Drawn from the host's store only (iOS CodeCardsView). */
@Composable
fun CodeCardRow(key: String, record: CodeCardRecord, actions: CodeCardActions) {
    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp).testTag("code.card"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        record.approval?.let { approval ->
            CodeApprovalCardView(approval, waiting = actions.waiting(approval.request), answer = { allow -> actions.answer(approval.request, allow) },
                onScreen = { shown -> actions.approvalShown(approval.request.cardId ?: key, shown) }, reviewSignal = actions.reviewSignal())
        }
        record.diff?.let { diff ->
            CodeDiffCardView(diff, enabled = !actions.busy(key), undoOffered = actions.undoOffered(key, diff),
                onOpen = { edit -> actions.open(key, edit) }, onKeep = { actions.keep(key) }, onUndo = { actions.undo(key) },
                onAccept = { actions.accept(key) }, onReject = { actions.reject(key) })
        }
        record.action?.let { action -> CodeActionCardView(key, action, actions.action, busy = actions.busy(key)) }
        record.command?.let { command ->
            CodeCommandCardView(command, transcript = { actions.transcript(command.transcriptId) },
                openInRun = actions.action?.let { ways -> { ways.openInRun(command) } })
        }
        record.serverStart?.let { start -> CodeServerCardRow(start, actions.serverCard(key)) }
        record.lookup?.let { CodeLookupCardView(it) }
        record.commit?.let { CodeCommitCardView(it) }
        record.checks?.let { checks ->
            CodeChecksCardView(checks, actions.checksModel(key, checks), actions.fixCheck?.let { fix -> { run -> fix(run, checks) } })
        }
    }
}

/** The icon of [icon]: a Material Symbol. */
object CodeCardIcons {
    fun vector(icon: CodeCardIcon): ImageVector = when (icon) {
        CodeCardIcon.OPEN -> Icons.AutoMirrored.Outlined.OpenInNew
        CodeCardIcon.CHECK -> Icons.Outlined.Check
        CodeCardIcon.UNDO -> Icons.AutoMirrored.Outlined.Undo
        CodeCardIcon.EDIT -> Icons.Outlined.Edit
        CodeCardIcon.CLOSE -> Icons.Outlined.Close
        CodeCardIcon.EXPAND -> Icons.Outlined.ExpandMore
        CodeCardIcon.TERMINAL -> Icons.Outlined.Terminal
        CodeCardIcon.PUSH -> Icons.Outlined.Upload
        CodeCardIcon.PULL_REQUEST -> Icons.Outlined.CallMerge
        CodeCardIcon.SHOW -> Icons.Outlined.Visibility
        CodeCardIcon.SEAL -> Icons.Outlined.Verified
        CodeCardIcon.DELETE -> Icons.Outlined.Delete
        CodeCardIcon.SEARCH -> Icons.Outlined.Search
        CodeCardIcon.PLAY -> Icons.Outlined.PlayArrow
        CodeCardIcon.REFRESH -> Icons.Outlined.Refresh
    }
}

/** A card button: icon and label, at least 48 dp high, filled ember when it is the card's main action; Senko's own
 *  actions carry the ember Senko mark. */
@Composable
// style: exception (Style composition: composes SenkoActionButton with the card action's tag, icon or Senko mark; draws no control look of its own)
fun CodeCardButton(action: CodeCardAction, primary: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    val icon = action.icon
    SenkoActionButton(stringResource(action.label), if (icon != null) CodeCardIcons.vector(icon) else ImageVector.vectorResource(R.drawable.senko_mark),
        onClick, kind = if (primary) SenkoActionKind.Primary else SenkoActionKind.Secondary, enabled = enabled,
        emberIcon = icon == null, singleLine = true, modifier = Modifier.testTag(action.id))
}

/** Buttons in one row when they fit, else wrapped to the next. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CodeCardButtonRow(content: @Composable () -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) { content() }
}

/** A card's surface: the Style card (surface, a line, 12 dp corners), its one border ember ([accent]) when the card asks
 *  for attention, 12 dp inside. */
@Composable
fun Modifier.codeCardSurface(accent: Boolean = false): Modifier = fillMaxWidth().senkoCard(accent = accent)
    .padding(SenkoSpace.s12)

/** Command and path text read left to right, whatever the app's language. */
@Composable
fun CodeLeftToRight(content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) { content() }
}

/** The diff's colours: the suite's sage for added lines and its warm error tint for removed ones (the + and − marks carry the meaning too). */
object CodeDiffColors {
    @Composable fun dark() = MaterialTheme.colorScheme.background.luminance() < 0.5f
    // style: exception (Markdown and code: a diff's added-line text, the syntax palette's green)
    @Composable fun addedText() = if (dark()) Color(0xFFB5D194) else Color(0xFF4C6B2F)
    // style: exception (Markdown and code: a diff's removed-line text, the syntax palette's red)
    @Composable fun removedText() = if (dark()) Color(0xFFF2B8B5) else Color(0xFFA1301F)
    @Composable fun added() = com.usesenko.app.ui.theme.LocalSenkoIdentity.current.sage.copy(alpha = 0.7f)
    @Composable fun removed() = MaterialTheme.colorScheme.error.copy(alpha = 0.09f)
}

/**
 * Debug builds: rows whose tool-use id starts `code-fixture-commit` or `code-fixture-checks` (the scripted chat's
 * `FIXTURES`) show the commit and checks cards Phase 4 fills in. Never in a release build.
 */
object CodeCardFixtures {
    @Volatile var enabled = false
    /** Tests: the checks card's GitHub repository (`owner/name`), which makes it live. */
    @Volatile var checksRepo: String? = null

    fun record(toolUseId: String): CodeCardRecord? {
        if (!BuildConfig.DEBUG || !enabled) return null
        if (toolUseId.startsWith("code-fixture-commit")) {
            return CodeCardRecord(commit = CodeCommitCard("Add a line under the README title", "main", pushed = false)) // l10n-ok: a test fixture
        }
        actionFixture(toolUseId)?.let { return CodeCardRecord(action = it) }
        if (toolUseId.startsWith("code-fixture-checks")) {
            return CodeCardRecord(checks = CodeChecksCard("main", listOf(
                CodeChecksCard.Check("build", "passed"), CodeChecksCard.Check("tests", "failed"), CodeChecksCard.Check("lint", "running"), // l10n-ok: fixture
            ), repo = checksRepo))
        }
        return null
    }

    // l10n-ok: the fixtures below are test data.
    private const val OID1 = "3f2a9c1e7b6d4a5f8e0c2b1a9d8e7f6a5b4c3d2e"
    private const val OID2 = "9e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a2f1e0d"
    private const val OID3 = "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d"

    /** Task 10's cards in states a UI test can't easily reach live: drawn as they are, nothing on them acts (iOS actionFixture). */
    fun actionFixture(id: String): CodeActionCard? {
        val author = com.usesenko.app.code.senko.CodeCommitIdentity("Test Person", "test@example.com")
        val push = CodeActionCard.Push("origin", "https://github.com/octo-org/octo-repo.git", "feature/settings-screen", OID1, setUpstream = false)
        val pr = CodeActionCard.PullRequest("octo-org", "octo-repo", "origin", "feature/settings-screen", OID1, "main", "Add the settings screen",
            "Adds the settings screen and its tests.\n\nCloses #12.", listOf("main"))
        return when {
            id.startsWith("code-fixture-mergeoutside") -> CodeActionCard(CodeActionCard.Kind.COMMIT, CodeActionCard.State.BLOCKED, 1,
                commit = CodeActionCard.Commit("Merge origin/main into main", author, "main", "", emptyList(), emptyList()),
                note = CodeActionNotes.OUTSIDE_MERGE, outsideMerge = true)
            id.startsWith("code-fixture-merge") -> CodeActionCard(CodeActionCard.Kind.COMMIT, CodeActionCard.State.READY, 1,
                commit = CodeActionCard.Commit("Merge origin/main into main", author, "main", OID3, listOf(OID1, OID2),
                    listOf(CodeActionCard.Commit.File("a.txt", com.usesenko.app.code.git.GitChange.MODIFIED))))
            id.startsWith("code-fixture-pushdiverged") -> CodeActionCard(CodeActionCard.Kind.PUSH, CodeActionCard.State.READY, 2, push = push,
                pushCheck = CodeActionCard.PushCheck(OID2, "diverged", emptyList(), 0, true, OID1))
            id.startsWith("code-fixture-pushchecked") -> CodeActionCard(CodeActionCard.Kind.PUSH, CodeActionCard.State.READY, 2, push = push,
                pushCheck = CodeActionCard.PushCheck(OID2, "ahead", listOf(CodeActionCard.Push.Line(OID1, "Add the settings screen")), 1, true, OID1))
            id.startsWith("code-fixture-push") -> CodeActionCard(CodeActionCard.Kind.PUSH, CodeActionCard.State.READY, 1, push = push)
            id.startsWith("code-fixture-prblocked") -> CodeActionCard(CodeActionCard.Kind.PULL_REQUEST, CodeActionCard.State.BLOCKED, 1, pullRequest = pr,
                note = CodeActionNotes.HEAD_NOT_ON_GITHUB)
            id.startsWith("code-fixture-pr") -> CodeActionCard(CodeActionCard.Kind.PULL_REQUEST, CodeActionCard.State.READY, 1, pullRequest = pr)
            id.startsWith("code-fixture-restored") -> CodeActionCard(CodeActionCard.Kind.COMMIT, CodeActionCard.State.RESTORED, 1,
                commit = CodeActionCard.Commit("Add a line under the README title", author, "main", OID3, listOf(OID1),
                    listOf(CodeActionCard.Commit.File("README.md", com.usesenko.app.code.git.GitChange.MODIFIED))))
            else -> null
        }
    }
}
