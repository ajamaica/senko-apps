package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.git.ChecksSummary
import com.usesenko.app.code.git.CodeChecksModel
import com.usesenko.app.code.git.CodeGitClient
import com.usesenko.app.code.git.CodeGitHub
import com.usesenko.app.code.git.CodeGitModel
import com.usesenko.app.code.git.GitHubCheckRun
import com.usesenko.app.code.git.GitHubClient
import com.usesenko.app.code.git.GitHubFailure
import com.usesenko.app.code.git.GitHubNames
import com.usesenko.app.code.git.GitStatus
import com.usesenko.app.code.senko.cards.CodeActionCard
import com.usesenko.app.code.senko.cards.CodeActionNotes
import com.usesenko.app.code.senko.cards.CodeChecksCard
import com.usesenko.app.code.senko.cards.codeCheckRows
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * Senko's GitHub tools for an open project (Phase 4 Task 10). `github_checks` reads the checks of a branch and answers with
 * names and summaries only (no URLs, no log text: failure context reaches the model only through Fix this's chip, in the
 * next request's note), and leaves a live checks card that carries its repository. `github_pr_create` only makes a
 * pull-request card and waits for the person: the pull request is created here only from the card's own button, with the
 * repository, head, base, title and body the card shows then, and only while the head branch is on GitHub at the commit
 * the card shows (it never pushes). The repository is the github.com one the app stores for the branch's remote
 * (CodeProjectSettings.remotes), never one the repository's config names. Model-facing text is English (l10n-ok). iOS
 * twin: Code/Senko/CodeGitHubTools.swift.
 */
@MainThread
class CodeGitHubTools(private val host: CodeEditorHost) {
    private val git: CodeGitClient? = host.session?.let { CodeGitClient(it) }
    private val cards: CodeActionCards get() = host.actionCards

    private fun client(): CodeGitClient = git ?: throw com.usesenko.app.code.core.CodeFailureException(com.usesenko.app.code.core.CodeFailure.NotOpen)

    /** The github.com repository of [remote]'s stored URL. */
    private suspend fun target(remote: String): Pair<String, String>? =
        withContext(Dispatchers.IO) { host.projectSettings.settings(host.project.id) }.remotes[remote]?.let(CodeGitModel::gitHubRepo)

    private fun remoteName(status: GitStatus) = status.upstreamRemote ?: "origin"

    // github_checks

    suspend fun checksTool(args: JSONObject, key: String): EditorHostToolResult = try {
        val status = client().status()
        val ref = args.optString("ref", "").takeIf { args.has("ref") } ?: status.branch
        if (ref == null || !GitHubNames.isBranch(ref)) CodeAgentTools.fail("invalid_args", "ref must be a branch name.")
        else {
            val target = target(remoteName(status))
            if (target == null) noGitHub
            else {
                val runs = withContext(Dispatchers.IO) { cards.github().checkRuns(target.first, target.second, ref, null) }?.runs.orEmpty()
                val rows = codeCheckRows(runs).map { CodeChecksCard.Check(it.name, it.status) }
                host.cards.update(key, host.chatSessionId) { it.copy(checks = CodeChecksCard(ref, rows, repo = "${target.first}/${target.second}")) }
                EditorHostToolResult(summary(runs), true)
            }
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (failure: GitHubFailure) {
        gitHubFailure(failure)
    } catch (error: Exception) {
        CodeAgentTools.fail("git_" + CodeGitTools.code(error), CodeGitTools.reason(error))
    }

    // github_pr_create

    suspend fun pullRequestTool(args: JSONObject, key: String): EditorHostToolResult {
        val title = args.optString("title", "")
        if (title.isBlank()) return CodeAgentTools.fail("invalid_args", "title is required.")
        val body = args.optString("body", "")
        return try {
            val status = client().status()
            val head = status.branch
            val headOid = status.head
            if (head == null || !GitHubNames.isBranch(head) || headOid == null) return CodeAgentTools.fail("detached", "Switch to a branch with commits first.")
            val remote = remoteName(status)
            val target = target(remote) ?: return noGitHub
            val base = args.optString("base", "").takeIf { args.has("base") }
            when (val built = buildPullRequest(target.first, target.second, remote, head, headOid, base, title, body)) {
                is CodeGitTools.Built.Refused -> built.result
                is CodeGitTools.Built.Card -> CodeGitTools(host).answer(cards.propose(key, built.card))
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            CodeAgentTools.fail("git_" + CodeGitTools.code(error), CodeGitTools.reason(error))
        }
    }

    suspend fun buildPullRequest(owner: String, repo: String, remote: String, head: String, headOid: String, base: String?,
                                 title: String, body: String): CodeGitTools.Built {
        val client = cards.github()
        return try {
            val repository = withContext(Dispatchers.IO) { client.repository(owner, repo) }
            val local = runCatching { client().branches() }.getOrElse { if (it is CancellationException) throw it; emptyList() }
                .filter { !it.remote && it.name != head }.map { it.name }
            val bases = (listOf(repository.defaultBranch) + local).filter { GitHubNames.isBranch(it) && it != head }.distinct()
            val chosen = base?.takeIf { it in bases } ?: bases.firstOrNull() ?: repository.defaultBranch
            val onGitHub = withContext(Dispatchers.IO) { client.branchHead(owner, repo, head) }
            val plan = CodeActionCard.PullRequest(owner, repo, remote, head, headOid, chosen, title, body, bases)
            var card = CodeActionCard(CodeActionCard.Kind.PULL_REQUEST, CodeActionCard.State.READY, pullRequest = plan)
            if (onGitHub != headOid) card = card.copy(state = CodeActionCard.State.BLOCKED, note = CodeActionNotes.HEAD_NOT_ON_GITHUB)
            CodeGitTools.Built.Card(card)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: GitHubFailure) {
            CodeGitTools.Built.Refused(gitHubFailure(failure), CodeActionNotes.of(failure))
        } catch (error: Exception) {
            CodeGitTools.Built.Refused(CodeAgentTools.fail("github_failed", "GitHub couldn't be reached."), CodeActionNotes.of(GitHubFailure.Network))
        }
    }

    /**
     * The card's Open pull request: with the title, body and base the card shows now, and only while the branch is still
     * at the shown commit here and on GitHub and the stored remote is still that repository.
     */
    suspend fun open(key: String, card: CodeActionCard) {
        val plan = card.pullRequest ?: return
        if (plan.title.isBlank() || plan.base == plan.head || !GitHubNames.isBranch(plan.base)) {
            cards.set(key) { it.copy(state = CodeActionCard.State.READY, note = CodeActionNotes.PR_NEEDS_TITLE) }
            return
        }
        val localHead = runCatching { client().log(ref = plan.head, skip = 0, limit = 1).firstOrNull()?.oid }
            .getOrElse { if (it is CancellationException) throw it; null }
        val now = target(plan.remoteName)
        if (now == null || now.first != plan.owner || now.second != plan.repo || localHead != plan.headOid) {
            return cards.rebuild(key, card, CodeActionNotes.PR_CHANGED)
        }
        val client = cards.github()
        try {
            if (withContext(Dispatchers.IO) { client.branchHead(plan.owner, plan.repo, plan.head) } != plan.headOid) {
                return cards.rebuild(key, card, CodeActionNotes.PR_CHANGED)
            }
            val pull = withContext(Dispatchers.IO) { client.createPullRequest(plan.owner, plan.repo, plan.title, plan.body, plan.head, plan.base) }
            val page = CodeGitHub.pullPage(plan.owner, plan.repo, pull.number)
            cards.ended(key, CodeActionCard.State.DONE, result = "#${pull.number}",
                answer = CodeActionCards.answer(*listOfNotNull("status" to "done", "number" to pull.number, page?.let { "url" to it }).toTypedArray()),
                later = "The person opened pull request #${pull.number} from your card.")
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: GitHubFailure) {
            cards.ended(key, CodeActionCard.State.FAILED, note = CodeActionNotes.of(failure),
                answer = CodeActionCards.answer("status" to "failed", "reason" to reason(failure)),
                later = "Your pull request card failed when the person tapped it: ${reason(failure)}.")
        } catch (error: Exception) {
            cards.ended(key, CodeActionCard.State.FAILED, note = CodeActionNotes.of(GitHubFailure.Network),
                answer = CodeActionCards.answer("status" to "failed", "reason" to "GitHub couldn't be reached"),
                later = "Your pull request card failed: GitHub couldn't be reached.")
        }
    }

    suspend fun rebuildPullRequest(card: CodeActionCard): CodeActionCard {
        val plan = card.pullRequest ?: return card
        val headOid = runCatching { client().log(ref = plan.head, skip = 0, limit = 1).firstOrNull()?.oid }
            .getOrElse { if (it is CancellationException) throw it; null }
        val target = target(plan.remoteName)
        if (target == null || headOid == null) return card.copy(state = CodeActionCard.State.BLOCKED, note = CodeActionNotes.PR_CHANGED_ASK)
        return when (val built = buildPullRequest(target.first, target.second, plan.remoteName, plan.head, headOid, plan.base, plan.title, plan.body)) {
            is CodeGitTools.Built.Card -> built.card
            is CodeGitTools.Built.Refused -> card.copy(state = CodeActionCard.State.BLOCKED, note = built.note ?: CodeActionNotes.PR_CHANGED_ASK)
        }
    }

    private val noGitHub: EditorHostToolResult
        get() = CodeAgentTools.fail("no_github_remote", "The branch's remote isn't a github.com repository Senko has stored. Ask the user to push once from the Git tab.")

    companion object {
        const val MAX_SUMMARY_CHARACTERS = 500
        /** Failed checks the answer names at most. */
        const val MAX_FAILED = 20

        // l10n-ok: everything the model reads here is English.

        /** `{"checks":n,"failed":[{"name","summary"}],"state":"failed"|"passed"|"pending"}`: names and summaries as plain text, no links. */
        fun summary(runs: List<GitHubCheckRun>): String {
            val failed = runs.filter { it.isFailure }
            val state = when {
                failed.isNotEmpty() -> "failed"
                CodeChecksModel.summary(runs) == ChecksSummary.Passed -> "passed"
                else -> "pending"
            }
            // The whole answer stays within file_read's budget: failed checks past it (or past MAX_FAILED) are counted, not listed.
            val list = ArrayList<Map<String, String>>()
            var used = 0
            for (run in failed.take(MAX_FAILED)) {
                val text = GitHubClient.plain(run.summary ?: run.title ?: run.conclusion ?: "")
                val entry = mapOf("name" to GitHubClient.plain(run.name),
                    "summary" to if (text.length > MAX_SUMMARY_CHARACTERS) text.take(MAX_SUMMARY_CHARACTERS) + CodeContext.CUT_MARKER else text)
                val size = entry.values.sumOf { it.length }
                if (used + size > CodeGitTools.MAX_TEXT_CHARACTERS) break
                used += size
                list += entry
            }
            val values = mutableListOf<Pair<String, Any?>>("state" to state, "checks" to runs.size, "failed" to list)
            if (failed.size > list.size) values += "moreFailed" to (failed.size - list.size)
            return CodeActionCards.answer(*values.toTypedArray())
        }

        fun reason(failure: GitHubFailure): String = when (failure) {
            GitHubFailure.NotSignedIn -> "GitHub isn't connected, or refused the token; the user connects it in Settings › Integrations"
            is GitHubFailure.MissingScopes -> "the GitHub token lacks access Code needs"
            is GitHubFailure.NoPushAccess -> "the account can't push to this repository"
            is GitHubFailure.PrExists -> "a pull request for this branch is already open"
            is GitHubFailure.RateLimited -> "GitHub asked to wait (rate limit)"
            GitHubFailure.Network -> "GitHub couldn't be reached"
            is GitHubFailure.Http -> "GitHub answered ${failure.status}"
            GitHubFailure.InvalidRequest -> "a name, branch or title GitHub won't take"
            GitHubFailure.BadResponse -> "GitHub's answer couldn't be read"
        }

        fun gitHubFailure(failure: GitHubFailure) = CodeAgentTools.fail("github_failed", reason(failure))
    }
}
