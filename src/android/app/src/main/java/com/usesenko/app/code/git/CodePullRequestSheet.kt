package com.usesenko.app.code.git

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.CallMerge
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.AccountTree
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.automirrored.outlined.MergeType
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.code.ui.CodePrimaryAction
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.components.openExternalUrl
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoMenuItem

/**
 * What the pull-request sheet will create and what came of it. Loading reads the repository (its default branch is the
 * base) and the account (for the scopes notice): GETs only. The pull request is created only by [open], which the sheet
 * calls from the person's own tap, with exactly the repository, head, base, title and body the sheet shows. iOS twin:
 * Code/Git/CodePullRequestSheet.swift.
 */
class CodePullRequestModel(
    private val client: GitHubClient,
    val owner: String,
    val repo: String,
    val head: String,
    bases: List<String> = emptyList(),
    title: String = "",
    body: String = "",
) {
    sealed interface Phase {
        data object Loading : Phase
        data object Ready : Phase
        data object Sending : Phase
        data class Opened(val pull: GitHubPull) : Phase
        /** One is already open for the branch, at this github.com page (rebuilt by the app). */
        data class Exists(val page: String) : Phase
        data class Failed(val failure: GitHubFailure) : Phase
    }

    private val givenBases = bases.filter(GitHubNames::isBranch)
    private val phaseState = MutableStateFlow<Phase>(Phase.Loading)
    private val accountState = MutableStateFlow<GitHubAccount?>(null)
    private val basesState = MutableStateFlow(givenBases)
    val title = MutableStateFlow(title)
    val body = MutableStateFlow(body)
    val base = MutableStateFlow(givenBases.firstOrNull().orEmpty())

    val phase: StateFlow<Phase> = phaseState.asStateFlow()
    val account: StateFlow<GitHubAccount?> = accountState.asStateFlow()
    /** The branches the base picker offers: the repository's default first, then the ones given. */
    val bases: StateFlow<List<String>> = basesState.asStateFlow()

    /** `owner/repo`, as the sheet shows it. */
    val fullName: String get() = "$owner/$repo"

    val canOpen: Boolean
        get() {
            val phase = phaseState.value
            if (phase != Phase.Ready && phase !is Phase.Failed) return false
            return title.value.isNotBlank() && GitHubNames.isBranch(base.value) && base.value != head && GitHubNames.isBranch(head)
        }

    /** The opened pull request's page on github.com (built by the app). */
    val pullPage: String?
        get() = when (val phase = phaseState.value) {
            is Phase.Opened -> CodeGitHub.pullPage(owner, repo, phase.pull.number)
            is Phase.Exists -> phase.page
            else -> null
        }

    suspend fun load() {
        phaseState.value = Phase.Loading
        try {
            val found = client.repository(owner, repo)
            val list = (listOf(found.defaultBranch) + givenBases).filter(GitHubNames::isBranch).distinct()
            basesState.value = list
            if (base.value.isEmpty() || base.value !in list || base.value == givenBases.firstOrNull()) base.value = found.defaultBranch
            accountState.value = runCatching { client.account() }.getOrNull()
            phaseState.value = Phase.Ready
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: GitHubFailure) {
            phaseState.value = Phase.Failed(failure)
        } catch (other: Exception) {
            phaseState.value = Phase.Failed(GitHubFailure.Network)
        }
    }

    /** Creates the pull request: the sheet's button only. */
    /** Where Open pull request's tap runs: the model's own scope, so the sheet closing never cuts the request short. */
    private val work = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Main.immediate)

    /** The sheet's Open pull request (the person's tap): [open] on [work]. */
    fun openTap() {
        work.launch { open() }
    }

    suspend fun open() {
        if (!canOpen) return
        val title = title.value
        val body = body.value
        val base = base.value
        phaseState.value = Phase.Sending
        phaseState.value = try {
            Phase.Opened(client.createPullRequest(owner, repo, title, body, head, base))
        } catch (cancelled: CancellationException) {
            phaseState.value = Phase.Ready
            throw cancelled
        } catch (exists: GitHubFailure.PrExists) {
            // A page GitHub named becomes a link only as this repository's pull page, rebuilt.
            CodeGitHub.pullPage(exists.url, owner, repo)?.let { Phase.Exists(it) } ?: Phase.Failed(exists)
        } catch (failure: GitHubFailure) {
            Phase.Failed(failure)
        } catch (other: Exception) {
            Phase.Failed(GitHubFailure.Network)
        }
    }
}

/**
 * New pull request: what will be created (repository, from and into branches, title, body), the base picker (defaulting
 * to the repository's default branch), and Open pull request (`code.github.openPR`), the one thing that creates it.
 * Afterwards, the pull request's number and Open on GitHub. Branch and repository names come from the repository and
 * GitHub: drawn as plain text with hidden characters escaped. Signed out, Connect GitHub opens Settings › Integrations.
 */
@Composable
fun CodePullRequestSheet(model: CodePullRequestModel, onDismiss: () -> Unit) {
    var connecting by remember { mutableStateOf(false) }
    val phase by model.phase.collectAsState()
    val account by model.account.collectAsState()
    val bases by model.bases.collectAsState()
    val title by model.title.collectAsState()
    val body by model.body.collectAsState()
    val base by model.base.collectAsState()
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    LaunchedEffect(model) { if (model.phase.value == CodePullRequestModel.Phase.Loading) model.load() }
    val signedOut = (phase as? CodePullRequestModel.Phase.Failed)?.failure == GitHubFailure.NotSignedIn
    SenkoSheetScaffold(stringResource(R.string.code_github_new_pr), "code.github.pr.close", onDismiss, footer = {
        val page = model.pullPage
        when {
            page != null -> CodePrimaryAction(stringResource(R.string.code_github_open_on_github), Icons.AutoMirrored.Outlined.OpenInNew,
                { openExternalUrl(context, page) }, "code.github.pr.view")
            signedOut -> Unit
            else -> CodePrimaryAction(stringResource(R.string.code_card_open_pr), Icons.AutoMirrored.Outlined.CallMerge,
                { model.openTap() }, "code.github.openPR", enabled = model.canOpen && phase != CodePullRequestModel.Phase.Sending)
        }
    }) {
        if (signedOut) {
            CodeGitHubConnectState { connecting = true }
            if (connecting) CodeIntegrationsOverlay { connecting = false; scope.launch { model.load() } }
            return@SenkoSheetScaffold
        }
        account?.takeIf { it.missingScopes.isNotEmpty() }?.let { CodeGitHubScopesNotice(it.missingScopes, GitHubClient.tokenUrl(it)) }
        Summary(model.fullName, model.head, base.ifEmpty { "—" })
        when (val current = phase) {
            is CodePullRequestModel.Phase.Opened -> CodeGitHubNotice(Icons.Outlined.CheckCircle,
                stringResource(R.string.code_github_pr_opened, current.pull.number), stringResource(R.string.code_github_pr_opened_note),
                Modifier.testTag("code.github.pr.opened"))
            is CodePullRequestModel.Phase.Exists -> CodeGitHubNotice(Icons.AutoMirrored.Outlined.MergeType, null,
                stringResource(R.string.code_github_pr_exists), Modifier.testTag("code.github.pr.exists"))
            is CodePullRequestModel.Phase.Failed -> {
                CodeGitHubNotice(Icons.Outlined.ErrorOutline, stringResource(R.string.code_github_pr_failed), gitHubMessage(current.failure),
                    Modifier.testTag("code.github.pr.failure"))
                Fields(model, bases, base, title, body, editable = true)
            }
            CodePullRequestModel.Phase.Loading -> Box(Modifier.fillMaxWidth().heightIn(min = 80.dp), contentAlignment = Alignment.Center) {
                SenkoSpinner()
            }
            CodePullRequestModel.Phase.Ready, CodePullRequestModel.Phase.Sending ->
                Fields(model, bases, base, title, body, editable = current != CodePullRequestModel.Phase.Sending)
        }
    }
}

/** Where it goes: the repository, from which branch into which. Shown before and after the tap. */
@Composable
private fun Summary(repo: String, head: String, base: String) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().senkoCard().padding(SenkoSpace.s14), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
        SummaryRow(Icons.AutoMirrored.Outlined.MenuBook, stringResource(R.string.code_github_repository), repo, "code.github.pr.repo")
        SummaryRow(Icons.Outlined.AccountTree, stringResource(R.string.code_github_from_branch), head, "code.github.pr.head")
        SummaryRow(Icons.AutoMirrored.Outlined.CallMerge, stringResource(R.string.code_github_into_branch), base, "code.github.pr.base")
    }
}

@Composable
private fun SummaryRow(icon: ImageVector, label: String, value: String, tag: String) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().testTag(tag).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.onSurfaceVariant)
        Text(label, Modifier.widthIn(min = 90.dp), style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
        Text(CodeVisibleText.plain(value), Modifier.weight(1f),
            style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace).leftToRight(), color = colors.onSurface)
    }
}

@Composable
private fun Fields(model: CodePullRequestModel, bases: List<String>, base: String, title: String, body: String, editable: Boolean) {
    if (bases.size > 1) {
        var open by remember { mutableStateOf(false) }
        Box {
            CodeOutlinedAction(stringResource(R.string.code_github_into_branch_value, CodeVisibleText.plain(base)),
                Icons.AutoMirrored.Outlined.CallMerge, { open = true }, "code.github.pr.basePicker", enabled = editable)
            SenkoMenu(open, { open = false }) {
                bases.forEach { branch ->
                    SenkoMenuItem(
                        CodeVisibleText.plain(branch),
                        onClick = { model.base.value = branch; open = false },
                        icon = Icons.Outlined.AccountTree,
                    )
                }
            }
        }
    }
    SenkoField(stringResource(R.string.code_github_pr_title), title, { model.title.value = it }, enabled = editable,
        testTag = "code.github.pr.title")
    SenkoField(stringResource(R.string.code_github_pr_body), body, { model.body.value = it }, singleLine = false, enabled = editable,
        minLines = 4, maxLines = 12, testTag = "code.github.pr.body")
}
