package com.usesenko.app.code.senko.cards

import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeHunk
import com.usesenko.app.code.core.CodeTextDiff
import com.usesenko.app.code.senko.CodeApprovalRequest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

// The cards Senko's work shows in a Code chat, in place of the tool rows (CodeEditorHost.Card). The host builds every
// card from its own record of what ran (the text before and after an edit, the command it ran and its output, the
// request it asked): nothing here is parsed from what the model wrote, and every field is drawn as plain text. Kept per
// project in `cards.json` (CodeCardStore). iOS twin: Code/Senko/Cards/CodeCards.swift.

/** Why Undo wrote nothing. */
@Serializable
enum class CodeUndoRefusal {
    /** The file changed where Senko edited it (or, for a cut-short diff, at all). */
    @SerialName("changed") CHANGED,
    /** The project isn't open, or the file is gone. */
    @SerialName("unavailable") UNAVAILABLE,
    /** The editor refused the change, or the save failed. */
    @SerialName("failed") FAILED,
}

/** One file Senko changed (or wants to change): the engine's line diff of the host's before and after text. */
@Serializable
data class CodeDiffCard(
    val path: String,
    val hunks: List<CodeHunk>,
    val added: Int,
    val removed: Int,
    /** The diff is cut short (over 200 hunks, a text over 2 MiB, or it failed): Undo works only while the file is exactly as Senko left it. */
    val truncated: Boolean,
    /** The buffer's revision just after Senko's edit (null for a pending suggestion). */
    val revisionAfter: Long?,
    val state: State,
    /** The pending suggestion this card shows ([com.usesenko.app.code.senko.CodePendingSuggestions.Pending.id]), while it waits. */
    val pendingId: String? = null,
    /** Why the last Undo wrote nothing ([State.UNDO_REFUSED]). */
    val refusal: CodeUndoRefusal? = null,
    /** The store let go of its hunks (older than the newest [CodeCardStore.MAX_HUNK_CARDS] diff cards). */
    val detailsDropped: Boolean = false,
) {
    @Serializable
    enum class State {
        /** Senko's edit landed. */
        @SerialName("applied") APPLIED,
        /** The person marked it reviewed (Keep); it changes nothing else. */
        @SerialName("kept") KEPT,
        @SerialName("undone") UNDONE,
        /** Undo found the file changed where Senko edited it; nothing was written. */
        @SerialName("undoRefused") UNDO_REFUSED,
        /** Waiting for the person (they were typing in that file). */
        @SerialName("pending") PENDING,
        @SerialName("accepted") ACCEPTED,
        @SerialName("rejected") REJECTED,
        /** Accept found the file changed where the suggestion applies; nothing was written. */
        @SerialName("outOfDate") OUT_OF_DATE,
    }

    /** Undo is offered on the card. */
    val undoable: Boolean get() = state == State.APPLIED || state == State.KEPT || state == State.ACCEPTED

    /** The diff has changes Undo can find by their lines. */
    val hasHunks: Boolean get() = !truncated && hunks.isNotEmpty() && added + removed > 0

    /** Where Open in Code puts the caret: the first changed line (0-based, in the text after the edit). */
    val firstLine: Int get() = hunks.firstOrNull()?.newStart?.coerceAtLeast(0) ?: 0

    companion object {
        fun of(path: String, diff: CodeTextDiff, revisionAfter: Long?, state: State, pendingId: String? = null) =
            CodeDiffCard(path, diff.hunks, diff.added, diff.removed, diff.truncated, revisionAfter, state, pendingId)
    }
}

/** A shell command Senko ran in the project. */
@Serializable
data class CodeCommandCard(
    val command: String,
    /** Where it ran: "device" (this device's runtime), or a build machine's id (its UUID string). */
    val target: String,
    /** The process's exit status; null when it never finished (stopped, or the shell failed to start). */
    val exitCode: Int?,
    /** The last lines of its output (at most [TAIL_LINES]), as plain text. */
    val tail: List<String>,
    /** The whole output, kept in the project's app data ([CodeCardStore.transcript]). */
    val transcriptId: String,
    /** The build machine's name and `user@host:port` when it ran there (null on this device): untrusted text. */
    val machineName: String? = null,
    val machineAddress: String? = null,
) {
    companion object {
        const val TAIL_LINES = 12
        const val DEVICE_TARGET = "device"
    }
}

/** A commit and its push and pull request, as Phase 3's debug fixtures show it (Senko's own commits are action cards, CodeActionCard). */
@Serializable
data class CodeCommitCard(val message: String, val branch: String, val pushed: Boolean, val prUrl: String? = null)

/**
 * The checks of a branch. With [repo] (`owner/name` on github.com) the card shows the live checks of [branch]
 * (CodeChecksModel); without, the checks it was made with.
 */
@Serializable
data class CodeChecksCard(val branch: String, val checks: List<Check>, val repo: String? = null) {
    /** [repo] split, when both parts are names GitHub allows (GitHubNames); null otherwise. */
    val ownerAndRepo: Pair<String, String>?
        get() {
            val parts = repo?.split("/") ?: return null
            if (parts.size != 2 || !com.usesenko.app.code.git.GitHubNames.isOwner(parts[0]) ||
                !com.usesenko.app.code.git.GitHubNames.isRepo(parts[1])) return null
            return parts[0] to parts[1]
        }

    /** [status]: "passed", "failed", "running" or "pending". */
    @Serializable
    data class Check(val name: String, val status: String, val url: String? = null)
}

/** Something Senko asked before doing it, and the answer: null while it waits (or when the app ended before an answer, which counted as a no). */
@Serializable
data class CodeApprovalCard(val request: CodeApprovalRequest, val decision: Boolean? = null)

/**
 * What one of Senko's language-server questions came to (Phase 5 Task 10): which tool, and Senko's own summary of the
 * answer (counts only). No text of the server's is kept here: the card shows the tool's title and these counts.
 */
@Serializable
data class CodeLookupCard(
    val tool: Tool,
    val outcome: Outcome,
    /** [Outcome.FOUND]: how many locations; [more]: some were left out of what Senko got. */
    val count: Int = 0,
    val more: Boolean = false,
    /** [Outcome.PROBLEMS]: the counts, and whether the server had reported on Senko's latest change. */
    val errors: Int = 0,
    val warnings: Int = 0,
    val others: Int = 0,
    val settled: Boolean = true,
) {
    @Serializable
    enum class Tool {
        @SerialName("diagnostics") DIAGNOSTICS,
        @SerialName("definition") DEFINITION,
        @SerialName("references") REFERENCES,
    }

    @Serializable
    enum class Outcome {
        @SerialName("found") FOUND,
        @SerialName("nothing") NOTHING,
        @SerialName("problems") PROBLEMS,
        /** The server isn't running (its start card is on an earlier row). */
        @SerialName("needsServer") NEEDS_SERVER,
        /** Code has no server for the file's language. */
        @SerialName("noServer") NO_SERVER,
        @SerialName("failed") FAILED,
    }
}

/**
 * A language server Senko's question needed and found not running (Phase 5 Task 10): its start card on the call's row.
 * The card itself ([com.usesenko.app.code.ui.CodeServerStartCard]) lives in the host while the project is open; read back
 * after a relaunch it is made again restored, inert until the person's Check again. [machine] null: no build machine was
 * chosen for the language, and the row says where to choose one (nothing to start).
 */
@Serializable
data class CodeServerStartRecord(val server: String, val serverName: String, val language: String, val machine: String? = null)

/**
 * What one tool call left: the approval it asked for and the card of what it did. Kept under a key the host makes for
 * the call ([CodeCardStore.mint]), never under the provider's tool-use id, which some servers reuse across turns.
 */
@Serializable
data class CodeCardRecord(
    /** The chat session the call belongs to (entries of a deleted chat are dropped). */
    val sessionId: String? = null,
    /** The provider's tool-use id the call's row carries, its tool name and the order the host saw the call in. */
    val providerId: String? = null,
    val family: String? = null,
    val seq: Long? = null,
    val approval: CodeApprovalCard? = null,
    val diff: CodeDiffCard? = null,
    val command: CodeCommandCard? = null,
    val commit: CodeCommitCard? = null,
    val checks: CodeChecksCard? = null,
    /** A commit, push, pull request or build-machine run Senko proposed: only the person's tap on it does it. */
    val action: CodeActionCard? = null,
    /** A language-server question Senko asked (Phase 5 Task 10). */
    val lookup: CodeLookupCard? = null,
    /** The start card a question raised when its server wasn't running (Phase 5 Task 10). */
    val serverStart: CodeServerStartRecord? = null,
) {
    /** Nothing to draw: the row is today's tool row. */
    val isEmpty: Boolean get() = approval == null && diff == null && command == null && commit == null && checks == null && action == null &&
        lookup == null && serverStart == null
}

/**
 * Every button a card (or the editor's suggestion bar, or the approval banner) has: its icon, its label and its test id,
 * in one place, so none goes without an icon. [icon] null is the ember Senko mark (Senko's own actions). The icons are
 * Material Symbols drawn by [CodeCardIcons].
 */
enum class CodeCardAction(val id: String, @StringRes val label: Int, val icon: CodeCardIcon?) {
    DIFF_OPEN("code.card.diff.open", R.string.code_card_open_in_code, CodeCardIcon.OPEN),
    DIFF_KEEP("code.card.diff.keep", R.string.code_card_keep, CodeCardIcon.CHECK),
    DIFF_UNDO("code.card.diff.undo", R.string.code_card_undo, CodeCardIcon.UNDO),
    DIFF_EDIT("code.card.diff.edit", R.string.code_card_edit, CodeCardIcon.EDIT),
    DIFF_ACCEPT("code.card.diff.accept", R.string.code_card_accept, CodeCardIcon.CHECK),
    DIFF_REJECT("code.card.diff.reject", R.string.code_card_reject, CodeCardIcon.CLOSE),
    DIFF_MORE("code.card.diff.more", R.string.code_card_show_all, CodeCardIcon.EXPAND),
    COMMAND_RUN("code.card.command.run", R.string.code_card_open_in_run, CodeCardIcon.TERMINAL),
    COMMIT_PUSH("code.card.commit.push", R.string.code_card_push, CodeCardIcon.PUSH),
    COMMIT_OPEN_PR("code.card.commit.pr", R.string.code_card_open_pr, CodeCardIcon.PULL_REQUEST),
    COMMIT_CONFIRM("code.card.commit.confirm", R.string.code_git_commit, CodeCardIcon.SEAL),
    COMMIT_CANCEL("code.card.commit.cancel", R.string.code_cancel, CodeCardIcon.CLOSE),
    COMMIT_DISCARD_MERGE("code.card.commit.discardMerge", R.string.code_git_discard_outside_merge, CodeCardIcon.DELETE),
    PUSH_CHECK("code.card.push.check", R.string.code_action_check_push, CodeCardIcon.SEARCH),
    PUSH_CONFIRM("code.card.push.confirm", R.string.code_card_push, CodeCardIcon.PUSH),
    PUSH_CANCEL("code.card.push.cancel", R.string.code_cancel, CodeCardIcon.CLOSE),
    PR_CONFIRM("code.card.pr.confirm", R.string.code_card_open_pr, CodeCardIcon.PULL_REQUEST),
    PR_CANCEL("code.card.pr.cancel", R.string.code_cancel, CodeCardIcon.CLOSE),
    MACHINE_ONCE("code.card.machine.once", R.string.code_action_run_once, CodeCardIcon.PLAY),
    MACHINE_DENY("code.card.machine.deny", R.string.code_action_dont_run, CodeCardIcon.CLOSE),
    ACTION_REFRESH("code.card.action.refresh", R.string.code_action_check_again, CodeCardIcon.REFRESH),
    ACTION_DISMISS("code.card.action.dismiss", R.string.code_dismiss, CodeCardIcon.CLOSE),
    ACTION_EDIT("code.card.action.edit", R.string.code_card_edit, CodeCardIcon.EDIT),
    CHECKS_FIX("code.card.checks.fix", R.string.code_card_fix_this, null),
    APPROVE_ALLOW("code.approve.allow", R.string.code_approve_allow, CodeCardIcon.CHECK),
    APPROVE_DENY("code.approve.deny", R.string.code_approve_deny, CodeCardIcon.CLOSE),
    PENDING_ACCEPT("code.pending.accept", R.string.code_card_accept, CodeCardIcon.CHECK),
    PENDING_REJECT("code.pending.reject", R.string.code_card_reject, CodeCardIcon.CLOSE),
    PENDING_SHOW("code.pending.show", R.string.code_card_show, CodeCardIcon.SHOW),
    BANNER_SHOW("code.approve.banner.show", R.string.code_card_review, null),
    TRANSCRIPT_CLOSE("code.transcript.close", R.string.code_close, CodeCardIcon.CLOSE),
}

/** The icons card buttons use (drawn by [CodeCardIcons.vector]). */
enum class CodeCardIcon { OPEN, CHECK, UNDO, EDIT, CLOSE, EXPAND, TERMINAL, PUSH, PULL_REQUEST, SHOW, SEAL, DELETE, SEARCH, PLAY, REFRESH }
