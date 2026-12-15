package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.git.CodeGitClient
import com.usesenko.app.code.git.FileDiff
import com.usesenko.app.code.git.GitFileStatus
import com.usesenko.app.code.git.GitOutgoing
import com.usesenko.app.code.git.GitPushResult
import com.usesenko.app.code.git.GitStatus
import com.usesenko.app.code.senko.cards.CodeActionCard
import com.usesenko.app.code.senko.cards.CodeActionNotes
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Senko's git tools for an open project (Phase 4 Task 10): `git_status` and `git_diff` read and answer at once;
 * `git_commit` and `git_push` only make a card (CodeActionCards) and wait for the person. The commit and the push
 * themselves are done here only from the card's own button (CodeActionCards.confirm), for exactly what the card shows: the
 * commit with the shown tree and parents (`expectTree`, `expectParents`), the push of the shown commit (`expect`) to the
 * URL the app stores for the remote, read again at the tap, after the person asked the remote what would be sent. No
 * tool takes a force flag, a token, a key or a URL, and no tool call touches the network. Engine calls run off the main
 * thread (CodeGitClient). Model-facing text is English (l10n-ok). iOS twin: Code/Senko/CodeGitTools.swift.
 */
@MainThread
class CodeGitTools(private val host: CodeEditorHost) {
    private val session = host.session
    private val git: CodeGitClient? = session?.let { CodeGitClient(it) }
    private val cards: CodeActionCards get() = host.actionCards
    private val project get() = host.project.id

    private suspend fun settings(): CodeProjectSettings = withContext(Dispatchers.IO) { host.projectSettings.settings(project) }

    private fun client(): CodeGitClient = git ?: throw CodeFailureException(CodeFailure.NotOpen)

    // git_status

    suspend fun status(): EditorHostToolResult = try {
        done(statusText(client().status()))
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: Exception) {
        failure(error)
    }

    // git_diff

    suspend fun diff(args: JSONObject): EditorHostToolResult {
        val raw = args.optString("path", "")
        val rel = host.agentTools.relative(raw)
        if (raw.isEmpty() || rel.isNullOrEmpty()) return CodeAgentTools.fail("invalid_args", "path must be a file of the project.")
        val staged = args.optBoolean("staged", false)
        return try {
            done(diffText(client().diff(rel, staged), staged))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            failure(error)
        }
    }

    // git_commit

    /** Stages `paths` (the index only: staging commits nothing), then makes the commit card for what is staged and waits for the person. */
    suspend fun commitTool(args: JSONObject, key: String): EditorHostToolResult {
        val message = args.optString("message", "")
        if (message.isBlank()) return CodeAgentTools.fail("invalid_args", "message is required.")
        val author = settings().commitIdentity
            ?: return CodeAgentTools.fail("no_identity", "The project has no commit author yet. Ask the user to add who commits are by in the Git tab.")
        if (args.has("paths")) {
            val value = args.get("paths")
            val paths = when (value) {
                is JSONArray -> (0 until value.length()).map { value.opt(it) as? String ?: return CodeAgentTools.fail("invalid_args", "paths must be project paths, one per line.") }
                is String -> value.split('\n', '\r').filter { it.isNotEmpty() }
                else -> return CodeAgentTools.fail("invalid_args", "paths must be project paths, one per line.")
            }
            // Every path is checked before any is staged.
            val relative = paths.map { raw -> host.agentTools.relative(raw)?.takeIf { it.isNotEmpty() } ?: return CodeAgentTools.fail("invalid_args", "$raw isn't a path in the project.") }
            for (rel in relative) {
                try {
                    client().stage(rel)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    return failure(error)
                }
            }
        }
        return when (val built = buildCommit(message, author)) {
            is Built.Refused -> built.result
            is Built.Card -> answer(cards.propose(key, built.card))
        }
    }

    /** A card, or why none can be made (what the model reads, and what a card being built again says). */
    sealed interface Built {
        data class Card(val card: CodeActionCard) : Built
        data class Refused(val result: EditorHostToolResult, val note: String? = null) : Built
    }

    suspend fun buildCommit(message: String, author: CodeCommitIdentity): Built = try {
        val status = client().status()
        if (status.outsideMerge) {
            // A merge started outside Senko: no parents from it, ever. The card says so and offers only the person's
            // Discard outside merge state.
            val plan = CodeActionCard.Commit(message, author, status.branch, tree = "", parents = emptyList(), files = emptyList())
            Built.Card(CodeActionCard(CodeActionCard.Kind.COMMIT, CodeActionCard.State.BLOCKED, commit = plan, note = CodeActionNotes.OUTSIDE_MERGE,
                outsideMerge = true))
        } else {
            val preview = client().commitPreview(message, author)
            // The branch the dry run saw (one read with the tree and parents): the commit goes only while it is still the one
            // checked out (`expectBranch`).
            val plan = CodeActionCard.Commit(message, author, preview.branch, preview.tree, preview.parents,
                preview.files.map { CodeActionCard.Commit.File(it.path, it.change) }, preview.truncated)
            Built.Card(CodeActionCard(CodeActionCard.Kind.COMMIT, CodeActionCard.State.READY, commit = plan))
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: Exception) {
        Built.Refused(failure(error), CodeActionNotes.of(error))
    }

    /** The card's Commit: exactly the shown tree on the shown parents and branch, with the message and author the card shows now. */
    suspend fun commit(key: String, card: CodeActionCard) {
        val plan = card.commit ?: return
        if (plan.message.isBlank()) {
            cards.set(key) { it.copy(state = CodeActionCard.State.READY, note = CodeActionNotes.MESSAGE_EMPTY) }
            return
        }
        if (settings().commitIdentity != plan.author) return cards.rebuild(key, card, CodeActionNotes.AUTHOR_CHANGED)
        try {
            // The engine binds the tree, the parents and the branch (`expectBranch`). A card for a detached HEAD sends no
            // branch, so the engine checks none: that HEAD is still detached is checked here, just before.
            if (plan.branch == null && client().status().branch != null) return cards.rebuild(key, card, CodeActionNotes.STAGED_CHANGED)
            val oid = client().commit(plan.message, plan.author, expectTree = plan.tree, expectParents = plan.parents, expectBranch = plan.branch)
            val branch = plan.branch ?: "(detached HEAD)"
            cards.ended(key, CodeActionCard.State.DONE, result = oid,
                answer = CodeActionCards.answer("status" to "done", "commit" to oid, "branch" to branch),
                later = "The person made your commit from its card: $oid on $branch.")
            host.workspace?.git?.refresh()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            when (gitCode(error)) {
                "stale" -> cards.rebuild(key, card, CodeActionNotes.STAGED_CHANGED)
                // A MERGE_HEAD planted after the card: it is built again, blocked, with no parents.
                "outsideMerge" -> cards.rebuild(key, card, null)
                else -> cards.ended(key, CodeActionCard.State.FAILED, note = CodeActionNotes.of(error),
                    answer = CodeActionCards.answer("status" to "failed", "reason" to reason(error)),
                    later = "Your commit card failed when the person tapped it: ${reason(error)}.")
            }
        }
    }

    suspend fun rebuildCommit(card: CodeActionCard): CodeActionCard {
        val plan = card.commit ?: return card
        val author = settings().commitIdentity ?: plan.author
        return when (val built = buildCommit(plan.message, author)) {
            is Built.Card -> built.card
            is Built.Refused -> card.copy(state = CodeActionCard.State.BLOCKED, note = built.note ?: CodeActionNotes.FAILED, pushCheck = null)
        }
    }

    /**
     * The person's Discard outside merge state on a commit card: the engine clears it (files and index untouched), then the
     * card is built again from what is staged now, as an ordinary commit.
     */
    suspend fun discardOutsideMerge(key: String, card: CodeActionCard) {
        try {
            client().discardOutsideMerge()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            cards.set(key) { it.copy(note = CodeActionNotes.of(error)) }
            return
        }
        host.workspace?.git?.refresh()
        cards.rebuild(key, card, null)
    }

    // git_push

    suspend fun pushTool(args: JSONObject, key: String): EditorHostToolResult = try {
        val status = client().status()
        val named = args.optString("branch", "").takeIf { args.has("branch") }
        val branch = named ?: status.branch ?: return CodeAgentTools.fail("detached", "HEAD is detached; name a branch to push.")
        val local = client().branches().firstOrNull { !it.remote && it.name == branch }
            ?: return CodeAgentTools.fail("invalid_args", "$branch isn't a local branch.")
        val remoteName = local.upstream?.substringBefore('/')?.takeIf { it.isNotEmpty() } ?: "origin"
        when (val built = buildPush(branch, remoteName, setUpstream = local.upstream == null)) {
            is Built.Refused -> built.result
            is Built.Card -> answer(cards.propose(key, built.card))
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: Exception) {
        failure(error)
    }

    /** The push card's first step: the stored remote, the branch and its exact commit. Nothing is read for "what goes". */
    suspend fun buildPush(branch: String, remoteName: String, setUpstream: Boolean): Built {
        val remotes = settings().remotes
        var name = remoteName
        var url = remotes[remoteName]
        if (url == null && setUpstream && remotes.size == 1) remotes.entries.first().let { name = it.key; url = it.value }
        val stored = url ?: return Built.Refused(CodeAgentTools.fail("no_remote",
            "Senko has no address stored for the remote $remoteName. Ask the user to push once from the Git tab, where they confirm the remote."),
            CodeActionNotes.NO_REMOTE)
        return try {
            val head = client().log(ref = branch, skip = 0, limit = 1).firstOrNull()?.oid
                ?: return Built.Refused(CodeAgentTools.fail("nothing_to_push", "$branch has no commits."))
            // What will be sent is never read from a ref on disk (`refs/remotes` is the agent's to write): the card asks the
            // remote only on the person's Check what will be sent (checkPush).
            Built.Card(CodeActionCard(CodeActionCard.Kind.PUSH, CodeActionCard.State.READY,
                push = CodeActionCard.Push(name, stored, branch, head, setUpstream)))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Built.Refused(failure(error), CodeActionNotes.of(error))
        }
    }

    /** The local head of [branch] now, or null. */
    private suspend fun localHead(branch: String): String? =
        runCatching { client().log(ref = branch, skip = 0, limit = 1).firstOrNull()?.oid }.getOrElse { if (it is CancellationException) throw it; null }

    /**
     * The card's Check what will be sent (the person's tap): the remote is asked (SE_GIT_OUTGOING, a job) at the stored URL
     * re-read now, for the head the card shows; its answer goes on the card, which must then be read again (a new version)
     * before Push. A changed URL or head builds the card again instead (the first step).
     */
    suspend fun checkPush(key: String, card: CodeActionCard) {
        val plan = card.push ?: return
        if (settings().remotes[plan.remoteName] != plan.url) return cards.rebuild(key, card, CodeActionNotes.REMOTE_CHANGED)
        if (localHead(plan.branch) != plan.head) return cards.rebuild(key, card, CodeActionNotes.BRANCH_MOVED)
        try {
            val stream = client().outgoing(plan.url, plan.branch, plan.head)
            val answer = CodeGitClient.finish(stream.events, GitOutgoing.serializer())
            val check = CodeActionCard.PushCheck(answer.remoteOid, answer.state,
                answer.commits.take(CodeActionCard.Push.MAX_COMMITS).map { CodeActionCard.Push.Line(it.oid, it.summary) },
                answer.count, answer.countExact, plan.head, answer.digest)
            cards.advance(key) { it.copy(pushCheck = check, note = null, changed = CodeActionCard.CHANGED_COMMITS) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            cards.set(key) { it.copy(note = CodeActionNotes.of(error)) }
        }
    }

    /**
     * The card's Push: the shown commit (`expect`) to the shown branch at the URL the app stores for the remote, read again
     * now; a changed URL or a moved branch builds the card again instead (back to the first step).
     */
    suspend fun push(key: String, card: CodeActionCard) {
        val plan = card.push ?: return
        val check = card.pushCheck
        if (check == null || !check.allowsPush || check.checkedHead != plan.head) {
            cards.set(key) { it.copy(state = CodeActionCard.State.READY) }
            return
        }
        // A check made before the engine named its answer (a card saved by an older build): nothing binds the list it
        // showed, so it is asked again first.
        val digest = check.digest ?: return cards.advance(key) { it.copy(state = CodeActionCard.State.READY, pushCheck = null, note = null) }
        if (settings().remotes[plan.remoteName] != plan.url) return cards.rebuild(key, card, CodeActionNotes.REMOTE_CHANGED)
        if (localHead(plan.branch) != plan.head) return cards.rebuild(key, card, CodeActionNotes.BRANCH_MOVED)
        try {
            // Bound to the list the card showed: the engine works it out again just before sending (`stale` otherwise).
            val stream = client().push(plan.url, plan.remoteName, plan.branch, expect = plan.head, setUpstream = plan.setUpstream,
                outgoing = com.usesenko.app.code.git.GitPushShown(check.remoteOid, check.count, digest))
            val result = CodeGitClient.finish(stream.events, GitPushResult.serializer())
            cards.ended(key, CodeActionCard.State.DONE, result = result.oid,
                answer = CodeActionCards.answer("status" to "done", "pushed" to result.oid, "branch" to plan.branch, "remote" to plan.remoteName),
                later = "The person pushed ${result.oid} to ${plan.remoteName}/${plan.branch} from your push card.")
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            when (gitCode(error)) {
                "stale" -> cards.rebuild(key, card, CodeActionNotes.BRANCH_MOVED)
                "noJob" -> cards.ended(key, CodeActionCard.State.FAILED, note = CodeActionNotes.of(error),
                    answer = CodeActionCards.answer("status" to "unknown", "reason" to "the push's outcome is unknown; check git_status"),
                    later = "The push from your card may or may not have gone through; check git_status.")
                else -> cards.ended(key, CodeActionCard.State.FAILED, note = CodeActionNotes.of(error),
                    answer = CodeActionCards.answer("status" to "failed", "reason" to reason(error)),
                    later = "Your push card failed when the person tapped it: ${reason(error)}.")
            }
        }
        host.workspace?.git?.refresh()
    }

    suspend fun rebuildPush(card: CodeActionCard): CodeActionCard {
        val plan = card.push ?: return card
        return when (val built = buildPush(plan.branch, plan.remoteName, plan.setUpstream)) {
            is Built.Card -> built.card
            is Built.Refused -> card.copy(state = CodeActionCard.State.BLOCKED, note = built.note ?: CodeActionNotes.FAILED, pushCheck = null)
        }
    }

    // Answers

    private fun done(text: String) = EditorHostToolResult(text, true)

    /** The card's outcome as the tool's result: done is a success; declined, waiting and failures are not. */
    fun answer(text: String) = EditorHostToolResult(text, text.contains("\"status\":\"done\""))

    private fun failure(error: Throwable) = CodeAgentTools.fail("git_" + code(error), reason(error))

    companion object {
        /** Most characters `git_diff` and `git_status` answer with (`file_read`'s default budget). */
        const val MAX_TEXT_CHARACTERS = 15_000
        /** Most files `git_status` lists per section. */
        const val MAX_STATUS_FILES = 200

        // l10n-ok: everything the model reads here is English.

        fun statusText(status: GitStatus): String {
            val lines = ArrayList<String>()
            if (status.branch != null) lines += "Branch: ${status.branch}" + (status.head?.let { " at $it" } ?: " (no commits yet)")
            else lines += "HEAD detached at ${status.head ?: "?"}"
            lines += status.upstream?.let { "Upstream: $it, ${status.ahead} ahead, ${status.behind} behind" } ?: "Upstream: none"
            if (status.shallow) lines += "Shallow history"
            if (status.merging) lines += "Merging: the next commit's parents are " + status.mergeParents.orEmpty().joinToString(", ")
            if (status.outsideMerge) lines += "A merge was started outside Senko (.git/MERGE_HEAD): its parents are never used, and a commit is refused until the user discards that state on a commit card or in the Git tab."
            fun section(name: String, files: List<GitFileStatus>, change: (GitFileStatus) -> String) {
                if (files.isEmpty()) return
                lines += "$name:"
                files.take(MAX_STATUS_FILES).forEach { lines += "  ${change(it)} ${it.path}" }
                if (files.size > MAX_STATUS_FILES) lines += "  … ${files.size - MAX_STATUS_FILES} more"
            }
            section("Staged", status.staged) { it.index.wire }
            section("Not staged", status.unstaged) { it.worktree.wire }
            section("Conflicted", status.conflicted) { "modified" }
            if (status.files.isEmpty()) lines += "Nothing to commit; the working folder is clean."
            if (status.truncated) lines += "(more files changed than are listed)"
            return capped(lines.joinToString("\n"))
        }

        fun diffText(diff: FileDiff, staged: Boolean): String {
            val text = StringBuilder("Diff of ${diff.path} (" + (if (staged) "staged, against HEAD" else "not staged, against the index") + ")\n")
            if (diff.binary) return text.append("Binary file (no lines shown).").toString()
            if (diff.hunks.isEmpty()) return text.append("No changes.").toString()
            for (hunk in diff.hunks) {
                text.append(hunk.header).append('\n')
                for (line in hunk.lines) text.append(line.kind).append(line.text).append('\n')
                if (text.length > MAX_TEXT_CHARACTERS) break
            }
            if (text.length > MAX_TEXT_CHARACTERS) return text.substring(0, MAX_TEXT_CHARACTERS) + "\n" + CodeContext.CUT_MARKER
            if (diff.truncated) text.append(CodeContext.CUT_MARKER)
            return text.toString()
        }

        /** [text] at most [MAX_TEXT_CHARACTERS], cut with Code's marker. */
        fun capped(text: String): String =
            if (text.length <= MAX_TEXT_CHARACTERS) text else text.substring(0, MAX_TEXT_CHARACTERS) + "\n" + CodeContext.CUT_MARKER

        /** The engine's git code of [error], if it is a git failure. */
        fun gitCode(error: Throwable): String? = ((error as? CodeFailureException)?.failure as? CodeFailure.Git)?.error?.code

        fun code(error: Throwable): String = when (val failure = (error as? CodeFailureException)?.failure) {
            is CodeFailure.Git -> failure.error.code
            is CodeFailure.Dirty -> "dirty"
            CodeFailure.NotOpen -> "unavailable"
            else -> "failed"
        }

        /** One English line for the model (never the engine's message, which can hold paths). */
        fun reason(error: Throwable): String = when (val failure = (error as? CodeFailureException)?.failure) {
            is CodeFailure.Git -> when (failure.error.code) {
                "rejected" -> "push rejected: pull first"
                "nothingToCommit" -> "nothing is staged to commit"
                "conflict" -> "conflicts are left in the index: " + failure.error.paths.take(20).joinToString(", ")
                "notRepo" -> "the project has no git repository of its own"
                "unsafeRepo" -> "the engine won't work on this repository"
                "auth" -> "the remote wants a sign-in Senko doesn't have, or refused it"
                "network" -> "couldn't reach the remote"
                "notFound" -> "nothing at the remote's address"
                "outsideMerge" -> "a merge was started outside Senko; the user discards its state first"
                else -> failure.error.code
            }
            is CodeFailure.Dirty -> "open files have unsaved edits: " + failure.paths.take(20).joinToString(", ")
            CodeFailure.HostKeyUnknown, CodeFailure.HostKeyChanged -> "the remote server's host key isn't trusted; the user checks it from the Git tab's Pull or Push"
            CodeFailure.NotOpen -> "the project isn't open"
            else -> "git couldn't do that"
        }
    }
}
