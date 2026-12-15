package com.usesenko.app.code.git

import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.senko.CodeCommitIdentity
import java.net.URI
import okhttp3.OkHttpClient

/**
 * What Code's GitHub screens share: the app's client (the token read from the integration at each request, never kept),
 * the clone URL of a repository, the github.com pages the app links to (built by the app, never taken from an answer
 * as they are), the commit identity of an account, and one sentence per failure. iOS twin: Code/Git/CodeGitHub.swift.
 */
object CodeGitHub {
    private val http by lazy { OkHttpClient() }

    /** Where the app's client reads the token: set with Code's first coordinator (`CodeCoordinator.shared`). */
    @Volatile var app: SenkoApp? = null

    /** Tests: the client the app's screens use instead (an interceptor that never reaches the network). */
    @Volatile var clientForTests: (() -> GitHubClient)? = null

    /** Remembers the app (for the token) from any of its contexts. */
    fun attach(context: android.content.Context) {
        if (app == null) (context.applicationContext as? SenkoApp)?.let { app = it }
    }

    /** The app's client: the GitHub integration's token (GH_TOKEN, then GITHUB_TOKEN), read for each request. */
    fun client(): GitHubClient = clientForTests?.invoke() ?: GitHubClient({
        CodeCredentialProvider.token { key -> runCatching { app?.envVarRepository?.getValue(key) }.getOrNull() }
    }, http)

    /** Where a repository is cloned from: its https URL on github.com (`fullName` is checked by the client's decoder). */
    fun cloneUrl(repo: GitHubRepo): String = "https://github.com/${repo.fullName}.git"

    /** The commit identity a GitHub account gives: its name (else its login) and its commit address. */
    fun identity(account: GitHubAccount): CodeCommitIdentity =
        CodeCommitIdentity(account.name?.trim()?.takeIf { it.isNotEmpty() } ?: account.login, account.commitEmail)

    /** `https://github.com/<owner>/<repo>/pull/<number>`, built from checked names. */
    fun pullPage(owner: String, repo: String, number: Int): String? =
        if (GitHubNames.isOwner(owner) && GitHubNames.isRepo(repo) && number > 0) "https://github.com/$owner/$repo/pull/$number" else null

    /**
     * A pull request page GitHub answered with, as a link the app may show: only when it is exactly that repository's
     * `https://github.com/<owner>/<repo>/pull/<number>` (no user, port, query or further path); rebuilt from its parts.
     */
    fun pullPage(url: String, owner: String, repo: String): String? {
        val uri = runCatching { URI(url) }.getOrNull() ?: return null
        if (uri.scheme != "https" || uri.host != "github.com" || uri.port != -1 || uri.rawUserInfo != null ||
            uri.rawQuery != null || uri.rawFragment != null) return null
        val parts = (uri.rawPath ?: return null).split("/").drop(1)
        if (parts.size != 4 || parts[0] != owner || parts[1] != repo || parts[2] != "pull") return null
        val number = parts[3].toIntOrNull()?.takeIf { it.toString() == parts[3] } ?: return null
        return pullPage(owner, repo, number)
    }

    /** Scope names as GitHub spells them, in order: "repo, workflow". */
    fun scopesText(scopes: Set<String>): String = scopes.sorted().joinToString(", ")

    /** One sentence for a GitHub failure (a string and its one argument, if any); it names nothing GitHub sent. */
    fun message(failure: GitHubFailure): Pair<Int, String?> = when (failure) {
        GitHubFailure.NotSignedIn -> R.string.code_github_not_signed_in to null
        is GitHubFailure.MissingScopes -> R.string.code_github_missing_access to null
        is GitHubFailure.NoPushAccess -> R.string.code_github_no_push to null
        is GitHubFailure.PrExists -> R.string.code_github_pr_exists to null
        is GitHubFailure.RateLimited -> R.string.code_github_rate_limited to
            java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(java.util.Date(failure.resetMillis))
        GitHubFailure.Network -> R.string.code_github_network to null
        is GitHubFailure.Http -> when (failure.status) {
            404 -> R.string.code_github_not_found to null
            403 -> R.string.code_github_refused to null
            else -> R.string.code_github_unexpected to null
        }
        GitHubFailure.BadResponse -> R.string.code_github_unexpected to null
        GitHubFailure.InvalidRequest -> R.string.code_github_invalid to null
    }
}
