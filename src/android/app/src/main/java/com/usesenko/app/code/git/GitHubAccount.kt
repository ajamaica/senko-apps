package com.usesenko.app.code.git

import kotlinx.serialization.Serializable

// What Code knows of the person's GitHub account and of their repositories, pull requests and checks, as GitHubClient
// reads them from the REST API (decoded leniently: an entry that doesn't fit is dropped, never the page). None of these
// holds the token. iOS twin: Code/Git/GitHubAccount.swift.

/** The signed-in account: who commits, and what the token may do. */
@Serializable
data class GitHubAccount(
    val login: String,
    val name: String?,
    val id: Long,
    /** The address commits are made with: the account's primary, verified, public address, else GitHub's noreply one. */
    val commitEmail: String,
    val tokenKind: TokenKind,
    /** A classic token's scopes; null when GitHub didn't say (fine-grained tokens). */
    val scopes: Set<String>?,
) {
    enum class TokenKind {
        /** `ghp_…` and other OAuth tokens: GitHub lists their scopes (`X-OAuth-Scopes`). */
        CLASSIC,
        /** `github_pat_…`: permissions per repository, no scopes to check. */
        FINE_GRAINED,
    }

    /** The required scopes a classic token lacks; none for a fine-grained token or unknown scopes. */
    val missingScopes: Set<String>
        get() = if (tokenKind == TokenKind.CLASSIC && scopes != null) REQUIRED_SCOPES - scopes else emptySet()

    companion object {
        /** What Code needs a classic token to have: push (`repo`) and changing workflow files (`workflow`). */
        val REQUIRED_SCOPES = setOf("repo", "workflow")

        /** GitHub's private commit address for an account. */
        fun noreplyEmail(id: Long, login: String) = "$id+$login@users.noreply.github.com"
    }
}

/** One repository the account can reach. */
data class GitHubRepo(
    val id: Long,
    val name: String,
    /** `owner/name`, checked to be safe in `https://github.com/<fullName>.git`. */
    val fullName: String,
    val owner: String,
    val isPrivate: Boolean,
    val defaultBranch: String,
    val htmlUrl: String?,
    /** Whether the account may push; null when GitHub didn't say. */
    val canPush: Boolean?,
    val pushedAt: String?,
)

/** One page of repositories and the next page's number. */
data class GitHubRepoPage(val repos: List<GitHubRepo>, val next: Int?)

/** A pull request GitHub made. */
data class GitHubPull(
    val number: Int,
    val htmlUrl: String,
    val state: String,
    val title: String,
    val head: String,
    val base: String,
    val draft: Boolean,
)

/** One check run of a commit. */
data class GitHubCheckRun(
    val id: Long,
    val name: String,
    /** `queued`, `in_progress`, `completed`, `waiting`, `requested` or `pending`. */
    val status: String,
    /** Once completed: `success`, `failure`, `neutral`, `cancelled`, `skipped`, `timed_out`, `action_required`, … */
    val conclusion: String?,
    val htmlUrl: String?,
    val detailsUrl: String?,
    /** The app that made it (`github-actions` has a job log). */
    val appSlug: String?,
    val title: String?,
    val summary: String?,
    val annotationsCount: Int,
) {
    val isCompleted: Boolean get() = status == "completed"
    val isFailure: Boolean get() = isCompleted && conclusion in FAILING_CONCLUSIONS

    companion object {
        val FAILING_CONCLUSIONS = setOf("failure", "timed_out", "cancelled", "action_required", "startup_failure")
    }
}

/** A commit's check runs and the answer's ETag. */
data class GitHubCheckRuns(val runs: List<GitHubCheckRun>, val etag: String?)

/**
 * Why a GitHub request didn't give an answer. The messages and [toString] name no repository, URL or token: exceptions
 * end up in crash reports and logs.
 */
sealed class GitHubFailure(code: String) : Exception("GitHubFailure.$code") {
    /** No token, or GitHub refused it (401). */
    data object NotSignedIn : GitHubFailure("notSignedIn")

    /** A classic token without these scopes. */
    data class MissingScopes(val scopes: Set<String>) : GitHubFailure("missingScopes") {
        override fun toString() = "GitHubFailure.missingScopes(${scopes.sorted().joinToString(",")})"
    }

    /** The account can read the repository (`owner/name`) but not push to it. */
    data class NoPushAccess(val repo: String) : GitHubFailure("noPushAccess") {
        override fun toString() = "GitHubFailure.noPushAccess"
    }

    /** An open pull request for the branch already exists, at this page. */
    data class PrExists(val url: String) : GitHubFailure("prExists") {
        override fun toString() = "GitHubFailure.prExists"
    }

    /** Out of requests until [resetMillis] (epoch milliseconds). */
    data class RateLimited(val resetMillis: Long) : GitHubFailure("rateLimited") {
        override fun toString() = "GitHubFailure.rateLimited"
    }

    /** Any other HTTP status. */
    data class Http(val status: Int) : GitHubFailure("http($status)") {
        override fun toString() = "GitHubFailure.http($status)"
    }

    /** A name, branch or text Code won't send (checked before any request). */
    data object InvalidRequest : GitHubFailure("invalidRequest")

    /** An answer Code couldn't read, too large, or a redirect it won't follow. */
    data object BadResponse : GitHubFailure("badResponse")

    /** No connection. */
    data object Network : GitHubFailure("network")
}
