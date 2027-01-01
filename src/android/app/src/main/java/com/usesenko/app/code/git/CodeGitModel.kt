package com.usesenko.app.code.git

import android.util.Log
import androidx.annotation.StringRes
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeGitError
import com.usesenko.app.code.core.CodeJobProgress
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.senko.CodeCommitIdentity
import com.usesenko.app.code.senko.CodeGitTools
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.ui.codeErrorString
import java.net.URI
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer

/** What the Git tab needs from its workspace (CodeWorkspaceModel). */
interface CodeGitHost {
    /** Reads the open files and the tree again (SE_RESCAN): clean tabs reload after a checkout, pull, stash, resolve or abort. */
    suspend fun foregrounded()

    /** Saves every dirty tab now (the workspace's autosave path). */
    suspend fun saveNow()

    /** The file in the editor (its tab), shown. */
    suspend fun edit(path: String)

    /** The title's branch follows the Git tab (a short id when detached). */
    fun gitBranchChanged(branch: String?)
}

/**
 * What the Git tab shows and does for one open project. Every engine call goes through [CodeGitClient] (off the main
 * thread, in order); an answer is applied only if no newer request was made since ([issue]/[accept]), so a slow status
 * never overwrites a newer one. Network actions are jobs followed on the workspace's [scope] ([CodeJobStream]): only
 * closing the project ([close]) cancels one; leaving the tab, folding the device or a recomposition does not, and the tab
 * shows it running, or how it ended, when it comes back. An SSH remote's unknown or changed host key is asked with the
 * same sheet Settings › Build machines uses ([hostKey]). Fetch, pull and push happen only from the person's own tap here, with the URL
 * the app stores for the remote (CodeProjectSettings.remotes), read again at the tap; a remote only the repository's
 * config names asks first ("Use this remote?"). Push always sends the head the person saw (`expect`). After a checkout,
 * pull, stash, resolve or abort the workspace reads its files again ([CodeGitHost.foregrounded]), so clean tabs reload.
 * Main thread only; [scope] is the workspace's. iOS twin: Code/Git/CodeGitModel.swift.
 */
class CodeGitModel(
    val project: CodeProjectId,
    val client: CodeGitClient,
    private val host: CodeGitHost?,
    private val settingsStore: CodeProjectSettingsStore,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    sealed interface Phase {
        data object Loading : Phase
        data object Ready : Phase
        /** No repository of the project's own. */
        data object NotRepo : Phase
        /** A repository the engine won't work on (`unsafeRepo`), with the paths it named. */
        data class Unsafe(val paths: List<String>) : Phase
        /** The first status read failed ([notice] says why): Retry reads it again, never a spinner that waits forever. */
        data object Failed : Phase
    }

    enum class JobKind { FETCH, PULL, PUSH }

    data class Running(val kind: JobKind, val progress: CodeJobProgress? = null)

    /**
     * A banner under the header: [kind] names it for tests (`code.git.notice.<kind>`); [paths] are the repository's (shown
     * through CodeVisibleText). [retry] is the one operation that asked to save first: Save all runs it, and it goes with the
     * notice (Dismiss, or any later notice), so it can never run for another operation's notice.
     */
    class Notice(val kind: String, @StringRes val text: Int, val paths: List<String> = emptyList(), val offersPull: Boolean = false,
                 val retry: (suspend () -> Unit)? = null) {
        val offersSaveAll: Boolean get() = retry != null
    }

    /** A checkout (or a pull) that stopped partway and couldn't be undone: either side finishes it; a pull's goes back with Abort. */
    data class Incomplete(val from: String?, val to: String?, val paths: List<String>, val pull: Boolean)

    data class DiffTarget(val path: String, val staged: Boolean)

    /** One parent of the merge commit the form will make: its id and summary (both the repository's). */
    data class Parent(val oid: String, val summary: String)

    /** Push: ready, off with nothing to say (something runs), or off with a reason the tab shows. */
    sealed interface PushState {
        data object Ready : PushState
        data object Waiting : PushState
        data class Blocked(@StringRes val reason: Int) : PushState
    }

    var phase by mutableStateOf<Phase>(Phase.Loading); private set
    var status by mutableStateOf<GitStatus?>(null); private set
    var history by mutableStateOf(emptyList<GitCommit>()); private set
    /** The history's last page was shorter than a page: nothing older here. */
    var historyEnded by mutableStateOf(false); private set
    var stashes by mutableStateOf(emptyList<GitStashEntry>()); private set
    var branches by mutableStateOf(emptyList<GitBranch>()); private set
    var repoRemotes by mutableStateOf(emptyList<GitRemote>()); private set
    var storedRemotes by mutableStateOf(emptyMap<String, String>()); private set
    var identity by mutableStateOf<CodeCommitIdentity?>(null); private set
    var message by mutableStateOf("")
    var running by mutableStateOf<Running?>(null); private set
    var notice by mutableStateOf<Notice?>(null)
    var incomplete by mutableStateOf<Incomplete?>(null); private set
    /** "Use this remote?" for a remote the repository's config names and the app hasn't stored. */
    var askRemote by mutableStateOf<GitRemote?>(null)
    var conflicts by mutableStateOf(emptyList<GitConflict>()); private set
    /** While merging: exactly the parents the engine's commit will use (GitStatus.mergeParents); empty when it names none. */
    var mergeParents by mutableStateOf(emptyList<Parent>()); private set
    var showConflicts by mutableStateOf(false)
    /** The branch picker, and the pull request form, which the bar over the tab opens ([CodeGitBar]). */
    var choosingBranch by mutableStateOf(false)
    var openingPullRequest by mutableStateOf(false)
    /** Files an abort left as they are (edited since the pull). */
    var kept by mutableStateOf(emptyList<String>()); private set
    var diffTarget by mutableStateOf<DiffTarget?>(null)
    var diff by mutableStateOf<FileDiff?>(null); private set
    /** A local engine call is running (buttons wait). */
    var busy by mutableStateOf(false); private set
    /** An SSH remote's host-key question a fetch, pull or push met (the same sheet as Settings › Build machines). */
    var hostKey by mutableStateOf<com.usesenko.app.code.run.CodeHostKeyQuestion?>(null); private set
    /**
     * The commit the form's Commit makes: the engine's dry run of the index the status shows (tree, parents, branch), made
     * each time the status is read. Commit is bound to it (`expectTree`, `expectParents`, `expectBranch`).
     */
    var commitPlan by mutableStateOf<GitCommitPreview?>(null); private set
    /** A sheet or a question of the tab's shows (or waits for the tab to). */
    val isAsking: Boolean
        get() = hostKey != null || askRemote != null || diffTarget != null || showConflicts || choosingBranch || openingPullRequest
    /** The host-key actions (`SE_SSH_TRUST`, `SE_SSH_FORGET`); null: none (the tab then offers no Trust). Tests give their own. */
    var hostKeys: com.usesenko.app.code.run.BuildMachineEngine? = null

    private var pendingRemote: ((String, String) -> Unit)? = null
    private var issued = 0
    private var accepted = 0
    private var jobTask: Job? = null
    private var closed = false

    // Reading

    /** Status, remotes, settings, stashes and the first page of history; conflicts while merging. */
    suspend fun refresh() {
        if (closed) return
        val ticket = issue()
        readSettings()
        try {
            val status = client.status()
            if (!accept(ticket)) return
            apply(status)
            phase = Phase.Ready
            planCommit()
            repoRemotes = runCatchingGit { client.remotes() } ?: emptyList()
            stashes = runCatchingGit { client.stashList() } ?: emptyList()
            loadHistory(reset = true)
            loadMerge()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            if (!accept(ticket)) return
            val failure = (error as? CodeFailureException)?.failure as? CodeFailure.Git
            when {
                failure?.error?.code == "notRepo" -> phase = Phase.NotRepo
                failure?.error?.code == "unsafeRepo" && status == null -> phase = Phase.Unsafe(failure.error.paths)
                failure?.error?.code == "checkoutIncomplete" && failure.error.pull -> {
                    phase = Phase.Ready
                    incomplete = Incomplete(null, null, failure.error.paths, pull = true)
                }
                else -> {
                    handle(error)
                    // Nothing was ever read: the tab shows why, with Retry, instead of waiting forever.
                    if (this.status == null && (phase == Phase.Loading || phase == Phase.Failed)) phase = Phase.Failed
                }
            }
        }
    }

    suspend fun loadHistory(reset: Boolean) {
        if (status?.head == null) { history = emptyList(); historyEnded = true; return }
        val skip = if (reset) 0 else history.size
        val page = runCatchingGit { client.log(skip = skip, limit = HISTORY_PAGE) } ?: return
        history = if (reset) page else history + page
        historyEnded = page.size < HISTORY_PAGE
    }

    suspend fun loadBranches() {
        branches = runCatchingGit { client.branches() } ?: branches
    }

    /**
     * While merging: the conflicts, the merge message and the merge commit's parents, exactly as the engine's status names
     * them (from its own pull record, the source its commit uses). `.git/MERGE_HEAD` (agent-writable) is never read.
     */
    private suspend fun loadMerge() {
        val status = status
        if (status == null || !status.merging) {
            conflicts = emptyList()
            mergeParents = emptyList()
            showConflicts = false
            return
        }
        conflicts = runCatchingGit { client.conflicts() } ?: emptyList()
        if (conflicts.isEmpty()) showConflicts = false
        if (message.isEmpty()) message = mergeMessage(status)
        mergeParents = status.mergeParents.orEmpty().distinct().map { oid ->
            Parent(oid, runCatchingGit { client.log(ref = oid, skip = 0, limit = 1) }?.firstOrNull()?.summary.orEmpty())
        }
    }

    private suspend fun readSettings() {
        val settings = withContext(io) { settingsStore.settings(project) }
        storedRemotes = settings.remotes
        identity = settings.commitIdentity
    }

    private fun apply(status: GitStatus) {
        val changed = status.branch != this.status?.branch || status.head != this.status?.head
        this.status = status
        if (changed) host?.gitBranchChanged(status.branch ?: status.head?.take(7))
    }

    // Changes

    suspend fun stage(path: String, hunks: List<String>? = null) = change { client.stage(path, hunks) }

    suspend fun unstage(path: String, hunks: List<String>? = null) = change { client.unstage(path, hunks) }

    /** Stage all: one engine call for the whole list, one status applied. */
    suspend fun stageAll() {
        val paths = status?.unstaged?.map { it.path }?.takeIf { it.isNotEmpty() } ?: return
        change { client.stage(paths) }
    }

    /** Unstage all: one engine call for the whole list, one status applied. */
    suspend fun unstageAll() {
        val paths = status?.staged?.map { it.path }?.takeIf { it.isNotEmpty() } ?: return
        change { client.unstage(paths) }
    }

    /**
     * The dry run the form's Commit is bound to, for the index as it is now (null when there is nothing to commit or no
     * author yet: Commit then makes a fresh one at the tap and goes only if it matches what the form shows).
     */
    private suspend fun planCommit() {
        val identity = identity
        val status = status
        if (identity == null || status == null || (status.staged.isEmpty() && !status.merging)) { commitPlan = null; return }
        // The message is checked by the engine only for being there; the real one goes with the commit.
        commitPlan = runCatchingGit { client.commitPreview("plan", identity) } // l10n-ok
    }

    suspend fun openDiff(path: String, staged: Boolean) {
        diff = null
        diffTarget = DiffTarget(path, staged)
        reloadDiff()
    }

    suspend fun reloadDiff() {
        val target = diffTarget ?: return
        try {
            val answer = client.diff(target.path, target.staged)
            if (diffTarget != target) return
            // Nothing left to show (every hunk staged or unstaged): the diff closes.
            if (answer.hunks.isEmpty() && !answer.binary) { diffTarget = null; diff = null } else diff = answer
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            handle(error)
        }
    }

    /** One hunk of the shown diff staged (unstaged diff) or unstaged (staged diff), by the id it was shown with. */
    suspend fun toggle(hunk: GitHunk) {
        val target = diffTarget ?: return
        change { if (target.staged) client.unstage(target.path, listOf(hunk.id)) else client.stage(target.path, listOf(hunk.id)) }
        reloadDiff()
    }

    /**
     * The form's Commit, bound to a dry run of what the form shows: a different index, parents or branch is `stale`, and
     * nothing is committed (the form is read again and says so).
     */
    suspend fun commit() {
        val identity = identity ?: run { notice = Notice("identity", R.string.code_git_identity_first); return }
        val text = message.trim()
        if (text.isEmpty()) return
        val shown = status ?: return
        busy = true
        try {
            val made = commitPlan
            // A list cut short (a huge change set) can't be compared: a fresh dry run's tree binds the commit then.
            val cut = shown.truncated || made?.truncated == true
            val plan = if (made != null && !cut && planMatches(made, shown)) made else client.commitPreview(text, identity)
            if (!planMatches(plan, shown)) throw CodeFailureException(CodeFailure.Git(CodeGitError("stale")))
            // A detached HEAD: the engine checks no branch without `expectBranch`, so it is checked here, just before.
            if (plan.branch == null && client.status().branch != null) throw CodeFailureException(CodeFailure.Git(CodeGitError("stale")))
            client.commit(text, identity, expectTree = plan.tree, expectParents = plan.parents, expectBranch = plan.branch)
            message = ""
            notice = null
            refresh()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            if (CodeGitTools.gitCode(error) == "stale") {
                notice = Notice("stale", R.string.code_git_commit_stale)
                refreshKeepingNotice()
            } else handle(error)
        } finally {
            busy = false
        }
    }

    /** [refresh], with the notice that asked for it left on screen. */
    private suspend fun refreshKeepingNotice() {
        val kept = notice
        refresh()
        if (notice == null) notice = kept
    }

    /**
     * Create repository (the person's tap, in a project that has none): the folder becomes a repository on `main` with
     * every file untracked, and the tab reads it. No agent tool reaches it.
     */
    fun createRepositoryTap() {
        scope.launch { createRepository() }
    }

    suspend fun createRepository() {
        if (phase != Phase.NotRepo || busy) return
        busy = true
        try {
            apply(client.initRepository())
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            handle(error)
        } finally {
            busy = false
        }
        // Read again either way: a repository made meanwhile (the Terminal's own `git init`) shows too.
        refresh()
    }

    /**
     * Discard outside merge state (the person's tap): a `.git/MERGE_HEAD` Senko's own pull didn't make goes, with MERGE_MSG
     * and MERGE_MODE; files and the index stay. The next commit has one parent. No agent tool reaches it.
     */
    fun discardOutsideMergeTap() {
        // On the workspace's scope: the tab going away doesn't cut it short.
        scope.launch { discardOutsideMerge() }
    }

    suspend fun discardOutsideMerge() {
        if (busy) return
        busy = true
        try {
            apply(client.discardOutsideMerge())
            notice = null
            refresh()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            handle(error)
        } finally {
            busy = false
        }
    }

    suspend fun saveIdentity(name: String, email: String) {
        val identity = CodeCommitIdentity(name.trim(), email.trim())
        withContext(io) { settingsStore.update(project) { it.copy(commitIdentity = identity) } }
        readSettings()
    }

    // Branches and stash (they change files: the workspace reads them again after)

    suspend fun checkout(ref: String) {
        val from = status?.branch ?: status?.head
        switching(from, ref) { client.checkout(ref) }
    }

    suspend fun createBranch(name: String): Boolean {
        val from = status?.branch ?: status?.head
        return switching(from, name) { client.createBranch(name, checkout = true) }
    }

    /** A remote branch checked out as a local one of the same name, tracking nothing yet. */
    suspend fun checkoutRemote(branch: GitBranch) {
        val local = branch.name.substringAfter('/')
        if (branches.any { !it.remote && it.name == local }) return checkout(local)
        val from = status?.branch ?: status?.head
        switching(from, local) { client.createBranch(local, from = branch.name, checkout = true) }
    }

    suspend fun stash(op: StashOp) { switching(null, null) { client.stash(op) } }

    /** Finishes a checkout that stopped partway: to where it was going, or back (a pull's goes back with Abort). */
    suspend fun finishIncomplete(back: Boolean) {
        val incomplete = incomplete ?: return
        if (incomplete.pull) return abortMerge()
        val ref = (if (back) incomplete.from else incomplete.to) ?: return
        switching(incomplete.from, incomplete.to) { client.checkout(ref) }
    }

    private suspend fun switching(from: String?, to: String?, body: suspend () -> GitStatus): Boolean {
        busy = true
        try {
            val status = body()
            incomplete = null
            notice = null
            apply(status)
            host?.foregrounded()
            refresh()
            return true
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            val failure = (error as? CodeFailureException)?.failure
            if (failure is CodeFailure.Git && failure.error.code == "checkoutIncomplete") {
                incomplete = Incomplete(from, to, failure.error.paths, failure.error.pull)
                host?.foregrounded()
            }
            handle(error, retry = { switching(from, to, body) })
            return false
        } finally {
            busy = false
        }
    }

    // Conflicts

    suspend fun resolve(path: String, take: ConflictTake) {
        busy = true
        try {
            apply(client.resolve(path, take))
            notice = null
            host?.foregrounded()
            refresh()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            handle(error, retry = { resolve(path, take) })
        } finally {
            busy = false
        }
    }

    suspend fun abortMerge() {
        busy = true
        try {
            val result = client.abortMerge()
            apply(result.status)
            kept = result.kept
            incomplete = null
            notice = null
            message = ""
            showConflicts = false
            host?.foregrounded()
            refresh()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            handle(error, retry = { abortMerge() })
        } finally {
            busy = false
        }
    }

    fun dismissKept() { kept = emptyList() }

    /** Edit in Code: the file in the editor, where the person settles it by hand. */
    suspend fun edit(path: String) {
        showConflicts = false
        host?.edit(path)
    }

    // Remotes and network jobs (the person's taps only)

    val pushRemoteName: String get() = status?.upstreamRemote ?: "origin"

    val pushState: PushState
        get() = pushState(status, running != null, busy, storedRemotes.isNotEmpty(), repoRemotes.isNotEmpty())

    val canPull: Boolean
        get() {
            val status = status ?: return false
            if (running != null || busy || status.merging || status.branch == null) return false
            return storedRemotes.isNotEmpty() || repoRemotes.isNotEmpty()
        }

    val canFetch: Boolean get() = running == null && !busy && (storedRemotes.isNotEmpty() || repoRemotes.isNotEmpty())

    /**
     * The github.com repository of the branch's upstream remote, as the app stores it: Open pull request shows only for
     * it (owner and name checked), with the branch as head.
     */
    val pullRequestTarget: Triple<String, String, String>?
        get() {
            val status = status ?: return null
            val branch = status.branch ?: return null
            val url = status.upstreamRemote?.let { storedRemotes[it] } ?: return null
            val (owner, repo) = gitHubRepo(url) ?: return null
            if (!GitHubNames.isBranch(branch)) return null
            return Triple(owner, repo, branch)
        }

    fun push() {
        val status = status ?: return
        if (pushState != PushState.Ready) return
        val branch = status.branch ?: return
        val head = status.head ?: return
        val setUpstream = status.upstream == null
        withRemote(pushRemoteName) { name, url ->
            runJob(JobKind.PUSH, { client.push(url, name, branch, expect = head, setUpstream = setUpstream) }, GitPushResult.serializer()) {}
        }
    }

    fun pull(mode: PullMode) {
        if (!canPull) return
        if (mode == PullMode.MERGE && identity == null) {
            notice = Notice("identity", R.string.code_git_identity_first)
            return
        }
        val author = identity
        withRemote(pushRemoteName) { name, url ->
            runJob(JobKind.PULL, { client.pull(url, name, mode, if (mode == PullMode.MERGE) author else null) }, GitPullResult.serializer(),
                changesFiles = true, retry = { pull(mode) }) { result -> if (result.outcome == "conflicts") message = "" }
        }
    }

    fun fetch(unshallow: Boolean = false) {
        if (!canFetch) return
        withRemote(pushRemoteName) { name, url ->
            runJob(JobKind.FETCH, { client.fetch(url, name, unshallow) }, GitFetchResult.serializer()) {}
        }
    }

    /**
     * Runs [action] with the stored URL of remote [name], read from the settings now (the tap). A remote only the
     * repository's config names asks first; with none, the notice says so.
     */
    private fun withRemote(name: String, action: (String, String) -> Unit) {
        scope.launch {
            readSettings()
            storedRemotes[name]?.let { return@launch action(name, it) }
            if (status?.upstream == null && storedRemotes.size == 1) {
                val (only, url) = storedRemotes.entries.first()
                return@launch action(only, url)
            }
            val candidate = repoRemotes.firstOrNull { it.name == name } ?: repoRemotes.singleOrNull()
            when {
                candidate == null -> notice = Notice("noRemote", R.string.code_git_no_remote)
                candidate.kind == "other" || GitRemoteParts.of(candidate.url)?.usable(testRemotes) != true ->
                    notice = Notice("badRemote", R.string.code_git_bad_remote)
                else -> {
                    pendingRemote = action
                    askRemote = candidate
                }
            }
        }
    }

    /**
     * "Use this remote": exactly the address the sheet showed ([shown], by value) is stored for the project, then the
     * action that asked goes on. An address the sheet can't show part by part exactly, or with no host, is never stored.
     */
    fun useRemote(shown: GitRemote) {
        val remote = askRemote ?: return
        if (remote != shown) return
        val parts = GitRemoteParts.of(remote.url)?.takeIf { it.usable(testRemotes) } ?: return
        askRemote = null
        val action = pendingRemote
        pendingRemote = null
        scope.launch {
            withContext(io) { settingsStore.update(project) { it.copy(remotes = it.remotes + (remote.name to parts.url)) } }
            readSettings()
            storedRemotes[remote.name]?.let { url -> action?.invoke(remote.name, url) }
        }
    }

    /** DEBUG test runs only (CodeActivity's test remotes): a `file://` remote may be stored. */
    var testRemotes: Boolean = false

    fun cancelRemote() {
        askRemote = null
        pendingRemote = null
    }

    /**
     * A job from start to end: progress while it runs (on screen at least [MINIMUM_PROGRESS], so it never just flashes),
     * its failure as a notice, and the status read again after it, whatever happened.
     */
    private fun <T> runJob(kind: JobKind, start: suspend () -> CodeJobStream, serializer: KSerializer<T>, changesFiles: Boolean = false,
                           retry: (suspend () -> Unit)? = null, done: suspend (T) -> Unit) {
        if (running != null || closed) return
        notice = null
        kept = emptyList()
        running = Running(kind)
        val shown = TimeSource.Monotonic.markNow()
        jobTask = scope.launch {
            val outcome = try {
                Result.success(CodeGitClient.finish(start().events, serializer) { report ->
                    if (running?.kind == kind) running = running?.copy(progress = report)
                })
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Result.failure(error)
            }
            val left = MINIMUM_PROGRESS - shown.elapsedNow()
            if (left.isPositive()) delay(left)
            if (closed) return@launch
            running = null
            outcome.fold({ done(it) }, { jobFailed(kind, it, retry) })
            if (changesFiles) host?.foregrounded()
            refresh()
        }
    }

    /** [retry]: the job again, offered as Save all on its own `dirty` notice (a pull refused for unsaved buffers). */
    private fun jobFailed(kind: JobKind, error: Throwable, retry: (suspend () -> Unit)?) {
        if (error is com.usesenko.app.code.core.CodeHostKeyFailure) {
            hostKey = error.question
            notice = Notice("hostKey", if (error.question is com.usesenko.app.code.run.CodeHostKeyQuestion.Unknown) R.string.code_git_hostkey_unknown
                else R.string.code_git_hostkey_changed)
            return
        }
        val failure = (error as? CodeFailureException)?.failure as? CodeFailure.Git ?: return handle(error, retry)
        when {
            kind == JobKind.PUSH && failure.error.code == "rejected" ->
                notice = Notice("rejected", R.string.code_git_rejected, offersPull = true)
            kind == JobKind.PULL && failure.error.code == "rejected" -> notice = Notice("diverged", R.string.code_git_pull_diverged)
            kind == JobKind.PULL && failure.error.code == "invalid" -> notice = Notice("noHistory", R.string.code_git_no_shared_history)
            else -> {
                handle(error)
                if (failure.error.kept.isNotEmpty()) kept = failure.error.kept
            }
        }
    }

    /**
     * Trust on the host-key sheet: pins exactly [shown] (the question that was on screen, by value), and only while it is
     * still the current one; a different question means the sheet shows that one and nothing is pinned. The person then
     * taps Pull or Push again.
     */
    suspend fun trustHostKey(shown: com.usesenko.app.code.run.CodeHostKeyQuestion) {
        val key = (shown as? com.usesenko.app.code.run.CodeHostKeyQuestion.Unknown)?.key ?: return
        if (hostKey != shown) return
        hostKey = null
        val engine = hostKeys ?: return
        notice = try {
            engine.trust(key)
            com.usesenko.app.code.run.BuildMachineStore.hostKeysChanged()
            Notice("hostKeyTrusted", R.string.code_git_hostkey_trusted)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            Notice("hostKeyFailed", R.string.code_git_hostkey_not_saved)
        }
    }

    /**
     * Forget saved key on the changed-key sheet (after its own confirmation): the pin for exactly the shown host and port
     * goes; nothing new is pinned until the next try asks about the new key.
     */
    suspend fun forgetHostKey(shown: com.usesenko.app.code.run.CodeHostKeyQuestion) {
        val changed = shown as? com.usesenko.app.code.run.CodeHostKeyQuestion.Changed ?: return
        if (hostKey != shown) return
        hostKey = null
        val engine = hostKeys ?: return
        notice = try {
            engine.forget(changed.host, changed.port)
            com.usesenko.app.code.run.BuildMachineStore.hostKeysChanged()
            Notice("hostKeyForgotten", R.string.code_git_hostkey_forgotten)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            Notice("hostKeyFailed", R.string.code_git_hostkey_not_saved)
        }
    }

    fun dismissHostKey() { hostKey = null }

    /** A host-key sheet's tap, on the workspace's scope (it outlives the sheet). */
    fun hostKeyTap(work: suspend CodeGitModel.() -> Unit) { scope.launch { work() } }

    /** Stops the running job: only [close] calls it (the project closed). Leaving the tab never does. */
    private fun cancelJobs() {
        jobTask?.cancel()
        jobTask = null
        running = null
    }

    fun close() {
        closed = true
        cancelJobs()
    }

    // Failures

    /** Save all, then the one operation [shown] stands for, again (only while it is still the notice on screen). */
    suspend fun saveAllAndRetry(shown: Notice) {
        val retry = shown.retry ?: return
        try {
            host?.saveNow()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            return handle(error)
        }
        if (notice !== shown) return
        notice = null
        retry()
    }

    /** [retry]: the operation that failed, offered as Save all when the failure is `dirty`. */
    fun handle(error: Throwable, retry: (suspend () -> Unit)? = null) {
        if (closed) return
        // The type only: no path, branch, URL, message or diff text is logged.
        Log.e(TAG, "git: ${error.javaClass.simpleName}")
        val failure = (error as? CodeFailureException)?.failure
        notice = when (failure) {
            is CodeFailure.Dirty -> Notice("dirty", R.string.code_git_save_first, failure.paths, retry = retry)
            // A git host's key without the detail to check: the server's words, never a build machine's.
            CodeFailure.HostKeyUnknown -> Notice("hostKey", R.string.code_git_hostkey_unknown)
            CodeFailure.HostKeyChanged -> Notice("hostKey", R.string.code_git_hostkey_changed)
            is CodeFailure.Git -> when (val code = failure.error.code) {
                "notRepo" -> { phase = Phase.NotRepo; null }
                "stale", "noJob" -> {
                    scope.launch { refresh() }
                    Notice(code, CodeGitMessages.message(code))
                }
                "staleHunk" -> {
                    scope.launch { reloadDiff() }
                    Notice(code, CodeGitMessages.message(code))
                }
                "badRequest", "invalid" -> Notice("invalid", R.string.code_git_invalid)
                else -> Notice(code, CodeGitMessages.message(code), failure.error.paths + failure.error.kept)
            }
            null -> Notice("failure", codeErrorString(error))
            else -> Notice("failure", CodeGitMessages.message(failure))
        }
    }

    // Ordering

    private fun issue(): Int = ++issued

    /** Whether the answer to request [ticket] is still the newest: an older one that comes late is dropped. */
    private fun accept(ticket: Int): Boolean {
        if (ticket < accepted || closed) return false
        accepted = ticket
        return true
    }

    private suspend fun change(body: suspend () -> GitStatus) {
        val ticket = issue()
        busy = true
        try {
            val status = body()
            if (!accept(ticket)) return
            apply(status)
            notice = null
            planCommit()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            handle(error)
        } finally {
            busy = false
        }
    }

    /** A read whose failure leaves what is shown (no notice): history pages, stashes, remotes, branches, conflicts. */
    private suspend fun <T> runCatchingGit(body: suspend () -> T): T? = try {
        body()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: Exception) {
        null
    }

    companion object {
        private const val TAG = "CodeGit"
        const val HISTORY_PAGE = 50
        /** How long a job's progress stays on screen at least, so a quick one reads as having happened. */
        val MINIMUM_PROGRESS = 2.seconds

        /** The merge commit's message, as git words it (commit text, not UI copy: l10n-ok). */
        /**
         * The plan matches what the form shows: the same staged files (the plan's are the tree against the first parent),
         * branch and first parent. When either list was cut short (a huge change set), the file sets aren't compared: the
         * fresh dry run's `expectTree` binds the commit then.
         */
        fun planMatches(plan: GitCommitPreview, status: GitStatus): Boolean {
            if (plan.branch != status.branch || plan.parents.firstOrNull() != status.head) return false
            if (plan.truncated || status.truncated) return true
            return plan.files.map { it.path }.toSet() == status.staged.map { it.path }.toSet()
        }

        fun mergeMessage(status: GitStatus): String = status.upstream?.let { "Merge remote-tracking branch '$it'" } ?: "Merge" // l10n-ok

        fun pushState(status: GitStatus?, running: Boolean, busy: Boolean, hasStoredRemote: Boolean, hasRepoRemote: Boolean): PushState {
            status ?: return PushState.Waiting
            if (running || busy) return PushState.Waiting
            if (status.merging) return PushState.Blocked(R.string.code_git_finish_merge)
            if (status.branch == null) return PushState.Blocked(R.string.code_git_switch_to_push)
            if (status.head == null) return PushState.Blocked(R.string.code_git_commit_first)
            if (!hasStoredRemote && !hasRepoRemote) return PushState.Blocked(R.string.code_git_no_remote)
            if (status.upstream != null && status.ahead == 0) return PushState.Blocked(R.string.code_git_nothing_to_push)
            return PushState.Ready
        }

        /**
         * `owner` to `repo` of a github.com address (`https://github.com/o/r(.git)`, `git@github.com:o/r.git`,
         * `ssh://git@github.com/o/r.git`), null for any other.
         */
        fun gitHubRepo(url: String): Pair<String, String>? {
            var path: String
            if ("://" in url) {
                val uri = runCatching { URI(url) }.getOrNull() ?: return null
                val scheme = uri.scheme?.lowercase() ?: return null
                if (uri.host?.lowercase() != "github.com" || (uri.port != -1 && uri.port != 443) || uri.rawQuery != null || uri.rawFragment != null) return null
                if (!(scheme == "https" && uri.rawUserInfo == null) && !(scheme == "ssh" && uri.rawUserInfo == "git")) return null
                path = uri.rawPath ?: return null
            } else if (url.startsWith("git@github.com:")) {
                path = url.removePrefix("git@github.com:")
            } else {
                return null
            }
            path = path.removePrefix("/").removeSuffix(".git")
            val parts = path.split("/")
            if (parts.size != 2 || !GitHubNames.isOwner(parts[0]) || !GitHubNames.isRepo(parts[1])) return null
            return parts[0] to parts[1]
        }
    }
}
