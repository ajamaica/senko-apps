package com.usesenko.app.code.senko.cards

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.git.CodeGitHub
import com.usesenko.app.code.git.CodeGitMessages
import com.usesenko.app.code.git.GitHubFailure
import com.usesenko.app.code.ui.codeFailureString

/**
 * What an action card's note says, kept as a stable code in the card (never free text, and never anything the model,
 * the repository or GitHub wrote) and drawn in the person's language here: one of the codes below, `git:<code>` (a git
 * refusal, CodeGitMessages), `github:<kind>` (a GitHub failure, CodeGitHub.message) or `failure:<kind>` (another Code
 * failure).
 */
object CodeActionNotes {
    const val MESSAGE_EMPTY = "messageEmpty"
    const val AUTHOR_CHANGED = "authorChanged"
    const val STAGED_CHANGED = "stagedChanged"
    const val REMOTE_CHANGED = "remoteChanged"
    const val BRANCH_MOVED = "branchMoved"
    const val HEAD_NOT_ON_GITHUB = "headNotOnGitHub"
    const val PR_NEEDS_TITLE = "prNeedsTitle"
    const val PR_CHANGED = "prChanged"
    const val PR_CHANGED_ASK = "prChangedAsk"
    const val MACHINE_CHANGED = "machineChanged"
    const val RUN_BUSY = "runBusy"
    const val RUN_NOT_STARTED = "runNotStarted"
    const val RUN_NOT_FINISHED = "runNotFinished"
    const val OUTSIDE_MERGE = "outsideMerge"
    const val NO_REMOTE = "noRemote"
    const val FAILED = "failed"
    const val GIT_HOST_KEY_UNKNOWN = "gitHostKeyUnknown"
    const val GIT_HOST_KEY_CHANGED = "gitHostKeyChanged"

    /** The note for a failure: its git code, Dirty, or another Code failure. */
    fun of(error: Throwable): String = when (val failure = (error as? CodeFailureException)?.failure) {
        is CodeFailure.Git -> if (failure.error.code == "outsideMerge") OUTSIDE_MERGE else "git:" + failure.error.code
        is CodeFailure.Dirty -> "git:dirty"
        // A git remote's host key: the card says where it is checked (the Git tab's Pull or Push asks with its sheet).
        CodeFailure.HostKeyUnknown -> GIT_HOST_KEY_UNKNOWN
        CodeFailure.HostKeyChanged -> GIT_HOST_KEY_CHANGED
        null -> FAILED
        else -> "failure:" + failure::class.simpleName.orEmpty()
    }

    /** The note for a GitHub failure. */
    fun of(failure: GitHubFailure): String = "github:" + when (failure) {
        GitHubFailure.NotSignedIn -> "notSignedIn"
        is GitHubFailure.MissingScopes -> "missingScopes"
        is GitHubFailure.NoPushAccess -> "noPush"
        is GitHubFailure.PrExists -> "prExists"
        is GitHubFailure.RateLimited -> "rateLimited:" + failure.resetMillis
        GitHubFailure.Network -> "network"
        is GitHubFailure.Http -> "http:" + failure.status
        GitHubFailure.BadResponse -> "badResponse"
        GitHubFailure.InvalidRequest -> "invalid"
    }

    /** The GitHub failure a `github:` note stands for. */
    private fun gitHub(rest: String): GitHubFailure = when {
        rest == "notSignedIn" -> GitHubFailure.NotSignedIn
        rest == "missingScopes" -> GitHubFailure.MissingScopes(emptySet())
        rest == "noPush" -> GitHubFailure.NoPushAccess("")
        rest == "prExists" -> GitHubFailure.PrExists("")
        rest.startsWith("rateLimited:") -> GitHubFailure.RateLimited(rest.removePrefix("rateLimited:").toLongOrNull() ?: 0L)
        rest == "network" -> GitHubFailure.Network
        rest.startsWith("http:") -> GitHubFailure.Http(rest.removePrefix("http:").toIntOrNull() ?: 0)
        rest == "invalid" -> GitHubFailure.InvalidRequest
        else -> GitHubFailure.BadResponse
    }

    @Composable
    fun text(note: String): String = when (note) {
        MESSAGE_EMPTY -> stringResource(R.string.code_action_note_message_empty)
        AUTHOR_CHANGED -> stringResource(R.string.code_action_note_author_changed)
        STAGED_CHANGED -> stringResource(R.string.code_action_note_staged_changed)
        REMOTE_CHANGED -> stringResource(R.string.code_action_note_remote_changed)
        BRANCH_MOVED -> stringResource(R.string.code_git_stale)
        HEAD_NOT_ON_GITHUB -> stringResource(R.string.code_action_note_head_not_on_github)
        PR_NEEDS_TITLE -> stringResource(R.string.code_action_note_pr_needs_title)
        PR_CHANGED -> stringResource(R.string.code_action_note_pr_changed)
        PR_CHANGED_ASK -> stringResource(R.string.code_action_note_pr_changed_ask)
        MACHINE_CHANGED -> stringResource(R.string.code_action_note_machine_changed)
        RUN_BUSY -> stringResource(R.string.code_action_note_run_busy)
        RUN_NOT_STARTED -> stringResource(R.string.code_action_note_run_not_started)
        RUN_NOT_FINISHED -> stringResource(R.string.code_action_note_run_not_finished)
        OUTSIDE_MERGE -> stringResource(R.string.code_git_outside_merge)
        NO_REMOTE -> stringResource(R.string.code_git_no_remote)
        GIT_HOST_KEY_UNKNOWN -> stringResource(R.string.code_git_hostkey_card_unknown)
        GIT_HOST_KEY_CHANGED -> stringResource(R.string.code_git_hostkey_card_changed)
        else -> when {
            note == "git:dirty" -> stringResource(R.string.code_git_save_first)
            note.startsWith("git:") -> stringResource(CodeGitMessages.message(note.removePrefix("git:")))
            note.startsWith("github:") -> {
                val (id, argument) = CodeGitHub.message(gitHub(note.removePrefix("github:")))
                if (argument != null) stringResource(id, argument) else stringResource(id)
            }
            note.startsWith("failure:") -> stringResource(failureString(note.removePrefix("failure:")))
            else -> stringResource(R.string.code_git_failed)
        }
    }

    private fun failureString(kind: String): Int = when (kind) {
        "HostKeyUnknown" -> codeFailureString(CodeFailure.HostKeyUnknown)
        "HostKeyChanged" -> codeFailureString(CodeFailure.HostKeyChanged)
        "NotOpen" -> codeFailureString(CodeFailure.NotOpen)
        else -> R.string.code_git_failed
    }
}
