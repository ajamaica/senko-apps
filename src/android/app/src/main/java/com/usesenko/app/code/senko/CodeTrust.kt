package com.usesenko.app.code.senko

import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeRisk
import com.usesenko.app.code.core.CodeSession
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The trust table (spec §4.4) for what Senko does in a Code project. Reading, searching and editing never ask (edits get
 * a diff card with Undo). A shell command asks when the engine's classifier (SE_CLASSIFY_COMMAND, default deny) finds a
 * risk: commit, push, opening a PR, deleting files, rewriting history, installing packages, or `unparsed` (it can't tell
 * what runs). Deleting a file always asks. Build machines ask once per project. This guards against mistakes and
 * plausible risky commands, not a hostile agent: project commands (`npm test`, `make`, `python x.py`) run project code
 * without asking. iOS twin: Code/Senko/CodeTrust.swift.
 */
object CodeTrust {
    /** What a shell command needs: nothing (it runs), or the person's yes for these risks. */
    sealed interface ShellAction {
        data object Run : ShellAction
        data class Ask(val risks: List<CodeRisk>) : ShellAction
    }

    /** How long the classifier may take before the command asks as `unparsed`. */
    const val CLASSIFY_TIMEOUT_MILLIS = 10_000L

    /** Where the classifier runs: its native call can't be interrupted, so a timeout leaves it to finish here. */
    private val classifying = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /**
     * Classifies [command] as it would run in the project root (script files it runs are read from there), off the main
     * thread. Any failure of the classifier (too long, the project closing) or a timeout asks, as `unparsed`.
     */
    suspend fun action(command: String, session: CodeSession, timeoutMillis: Long = CLASSIFY_TIMEOUT_MILLIS): ShellAction {
        val job = classifying.async { runCatching { session.classify(command) } }
        val risks = withTimeoutOrNull(timeoutMillis) { job.await() }?.getOrNull() ?: return ShellAction.Ask(listOf(CodeRisk.UNPARSED))
        return if (risks.isEmpty()) ShellAction.Run else ShellAction.Ask(risks)
    }

    /** The model's words for what a denied command would have done. English: only the model reads it. */
    fun describe(risks: List<CodeRisk>): String = risks.joinToString(", ") { risk ->
        // l10n-ok: model-only text.
        when (risk) {
            CodeRisk.COMMIT -> "a commit"
            CodeRisk.PUSH -> "a push"
            CodeRisk.OPEN_PR -> "opening a pull request"
            CodeRisk.DELETE_FILES -> "deleting files"
            CodeRisk.REWRITE_HISTORY -> "rewriting git history"
            CodeRisk.INSTALL_PACKAGES -> "installing packages"
            CodeRisk.UNPARSED -> "a command Senko can't check"
        }
    }

    /**
     * One line for the person under a command that asks (the approval bar now, Task 8's card later): what the command
     * does that Senko asks about. It describes the command; it doesn't promise the check catches everything.
     */
    @StringRes
    fun explanation(risk: CodeRisk): Int = when (risk) {
        CodeRisk.COMMIT -> R.string.code_approve_risk_commit
        CodeRisk.PUSH -> R.string.code_approve_risk_push
        CodeRisk.OPEN_PR -> R.string.code_approve_risk_open_pr
        CodeRisk.DELETE_FILES -> R.string.code_approve_risk_delete_files
        CodeRisk.REWRITE_HISTORY -> R.string.code_approve_risk_rewrite_history
        CodeRisk.INSTALL_PACKAGES -> R.string.code_approve_risk_install_packages
        CodeRisk.UNPARSED -> R.string.code_approve_risk_unparsed
    }
}
