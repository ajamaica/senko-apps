package com.usesenko.app.code.git

import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.ui.codeFailureString

/**
 * The Git tab's sentences. None of them holds anything from the repository or a remote (no path, branch, message or
 * address): those are shown beside them, through CodeVisibleText. iOS twin: Code/Git/CodeGitMessages.swift.
 */
object CodeGitMessages {
    /** One sentence for a git refusal or a job's failure, by its code; other failures by Code's own sentence. */
    @StringRes
    fun message(failure: CodeFailure): Int = when (failure) {
        is CodeFailure.Dirty -> R.string.code_git_save_first
        is CodeFailure.Git -> message(failure.error.code)
        else -> codeFailureString(failure)
    }

    @StringRes
    fun message(code: String): Int = when (code) {
        "notRepo" -> R.string.code_git_not_repo
        "unsafeRepo" -> R.string.code_git_unsafe
        "conflict" -> R.string.code_git_conflict
        "staleHunk" -> R.string.code_git_stale_hunk
        "nothingToCommit" -> R.string.code_git_nothing_to_commit
        "checkoutIncomplete" -> R.string.code_git_checkout_incomplete
        "markersRemain" -> R.string.code_git_markers_remain
        "notMerging", "merging" -> R.string.code_git_merging_now
        "badRemote" -> R.string.code_git_bad_remote
        "auth" -> R.string.code_git_auth
        // A refused redirect reads as either: one sentence for both.
        "network", "unsupportedUrl" -> R.string.code_git_network
        "tls" -> R.string.code_git_tls
        "notFound" -> R.string.code_git_not_found
        "rejected" -> R.string.code_git_rejected
        "stale" -> R.string.code_git_stale
        "tooLarge" -> R.string.code_git_too_large
        "cancelled" -> R.string.code_git_cancelled
        "noJob" -> R.string.code_git_no_job
        "badRequest", "invalid" -> R.string.code_git_invalid
        "outsideMerge" -> R.string.code_git_outside_merge
        else -> R.string.code_git_failed
    }
}
