package com.usesenko.app.code.git

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.code.ui.CodePrimaryAction
import com.usesenko.app.code.ui.CodeSecondaryAction
import com.usesenko.app.code.ui.CodeSheetField
import com.usesenko.app.ui.components.openExternalUrl
import com.usesenko.app.ui.direction.leftToRight
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * The repositories the GitHub account can reach, for "Clone from GitHub": the account first (signed out shows the
 * Connect GitHub state, a classic token missing a scope shows the scopes notice), then pages of 100, most recently
 * pushed first, searched by name on the device. Every request is a GET (GitHubClient). iOS twin: Code/Git/CodeRepoPicker.swift.
 */
class CodeRepoPickerModel(private val client: GitHubClient) {
    sealed interface Phase {
        data object Loading : Phase
        data object NotSignedIn : Phase
        data class Failed(val failure: GitHubFailure) : Phase
        data object Ready : Phase
    }

    private val phaseState = MutableStateFlow<Phase>(Phase.Loading)
    private val accountState = MutableStateFlow<GitHubAccount?>(null)
    private val reposState = MutableStateFlow<List<GitHubRepo>>(emptyList())
    private val nextState = MutableStateFlow<Int?>(null)
    private val loadingMoreState = MutableStateFlow(false)
    private val moreFailureState = MutableStateFlow<GitHubFailure?>(null)
    private val queryState = MutableStateFlow("")

    val phase: StateFlow<Phase> = phaseState.asStateFlow()
    val account: StateFlow<GitHubAccount?> = accountState.asStateFlow()
    val repos: StateFlow<List<GitHubRepo>> = reposState.asStateFlow()
    /** The next page to ask for; null after the last. */
    val next: StateFlow<Int?> = nextState.asStateFlow()
    val loadingMore: StateFlow<Boolean> = loadingMoreState.asStateFlow()
    val moreFailure: StateFlow<GitHubFailure?> = moreFailureState.asStateFlow()
    val query: StateFlow<String> = queryState.asStateFlow()

    fun setQuery(value: String) { queryState.value = value }

    /** The repositories whose `owner/name` holds the query (ignoring case and outer spaces). */
    fun shown(repos: List<GitHubRepo> = reposState.value, query: String = queryState.value): List<GitHubRepo> {
        val needle = query.trim()
        return if (needle.isEmpty()) repos else repos.filter { it.fullName.contains(needle, ignoreCase = true) }
    }

    /** The scopes a classic token lacks (none for a fine-grained one). */
    val missingScopes: Set<String> get() = accountState.value?.missingScopes.orEmpty()

    suspend fun load() {
        phaseState.value = Phase.Loading
        reposState.value = emptyList()
        nextState.value = null
        moreFailureState.value = null
        try {
            val account = client.account()
            accountState.value = account
            val page = client.repos(1)
            reposState.value = page.repos
            nextState.value = page.next
            phaseState.value = Phase.Ready
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: GitHubFailure) {
            phaseState.value = if (failure == GitHubFailure.NotSignedIn) Phase.NotSignedIn else Phase.Failed(failure)
        } catch (other: Exception) {
            phaseState.value = Phase.Failed(GitHubFailure.Network)
        }
    }

    suspend fun loadMore() {
        val page = nextState.value ?: return
        if (loadingMoreState.value || phaseState.value != Phase.Ready) return
        loadingMoreState.value = true
        moreFailureState.value = null
        try {
            val answer = client.repos(page)
            val known = reposState.value.map { it.id }.toSet()
            reposState.value = reposState.value + answer.repos.filter { it.id !in known }
            nextState.value = answer.next
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: GitHubFailure) {
            if (failure == GitHubFailure.NotSignedIn) phaseState.value = Phase.NotSignedIn else moreFailureState.value = failure
        } catch (other: Exception) {
            moreFailureState.value = GitHubFailure.Network
        } finally {
            loadingMoreState.value = false
        }
    }
}

/**
 * "Clone from GitHub"'s list: the scopes notice, a search field, the repositories (test tags `code.github.repo.<fullName>`)
 * and Load more; signed out, the Connect GitHub state ([onConnect]: Settings › Integrations). Names come from GitHub: drawn
 * as plain text with hidden characters escaped.
 */
@Composable
fun CodeRepoPicker(model: CodeRepoPickerModel, onPick: (GitHubRepo) -> Unit, onConnect: () -> Unit) {
    val phase by model.phase.collectAsState()
    val account by model.account.collectAsState()
    val repos by model.repos.collectAsState()
    val next by model.next.collectAsState()
    val loadingMore by model.loadingMore.collectAsState()
    val moreFailure by model.moreFailure.collectAsState()
    val query by model.query.collectAsState()
    val scope = rememberCoroutineScope()
    LaunchedEffect(model) { if (model.phase.value == CodeRepoPickerModel.Phase.Loading && model.account.value == null) model.load() }
    Column(Modifier.fillMaxWidth().testTag("code.github.repoPicker"), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        when (val current = phase) {
            CodeRepoPickerModel.Phase.Loading -> Box(Modifier.fillMaxWidth().heightIn(min = 120.dp).testTag("code.github.loading"),
                contentAlignment = Alignment.Center) { SenkoSpinner() }
            CodeRepoPickerModel.Phase.NotSignedIn -> CodeGitHubConnectState(onConnect)
            is CodeRepoPickerModel.Phase.Failed -> {
                CodeGitHubNotice(Icons.Outlined.ErrorOutline, stringResource(R.string.code_github_repos_failed),
                    gitHubMessage(current.failure), Modifier.testTag("code.github.failure"))
                CodeSecondaryAction(stringResource(R.string.code_try_again), Icons.Outlined.Refresh, { scope.launch { model.load() } },
                    "code.github.retry")
            }
            CodeRepoPickerModel.Phase.Ready -> {
                val missing = account?.missingScopes.orEmpty()
                if (missing.isNotEmpty()) CodeGitHubScopesNotice(missing, GitHubClient.tokenUrl(account))
                CodeSheetField(stringResource(R.string.code_github_search), query, model::setQuery, "code.github.search")
                val shown = model.shown(repos, query)
                if (shown.isEmpty()) {
                    Text(stringResource(if (repos.isEmpty()) R.string.code_github_no_repos else R.string.code_github_no_match),
                        Modifier.testTag("code.github.empty"), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else {
                    val colors = MaterialTheme.colorScheme
                    Column(Modifier.fillMaxWidth().senkoCard()) {
                        shown.forEachIndexed { index, repo ->
                            if (index > 0) HorizontalDivider(color = colors.outlineVariant)
                            RepoRow(repo) { onPick(repo) }
                        }
                    }
                }
                moreFailure?.let { failure ->
                    Text(gitHubMessage(failure), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (next != null) CodeSecondaryAction(stringResource(R.string.code_github_load_more), Icons.Outlined.ArrowDownward,
                    { scope.launch { model.loadMore() } }, "code.github.more", enabled = !loadingMore)
            }
        }
    }
}

@Composable
private fun RepoRow(repo: GitHubRepo, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(onClick = onClick).testTag("code.github.repo.${repo.fullName}")
        .semantics(mergeDescendants = true) {}.padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(if (repo.isPrivate) Icons.Outlined.Lock else Icons.AutoMirrored.Outlined.MenuBook, null, Modifier.size(SenkoIconSize.control),
            tint = colors.onSurfaceVariant)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(CodeVisibleText.plain(repo.fullName), style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).leftToRight(),
                color = colors.onSurface, maxLines = 2)
            val branch = CodeVisibleText.plain(repo.defaultBranch)
            Text(if (repo.isPrivate) stringResource(R.string.code_github_branch_private, branch) else branch,
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1)
        }
        // The whole row is the button: its label beside the icon (decorative), never an icon alone.
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(Icons.Outlined.Download, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
            Text(stringResource(R.string.code_clone), style = MaterialTheme.typography.labelLarge, color = colors.primary)
        }
    }
}

/** Signed out of GitHub: what Code needs, and Connect GitHub (Settings › Integrations). */
@Composable
fun CodeGitHubConnectState(onConnect: () -> Unit) {
    Column(Modifier.fillMaxWidth().testTag("code.github.signedOut"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        CodeGitHubNotice(Icons.Outlined.AccountCircle, stringResource(R.string.code_github_not_connected),
            stringResource(R.string.code_github_connect_hint))
        CodePrimaryAction(stringResource(R.string.code_github_connect), Icons.Outlined.Link, onConnect, "code.github.connect")
    }
}

/**
 * A classic token without the scopes Code needs: which ones (by GitHub's names only, never the token), and Create token,
 * which opens GitHub's token page with them ticked.
 */
@Composable
fun CodeGitHubScopesNotice(scopes: Set<String>, tokenUrl: String, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    Column(modifier.fillMaxWidth().testTag("code.github.scopes"), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        CodeGitHubNotice(Icons.Outlined.Key, stringResource(R.string.code_github_more_access),
            stringResource(R.string.code_github_scopes_missing, CodeGitHub.scopesText(scopes)))
        CodeOutlinedAction(stringResource(R.string.code_github_create_token), Icons.Outlined.Key,
            { openExternalUrl(context, tokenUrl) }, "code.github.createToken")
    }
}

/** The GitHub screens' notice: a glyph, a title and one sentence on a tinted card (the clone sheet's look). */
@Composable
fun CodeGitHubNotice(icon: ImageVector, title: String?, text: String, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Row(modifier.fillMaxWidth().background(colors.primary.copy(alpha = SenkoOpacity.bannerTint), RoundedCornerShape(SenkoRadius.md))
        .border(SenkoBorder.regular, colors.primary.copy(alpha = 0.22f), RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s14)
        .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            if (title != null) Text(title, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = colors.onSurface)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface)
        }
    }
}

/** A GitHub failure's sentence in the person's language. */
@Composable
fun gitHubMessage(failure: GitHubFailure): String {
    val (id, argument) = CodeGitHub.message(failure)
    return if (argument != null) stringResource(id, argument) else stringResource(id)
}
