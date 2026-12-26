package com.usesenko.app.code.git

import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeGitError
import com.usesenko.app.code.core.CodeJobEvent
import com.usesenko.app.code.core.CodeJobFailureBody
import com.usesenko.app.code.core.CodeJobProgress
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.codeJson
import com.usesenko.app.code.senko.CodeCommitIdentity
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

// Kotlin twins of the engine's git JSON (senko_code.h, SE_GIT_*). Everything in them comes from the repository (paths,
// branch names, messages, authors, diff text, remote addresses): untrusted, shown only through CodeVisibleText, as plain
// text, never as markdown or a link. iOS twin: Code/Git/CodeGitTypes.swift.

/** A file's change, from HEAD to the index ("index") or from the index to the folder ("worktree"); an unknown word reads as [MODIFIED]. */
@Serializable(with = GitChange.Wire::class)
enum class GitChange(val wire: String) {
    NONE("none"), ADDED("added"), MODIFIED("modified"), DELETED("deleted"), RENAMED("renamed"), TYPECHANGE("typechange"),
    UNTRACKED("untracked");

    object Wire : KSerializer<GitChange> {
        override val descriptor = PrimitiveSerialDescriptor("GitChange", PrimitiveKind.STRING)
        override fun serialize(encoder: Encoder, value: GitChange) = encoder.encodeString(value.wire)
        override fun deserialize(decoder: Decoder): GitChange = decoder.decodeString().let { raw -> entries.firstOrNull { it.wire == raw } ?: MODIFIED }
    }
}

@Serializable
data class GitFileStatus(val path: String, val index: GitChange, val worktree: GitChange, val conflicted: Boolean = false)

/** SE_GIT_STATUS (and what the other changing actions answer). [branch] null: HEAD detached; [head] null before the first commit. */
@Serializable
data class GitStatus(
    val branch: String? = null,
    val head: String? = null,
    val upstream: String? = null,
    val ahead: Int = 0,
    val behind: Int = 0,
    val shallow: Boolean = false,
    val merging: Boolean = false,
    val files: List<GitFileStatus> = emptyList(),
    val truncated: Boolean = false,
    /**
     * While merging: the parents the engine's commit will use (HEAD's commit first, left out before the first commit, then
     * each merged commit), from its own pull record, never `.git/MERGE_HEAD`. Null when not merging, when the commit would
     * refuse, or when the field isn't a list of strings.
     */
    @Serializable(with = OptionalIds::class) val mergeParents: List<String>? = null,
    /**
     * A `.git/MERGE_HEAD` (any file or link by that name) with no merge the engine's own pull recorded: a merge started
     * outside Senko. [merging] is then false and [mergeParents] null; the commit (and its dry run) refuse `outsideMerge`
     * until the person discards it ([CodeGitClient.discardOutsideMerge]). Never a source of parents.
     */
    val outsideMerge: Boolean = false,
) {
    val staged: List<GitFileStatus> get() = files.filter { !it.conflicted && it.index != GitChange.NONE }
    val unstaged: List<GitFileStatus> get() = files.filter { !it.conflicted && it.worktree != GitChange.NONE }
    val conflicted: List<GitFileStatus> get() = files.filter { it.conflicted }
    /** The upstream's remote name ("origin" of "origin/main"). */
    val upstreamRemote: String? get() = upstream?.substringBefore('/')?.takeIf { it.isNotEmpty() }

    companion object {
        fun decode(json: String): GitStatus = codeJson.decodeFromString(serializer(), json)
    }
}

/** A list of strings, or null for anything else (a later engine's shape never loses the status). */
internal object OptionalIds : KSerializer<List<String>?> {
    override val descriptor = kotlinx.serialization.json.JsonElement.serializer().descriptor
    override fun serialize(encoder: Encoder, value: List<String>?) {
        (encoder as kotlinx.serialization.json.JsonEncoder).encodeJsonElement(
            value?.let { JsonArray(it.map(::JsonPrimitive)) } ?: kotlinx.serialization.json.JsonNull)
    }
    override fun deserialize(decoder: Decoder): List<String>? {
        val element = (decoder as kotlinx.serialization.json.JsonDecoder).decodeJsonElement() as? JsonArray ?: return null
        return element.map { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content ?: return null }
    }
}

@Serializable
data class GitDiffLine(val kind: String, val text: String, val old: Int? = null, val new: Int? = null)

@Serializable
data class GitHunk(val id: String, val header: String, val oldStart: Int, val oldLines: Int, val newStart: Int, val newLines: Int,
                   val lines: List<GitDiffLine>)

/** SE_GIT_DIFF: the folder against the index, or (staged) the index against HEAD. */
@Serializable
data class FileDiff(val path: String, val binary: Boolean, val truncated: Boolean, val hunks: List<GitHunk>) {
    companion object {
        fun decode(json: String): FileDiff = codeJson.decodeFromString(serializer(), json)
    }
}

/** SE_GIT_BRANCHES: local branches, then remote-tracking ones ("origin/main", [remote]). */
@Serializable
data class GitBranch(val name: String, val current: Boolean, val upstream: String? = null, val ahead: Int = 0, val behind: Int = 0,
                     val remote: Boolean = false)

/** SE_GIT_LOG; [author] is "Name <email>", [time] seconds since 1970 UTC. */
@Serializable
data class GitCommit(val oid: String, val summary: String, val author: String, val time: Long, val parents: List<String>) {
    /** The author's name alone (what the history row shows). */
    val authorName: String get() = author.lastIndexOf('<').takeIf { it >= 0 }?.let { author.substring(0, it).trim() } ?: author
}

@Serializable
data class GitStashEntry(val index: Int, val message: String, val oid: String)

/** SE_GIT_REMOTES: a remote the repository's own config names (never used until the person confirms it). */
@Serializable
data class GitRemote(val name: String, val url: String, val host: String, val kind: String, val source: String = "repoConfig")

/**
 * A remote's address split into the parts "Use this remote?" shows (scheme, user, host, port, path), each exactly as it is
 * written in the address, by plain splitting (never a URL parser that could read it another way). [url] is those parts put
 * back together; an address that doesn't come back character for character is not split ([of] answers null), so what is
 * stored is always exactly what was shown. scp-like `user@host:path` is ssh with [scpLike] set. iOS twin: GitRemoteParts.
 */
data class GitRemoteParts(val scheme: String, val user: String, val host: String, val port: String, val path: String, val scpLike: Boolean) {
    /** The parts put back together: exactly the address they came from. */
    val url: String
        get() {
            val who = if (user.isEmpty()) "" else "$user@"
            if (scpLike) return "$who$host:$path"
            return "$scheme://$who$host" + (if (port.isEmpty()) "" else ":$port") + path
        }

    /** Code may store it: it names a host ([fileAllowed]: a `file://` remote only in DEBUG test runs with test remotes). */
    fun usable(fileAllowed: Boolean = false): Boolean = host.isNotEmpty() || (fileAllowed && scheme == "file")

    companion object {
        fun of(address: String): GitRemoteParts? {
            val parts = split(address) ?: return null
            return parts.takeIf { it.url == address }
        }

        private fun split(address: String): GitRemoteParts? {
            val separator = address.indexOf("://")
            if (separator >= 0) {
                val scheme = address.substring(0, separator)
                val rest = address.substring(separator + 3)
                val slash = rest.indexOf('/').let { if (it < 0) rest.length else it }
                val authority = rest.substring(0, slash)
                val path = rest.substring(slash)
                val at = authority.lastIndexOf('@')
                val user = if (at >= 0) authority.substring(0, at) else ""
                val hostPort = if (at >= 0) authority.substring(at + 1) else authority
                val host: String
                val port: String
                val close = hostPort.indexOf(']')
                if (hostPort.startsWith("[") && close >= 0) {
                    host = hostPort.substring(0, close + 1)
                    val after = hostPort.substring(close + 1)
                    port = if (after.startsWith(":")) after.substring(1) else after
                } else {
                    val colon = hostPort.lastIndexOf(':')
                    host = if (colon >= 0) hostPort.substring(0, colon) else hostPort
                    port = if (colon >= 0) hostPort.substring(colon + 1) else ""
                }
                return GitRemoteParts(scheme, user, host, port, path, scpLike = false)
            }
            val colon = address.indexOf(':')
            if (colon < 0 || '/' in address.substring(0, colon)) return null
            val authority = address.substring(0, colon)
            val at = authority.lastIndexOf('@')
            return GitRemoteParts("ssh", if (at >= 0) authority.substring(0, at) else "", if (at >= 0) authority.substring(at + 1) else authority,
                "", address.substring(colon + 1), scpLike = true)
        }
    }
}

/** SE_GIT_CONFLICTS. */
@Serializable
data class GitConflict(val path: String, val binary: Boolean, val truncated: Boolean, val present: Sides,
                       val base: String? = null, val ours: String? = null, val theirs: String? = null) {
    @Serializable
    data class Sides(val base: Boolean, val ours: Boolean, val theirs: Boolean)
}

enum class PullMode(val wire: String) { FF("ff"), MERGE("merge") }

/** How SE_GIT_RESOLVE settles a file: ours (HEAD's), theirs, or the folder's copy as the person edited it. */
enum class ConflictTake(val wire: String) { OURS("ours"), THEIRS("theirs"), WORKING("working") }

/** SE_GIT_STASH's changing operations (the list is [CodeGitClient.stashList]). */
sealed interface StashOp {
    data class Push(val message: String?, val includeUntracked: Boolean) : StashOp
    data class Pop(val index: Int) : StashOp
    data class Apply(val index: Int) : StashOp
    data class Drop(val index: Int) : StashOp
}

typealias GitAuthor = CodeCommitIdentity

/** SE_GIT_ABORT_MERGE: the status, and the files a pull's undo left as they are (edited since). */
data class GitAbortResult(val status: GitStatus, val kept: List<String>) {
    companion object {
        fun decode(json: String): GitAbortResult {
            val obj = codeJson.parseToJsonElement(json) as JsonObject
            val kept = (obj["kept"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }.orEmpty()
            return GitAbortResult(codeJson.decodeFromJsonElement(GitStatus.serializer(), JsonObject(obj - "kept")), kept)
        }
    }
}

/** SE_GIT_COMMIT's dry run: the tree the index would commit, its parents (the engine's own), and the files against the first parent. */
@Serializable
data class GitCommitPreview(val tree: String, val parents: List<String>, val files: List<File>, val truncated: Boolean = false,
                            /** The checked-out branch; null when HEAD is detached. Passed back as `expectBranch`. */
                            val branch: String? = null) {
    @Serializable
    data class File(val path: String, val change: GitChange)
}

/**
 * SE_GIT_OUTGOING: what a push of one commit would send, from the remote's own answer for its branch (never a
 * `refs/remotes` ref, which the agent's shell can write). [state]: "new", "ahead", "upToDate" or "diverged"; [commits]
 * newest first, 50 at most; [count] all of them ([countExact] false past 100000).
 */
@Serializable
data class GitOutgoing(val remoteOid: String? = null, val state: String, val commits: List<Commit> = emptyList(), val count: Int = 0,
                       val countExact: Boolean = true,
                       /** Names this answer (the engine's); a push bound to it ([GitPushShown]) refuses `stale` when anything differs. */
                       val digest: String? = null) {
    @Serializable
    data class Commit(val oid: String, val summary: String)
}

/** SE_GIT_PUSH's `outgoing`: what Check what will be sent answered (`remoteOid`, `count`, `digest`), exactly as shown. */
data class GitPushShown(val remoteOid: String?, val count: Int, val digest: String)

@Serializable
data class GitPushResult(val branch: String, val oid: String, val tracking: String, val upstream: String? = null)

/** [outcome]: "upToDate", "fastForward", "merged" or "conflicts". */
@Serializable
data class GitPullResult(val outcome: String, val head: String? = null, val conflicts: List<String> = emptyList())

@Serializable
data class GitFetchResult(val updated: Int, val shallow: Boolean)

/**
 * The Git tab's engine calls for one open project (SE_GIT_*), through its [CodeSession] (`git`, `gitJob`: outside the
 * session's lock, like `classify`). Calls run one at a time, in the order they were made ([order] is fair), on
 * [dispatcher], never the main thread or the coordinator's worker. Network actions (fetch, pull, push) start an engine
 * job and answer its [CodeJobStream]; their URL is always the one the app stores (CodeProjectSettings.remotes), passed in
 * per call, never one the repository's config names. Refusals throw [CodeFailureException] (`Dirty`, `Git` with the
 * engine's stable code and paths, …). iOS twin: Code/Git/CodeGitClient.swift.
 */
class CodeGitClient(private val session: CodeSession, private val dispatcher: CoroutineDispatcher = Dispatchers.IO) {
    private val order = Mutex()

    private suspend fun <T> call(body: () -> T): T = order.withLock { withContext(dispatcher) { body() } }

    private fun request(build: JsonObjectBuilder.() -> Unit): ByteArray = buildJsonObject(build).toString().toByteArray(Charsets.UTF_8)

    private fun <T> run(action: Int, serializer: KSerializer<T>, build: JsonObjectBuilder.() -> Unit = {}): T =
        decode(serializer, session.git(action, request(build)).text())

    suspend fun status(): GitStatus = call { run(CodeNative.GIT_STATUS, GitStatus.serializer()) }

    suspend fun diff(path: String, staged: Boolean): FileDiff =
        call { run(CodeNative.GIT_DIFF, FileDiff.serializer()) { put("path", path); put("staged", staged) } }

    /** The file as it is, or only [hunks] (ids from its unstaged diff; a stale one is `staleHunk`, nothing staged). */
    suspend fun stage(path: String, hunks: List<String>? = null): GitStatus = call { hunked(CodeNative.GIT_STAGE, path, hunks) }

    suspend fun unstage(path: String, hunks: List<String>? = null): GitStatus = call { hunked(CodeNative.GIT_UNSTAGE, path, hunks) }

    /** Stage all: every file of [paths] whole, in one engine call, one status back (a refused path stages none). */
    suspend fun stage(paths: List<String>): GitStatus = call { many(CodeNative.GIT_STAGE, paths) }

    /** Unstage all: every file of [paths] back to HEAD's entry, in one engine call, one status back. */
    suspend fun unstage(paths: List<String>): GitStatus = call { many(CodeNative.GIT_UNSTAGE, paths) }

    private fun many(action: Int, paths: List<String>): GitStatus =
        run(action, GitStatus.serializer()) { put("paths", JsonArray(paths.map(::JsonPrimitive))) }

    private fun hunked(action: Int, path: String, hunks: List<String>?): GitStatus = run(action, GitStatus.serializer()) {
        put("path", path)
        if (hunks != null) put("hunks", JsonArray(hunks.map(::JsonPrimitive)))
    }

    /**
     * Commits the index on HEAD (a merge's commit while merging); the new commit's id. With [expectTree], [expectParents]
     * and [expectBranch] (what a dry run showed) only if the tree of the index's entries, the parents (in order) and the
     * checked-out branch are still exactly those, else `stale` and nothing is written.
     */
    suspend fun commit(message: String, author: GitAuthor, expectTree: String? = null, expectParents: List<String>? = null,
                       expectBranch: String? = null): String = call {
        run(CodeNative.GIT_COMMIT, Oid.serializer()) {
            put("message", message)
            putJsonObject("author") { put("name", author.name); put("email", author.email) }
            if (expectTree != null) put("expectTree", expectTree)
            if (expectParents != null) put("expectParents", JsonArray(expectParents.map(::JsonPrimitive)))
            if (expectBranch != null) put("expectBranch", expectBranch)
        }.oid
    }

    /** What [commit] would make now (SE_GIT_COMMIT's dry run): nothing is committed. Same refusals as the commit. */
    suspend fun commitPreview(message: String, author: GitAuthor): GitCommitPreview = call {
        run(CodeNative.GIT_COMMIT, GitCommitPreview.serializer()) {
            put("message", message)
            putJsonObject("author") { put("name", author.name); put("email", author.email) }
            put("dryRun", true)
        }
    }

    /** Makes the project folder a repository on `main` with nothing committed (the person's tap only). */
    suspend fun initRepository(): GitStatus = call { run(CodeNative.GIT_INIT, GitStatus.serializer()) }

    /** Discard outside merge state (the person's tap only): `.git/MERGE_HEAD`, MERGE_MSG and MERGE_MODE go; files and index stay. */
    suspend fun discardOutsideMerge(): GitStatus = call { run(CodeNative.GIT_DISCARD_MERGE, GitStatus.serializer()) }

    suspend fun branches(): List<GitBranch> = call { run(CodeNative.GIT_BRANCHES, ListSerializer(GitBranch.serializer())) }

    /** A new branch at [from] (default HEAD), switched to when [checkout]. */
    suspend fun createBranch(name: String, from: String? = null, checkout: Boolean): GitStatus = call {
        run(CodeNative.GIT_BRANCH_CREATE, GitStatus.serializer()) {
            put("name", name)
            if (from != null) put("from", from)
            put("checkout", checkout)
        }
    }

    suspend fun checkout(ref: String): GitStatus = call { run(CodeNative.GIT_CHECKOUT, GitStatus.serializer()) { put("ref", ref) } }

    suspend fun stash(op: StashOp): GitStatus = call {
        run(CodeNative.GIT_STASH, GitStatus.serializer()) {
            when (op) {
                is StashOp.Push -> {
                    put("op", "push")
                    op.message?.let { put("message", it) }
                    put("includeUntracked", op.includeUntracked)
                }
                is StashOp.Pop -> { put("op", "pop"); put("index", op.index) }
                is StashOp.Apply -> { put("op", "apply"); put("index", op.index) }
                is StashOp.Drop -> { put("op", "drop"); put("index", op.index) }
            }
        }
    }

    suspend fun stashList(): List<GitStashEntry> = call { run(CodeNative.GIT_STASH, ListSerializer(GitStashEntry.serializer())) { put("op", "list") } }

    /** Newest first, from HEAD (or [ref]); at most 200 a call. */
    suspend fun log(ref: String? = null, skip: Int, limit: Int): List<GitCommit> = call {
        run(CodeNative.GIT_LOG, ListSerializer(GitCommit.serializer())) {
            if (ref != null) put("ref", ref)
            put("skip", skip); put("limit", limit.coerceIn(1, 200))
        }
    }

    /** The remotes the repository's own config names ("Not used by Code yet" until confirmed). */
    suspend fun remotes(): List<GitRemote> = call { run(CodeNative.GIT_REMOTES, ListSerializer(GitRemote.serializer())) }

    suspend fun conflicts(): List<GitConflict> = call { run(CodeNative.GIT_CONFLICTS, ListSerializer(GitConflict.serializer())) }

    suspend fun resolve(path: String, take: ConflictTake): GitStatus =
        call { run(CodeNative.GIT_RESOLVE, GitStatus.serializer()) { put("path", path); put("take", take.wire) } }

    suspend fun abortMerge(): GitAbortResult = call { GitAbortResult.decode(session.git(CodeNative.GIT_ABORT_MERGE, request {}).text()) }

    // Network jobs (the URL is the app's, read again at the tap). The job starts in order with the calls above.

    suspend fun fetch(url: String, remoteName: String, unshallow: Boolean): CodeJobStream = call {
        CodeJobStream(session.gitJob(CodeNative.GIT_FETCH, request { put("url", url); put("remoteName", remoteName); put("unshallow", unshallow) }))
    }

    /** [author] is required for a merge (its commit, when clean). */
    suspend fun pull(url: String, remoteName: String, mode: PullMode, author: GitAuthor?): CodeJobStream = call {
        CodeJobStream(session.gitJob(CodeNative.GIT_PULL, request {
            put("url", url); put("remoteName", remoteName); put("mode", mode.wire)
            if (author != null) putJsonObject("author") { put("name", author.name); put("email", author.email) }
        }))
    }

    /**
     * Pushes exactly [expect] (the head the person saw) to [branch], never forced; `stale` when the branch moved. With
     * [outgoing] (what Check what will be sent answered, as the card showed it) the engine works the list out again on the
     * push's own connection just before it sends and refuses `stale` when anything differs.
     */
    suspend fun push(url: String, remoteName: String, branch: String, expect: String, setUpstream: Boolean,
                     outgoing: GitPushShown? = null): CodeJobStream = call {
        CodeJobStream(session.gitJob(CodeNative.GIT_PUSH, pushRequest(url, remoteName, branch, expect, setUpstream, outgoing)))
    }

    /**
     * What a push of [expect] as [branch] to [url] would send, asked of the remote itself (a job; the person's tap only).
     * Nothing under `refs/remotes` is read or moved.
     */
    suspend fun outgoing(url: String, branch: String, expect: String): CodeJobStream = call {
        CodeJobStream(session.gitJob(CodeNative.GIT_OUTGOING, request { put("url", url); put("branch", branch); put("expect", expect) }))
    }

    @Serializable
    private data class Oid(val oid: String)

    companion object {
        /** SE_GIT_PUSH's request; `outgoing.remoteOid` goes as JSON null when the remote had no such branch. */
        fun pushRequest(url: String, remoteName: String, branch: String, expect: String, setUpstream: Boolean,
                        outgoing: GitPushShown?): ByteArray = buildJsonObject {
            put("url", url); put("remoteName", remoteName); put("branch", branch); put("expect", expect); put("setUpstream", setUpstream)
            if (outgoing != null) putJsonObject("outgoing") {
                put("remoteOid", outgoing.remoteOid)
                put("count", outgoing.count)
                put("digest", outgoing.digest)
            }
        }.toString().toByteArray(Charsets.UTF_8)

        private fun <T> decode(serializer: KSerializer<T>, text: String): T = try {
            codeJson.decodeFromString(serializer, text)
        } catch (unreadable: IllegalArgumentException) {
            throw CodeNative.BridgeException(CodeNative.PANIC, "unreadable answer", 0)
        }

        /**
         * Follows a job's [events] to its end: the decoded answer, or the job's failure thrown as [CodeFailureException]
         * (`Git(noJob)` when the engine lost it). [progress] hears each report as it comes (on the collector's thread).
         */
        suspend fun <T> finish(events: Flow<CodeJobEvent>, serializer: KSerializer<T>, progress: (CodeJobProgress) -> Unit = {}): T {
            var outcome: Result<T>? = null
            events.collect { event ->
                when (event) {
                    is CodeJobEvent.Output -> Unit
                    is CodeJobEvent.Progress -> progress(event.progress)
                    CodeJobEvent.Lost -> outcome = Result.failure(CodeFailureException(CodeFailure.Git(CodeGitError("noJob"))))
                    is CodeJobEvent.Done -> outcome = if (event.status == CodeNative.OK && event.result != null) {
                        runCatching { decode(serializer, event.result) }
                    } else {
                        val body = CodeJobFailureBody.parse(event.result) ?: CodeJobFailureBody("internal")
                        // An SSH remote's host key: the question the Git tab asks, with what the engine saw.
                        val question = com.usesenko.app.code.run.CodeHostKeyQuestion.of(body.failure, body.raw)
                        Result.failure(if (question != null) com.usesenko.app.code.core.CodeHostKeyFailure(question)
                            else CodeFailureException(CodeFailure.job(body)))
                    }
                }
            }
            return (outcome ?: Result.failure(CodeFailureException(CodeFailure.Git(CodeGitError("cancelled"))))).getOrThrow()
        }
    }
}
