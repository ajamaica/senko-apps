package com.usesenko.app.code.core

import java.io.File
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlin.time.ComparableTimeMark
import kotlin.time.TimeSource
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * One open engine project. Typing calls (SE_COMMAND, SE_UNDO, SE_REDO, SE_LINES, SE_INFO, the file calls) run under
 * [lock] on the caller's thread, the main thread, in the order they are made. The engine's slow calls (open, save, a
 * recovery copy, rescan, in-file find, search jobs, quick open; senko_code.h "Threads") run outside it: they take the
 * lock only to read the project handle, so the workspace runs them off the main thread and typing never waits for
 * them. Only [CodeCoordinator] makes and closes sessions; the editor uses the buffer methods. Failures are thrown as
 * [CodeFailureException], or as [CodeNative.BridgeException] when no failure fits. iOS twin: Code/Core/CodeSession.swift.
 */
class CodeSession internal constructor(val id: CodeProjectId, project: Long) {
    private val lock = ReentrantLock()
    private var project = project
    private val buffers = mutableSetOf<Long>()
    /** Buffers the editor opened ([open]): a tab's, or edits a close kept in the engine. */
    private val editorBuffers = mutableSetOf<Long>()
    /** Senko's temporary opens ([openForAgent]), by buffer. */
    private val agentHolds = HashMap<Long, Int>()
    /** When the person last changed each buffer, on [timeSource]. */
    private val userChanged = HashMap<Long, ComparableTimeMark>()

    /** The clock [lastUserCommand] is read on (tests pass a TestTimeSource, shared with CodePendingSuggestions). */
    @Volatile var timeSource: TimeSource.WithComparableMarks = TimeSource.Monotonic
    private var scopeNames: List<String> = emptyList()
    /** Callers holding the session ([CodeCoordinator.open] takes a hold, [CodeCoordinator.close] releases it). */
    private var holds = 0

    /** The scope names [CodeSpan.scope] indexes (sent with every [lines] answer, append-only). */
    val scopes: List<String> get() = lock.withLock { scopeNames }

    /** Whether any buffer is open; the coordinator closes only idle projects on its own. */
    val hasOpenBuffers: Boolean get() = lock.withLock { buffers.isNotEmpty() }

    val isOpen: Boolean get() = lock.withLock { project != 0L }

    /** How many callers hold the session. */
    val holders: Int get() = lock.withLock { holds }

    internal fun hold() = lock.withLock { holds += 1 }

    internal fun release() = lock.withLock { holds = maxOf(0, holds - 1) }

    /**
     * Closes the project only when no caller holds it and no buffer is open, checked and closed as one step under the
     * lock, so nothing can open a buffer or take a hold in between. True when it closed (or was closed already).
     */
    internal fun closeIfIdle(close: (Long) -> Unit = ::closeHandle): Boolean {
        val handle = lock.withLock {
            if (project == 0L) return true
            if (holds > 0 || buffers.isNotEmpty()) return false
            project.also { project = 0 }
        }
        // SE_CLOSE_PROJECT may wait up to 3 s for the project's language servers to close on their machines: outside the
        // lock (nothing else can reach the handle now), and where [close] runs it (CodeCoordinator: off its worker).
        close(handle)
        return true
    }

    // Buffers

    /** SE_OPEN_FILE, outside the lock (the read runs without the project's lock): call it off the main thread. */
    fun open(path: String): CodeBufferInfo {
        val info = decode(CodeBufferInfo.serializer(), unlocked(CodeNative.OPEN_FILE, json { put("path", path) }))
        lock.withLock { if (project != 0L) { buffers += info.buffer; editorBuffers += info.buffer } }
        return info
    }

    /**
     * SE_OPEN_FILE for Senko's tools (off the main thread, as [open]): the same buffer the editor has for the file, if it
     * has one, held until [releaseAgent].
     */
    fun openForAgent(path: String): CodeBufferInfo {
        val info = decode(CodeBufferInfo.serializer(), unlocked(CodeNative.OPEN_FILE, json { put("path", path) }))
        lock.withLock {
            // A project closed during the read: its buffers went with it.
            if (project == 0L) codeFail(CodeFailure.NotOpen)
            buffers += info.buffer
            agentHolds[info.buffer] = (agentHolds[info.buffer] ?: 0) + 1
        }
        return info
    }

    /**
     * Lets go of an [openForAgent] buffer: it closes only when the agent holds it no more and the editor never opened it
     * (decided under the lock, so an editor open racing this one keeps its buffer). Buffer ids are shared with the
     * editor, so the agent never closes a buffer a tab has.
     */
    fun releaseAgent(buffer: Long) {
        lock.withLock {
            val count = agentHolds[buffer] ?: return
            if (count > 1) { agentHolds[buffer] = count - 1; return }
            agentHolds.remove(buffer)
            if (project == 0L || buffer in editorBuffers || buffer !in buffers) return
            runCatching { native(CodeNative.CLOSE_FILE, project, 0, json { put("buffer", buffer) }) }
            buffers -= buffer
            userChanged.remove(buffer)
        }
    }

    /** Whether the editor has [buffer] open (a tab, or edits a close kept in the engine). */
    fun editorHolds(buffer: Long): Boolean = lock.withLock { buffer in editorBuffers }

    /**
     * When the person last changed [buffer] (a command, their undo or redo, a project replace), a mark on [timeSource];
     * null if never since it opened. Senko's edits don't count.
     */
    fun lastUserCommand(buffer: Long): ComparableTimeMark? = lock.withLock { userChanged[buffer] }

    fun info(buffer: Long): CodeBufferInfo =
        locked { decode(CodeBufferInfo.serializer(), run(CodeNative.INFO, json { put("buffer", buffer) })) }

    /**
     * SE_LINES: at most [MAX_LINES] lines, each longer than [maxCols] cut there ([CodeStyledLine.length]; null asks for
     * whole lines), with at most [budgetMs] of parsing (null: the engine's default slice). Lines of a revision the parse
     * hasn't reached come back plain and `styled: false`.
     */
    fun lines(buffer: Long, first: Int, count: Int, maxCols: Int? = MAX_DRAWN_COLUMNS, budgetMs: Int? = null): List<CodeStyledLine> = locked {
        val request = json {
            put("buffer", buffer); put("first", first); put("count", count)
            maxCols?.let { put("maxCols", it) }
            budgetMs?.let { put("budgetMs", it) }
        }
        val answer = decode(LinesAnswer.serializer(), run(CodeNative.LINES, request))
        answer.scopes?.let { if (it.size >= scopeNames.size) scopeNames = it }
        answer.lines
    }

    /**
     * The buffer's whole text (lines joined by `\n`, none cut), read [MAX_LINES] at a time with no parse work: a
     * recovery check and tests. Not for files the editor shows line by line.
     */
    fun wholeText(buffer: Long): String {
        val count = info(buffer).lineCount
        val out = StringBuilder()
        var first = 0
        while (first < count) {
            val page = lines(buffer, first, minOf(MAX_LINES, count - first), maxCols = null, budgetMs = 0)
            if (page.isEmpty()) break
            page.forEachIndexed { offset, line ->
                if (first + offset > 0) out.append('\n')
                out.append(line.text)
            }
            first += page.size
        }
        return out.toString()
    }

    /** SE_COMMAND; the request's own revision is the one checked. */
    fun command(request: CodeCommandRequest): CodeCommandResult = locked {
        val result = decode(CodeCommandResult.serializer(), run(CodeNative.COMMAND, request.json()))
        userChanged[request.buffer] = timeSource.markNow()
        result
    }

    /**
     * SE_EDIT: [edits] (ordered, not overlapping) at [revision] (the buffer's current one, else [CodeFailure.Stale] and
     * nothing changes), as one undo step. Holds the project lock for the call: call it on the main thread, with the
     * typing.
     */
    fun edit(buffer: Long, revision: Long, edits: List<CodeTextEdit>, origin: CodeOrigin): CodeCommandResult = locked {
        val input = buildJsonObject {
            put("buffer", buffer)
            put("edits", codeJson.encodeToJsonElement(ListSerializer(CodeTextEdit.serializer()), edits))
            put("origin", codeJson.encodeToJsonElement(CodeOrigin.serializer(), origin))
        }.toString().toByteArray(Charsets.UTF_8)
        val result = decode(CodeCommandResult.serializer(), run(CodeNative.EDIT, input, revision))
        if (origin == CodeOrigin.USER) userChanged[buffer] = timeSource.markNow()
        result
    }

    /** SE_TEXT_DIFF (no project lock, any thread). */
    fun textDiff(old: String, new: String, context: Int = 3): CodeTextDiff {
        val input = json { put("old", old); put("new", new); put("context", context) }
        return decode(CodeTextDiff.serializer(), native(CodeNative.TEXT_DIFF, 0, 0, input))
    }

    /**
     * SE_CLASSIFY_COMMAND for a command that runs in the project root: script files it runs are read from the project.
     * Outside the session's lock (the engine never takes the project lock for it); call it off the main thread.
     */
    fun classify(command: String): List<CodeRisk> =
        decode(ClassifyAnswer.serializer(), unlocked(CodeNative.CLASSIFY_COMMAND, json { put("command", command) })).risks

    /**
     * Undoes one step at [revision] (the buffer's current one, else [CodeFailure.Stale]): the lines it changed and one
     * caret where it ended.
     */
    fun undo(buffer: Long, revision: Long, user: Boolean = false): CodeCommandResult = history(CodeNative.UNDO, buffer, revision, user)

    /** [user]: the person's own undo or redo (the editor's), which counts as typing for [lastUserCommand]. */
    fun redo(buffer: Long, revision: Long, user: Boolean = false): CodeCommandResult = history(CodeNative.REDO, buffer, revision, user)

    private fun history(action: Int, buffer: Long, revision: Long, user: Boolean): CodeCommandResult = locked {
        val result = decode(CodeCommandResult.serializer(), run(action, json { put("buffer", buffer) }, revision))
        if (user) userChanged[buffer] = timeSource.markNow()
        result
    }

    /**
     * Writes the buffer to its file, outside the lock (call it off the main thread); [CodeFailure.DiskChanged] when it
     * changed on disk, unless [force]. A failed save leaves it dirty; an edit made during the write stays unsaved
     * ([CodeSaveResult.dirty]).
     */
    fun save(buffer: Long, force: Boolean): CodeSaveResult =
        decode(CodeSaveResult.serializer(), unlocked(CodeNative.SAVE, json { put("buffer", buffer); put("force", force) }))

    /**
     * SE_SAVE_COPY: the buffer's text, UTF-8, written to [file] directly in the project's recovery folder (outside the
     * lock; off the main thread). The buffer is unchanged. The answer's revision is the one written.
     */
    fun saveCopy(buffer: Long, file: File): Long =
        unlocked(CodeNative.SAVE_COPY, json { put("buffer", buffer); put("path", file.absolutePath) }).revision

    /** Closes the buffer; unsaved changes are dropped. */
    fun close(buffer: Long) {
        locked {
            run(CodeNative.CLOSE_FILE, json { put("buffer", buffer) })
            buffers -= buffer
            editorBuffers -= buffer
            userChanged.remove(buffer)
        }
    }

    // Files

    /** SE_LIST_DIR; the engine lists without its lock, and so does this (any thread). */
    fun listDir(rel: String): List<CodeEntry> =
        decode(ListSerializer(CodeEntry.serializer()), unlocked(CodeNative.LIST_DIR, json { put("path", rel) }))

    /** SE_RESCAN, outside the lock: call it off the main thread. */
    fun rescan(dirs: List<String>): List<CodeChange> {
        val request = JsonObject(mapOf("dirs" to JsonArray(dirs.map(::JsonPrimitive)))).toString().toByteArray(Charsets.UTF_8)
        return decode(ListSerializer(CodeChange.serializer()), unlocked(CodeNative.RESCAN, request))
    }

    fun create(rel: String, dir: Boolean) {
        locked { run(CodeNative.CREATE, json { put("path", rel); put("dir", dir) }) }
    }

    /** [CodeFailure.Busy] while the file (or one under the folder) is being saved: nothing was done. */
    fun rename(from: String, to: String) {
        locked { run(CodeNative.RENAME, json { put("from", from); put("to", to) }) }
    }

    /**
     * Moves [rel] to the project's trash; returns the buffers that closed with it. [CodeFailure.Busy] as for [rename].
     * Outside the session's lock (a trash on another file system is a copy): call it off the main thread.
     */
    fun delete(rel: String): List<Long> {
        val closed = decode(DeleteAnswer.serializer(), unlocked(CodeNative.DELETE, json { put("path", rel) })).closed
        lock.withLock {
            val gone = closed.toSet()
            buffers -= gone
            editorBuffers -= gone
            gone.forEach { agentHolds.remove(it); userChanged.remove(it) }
        }
        return closed
    }

    /**
     * SE_FIND_FILES: files whose path holds [query]'s characters in order, best first, at most [limit] (1 to 200).
     * Outside the lock (a project closed meanwhile fails with [CodeFailure.NotOpen]).
     */
    fun findFiles(query: String, limit: Int): List<CodeFileHit> =
        decode(ListSerializer(CodeFileHit.serializer()), unlocked(CodeNative.FIND_FILES, json { put("query", query); put("limit", limit) }))

    // Find and search

    /**
     * SE_FIND: [query] in the buffer's live text, at most 10 000 matches; with [replacement], each match carries its
     * replacement. Outside the lock (it searches a snapshot): [FindAnswer.revision] is the revision the matches are for.
     */
    fun find(buffer: Long, query: CodeQuery, replacement: String?): FindAnswer {
        val input = buildJsonObject {
            put("buffer", buffer)
            put("query", codeJson.encodeToJsonElement(CodeQuery.serializer(), query))
            replacement?.let { put("replacement", it) }
        }.toString().toByteArray(Charsets.UTF_8)
        val output = unlocked(CodeNative.FIND, input)
        return decode(FindAnswer.serializer(), output).copy(revision = output.revision)
    }

    /** SE_SEARCH_START: a project search job, polled with [searchPoll]; a bad query fails here. Outside the lock. */
    fun searchStart(query: CodeQuery, replacement: String?): Long {
        val input = buildJsonObject {
            put("query", codeJson.encodeToJsonElement(CodeQuery.serializer(), query))
            replacement?.let { put("replacement", it) }
        }.toString().toByteArray(Charsets.UTF_8)
        return decode(SearchStarted.serializer(), unlocked(CodeNative.SEARCH_START, input)).search
    }

    /** SE_SEARCH_POLL: the matches found since the last poll (never waits); `done` with the last ones. */
    fun searchPoll(search: Long, max: Int = 500): SearchPoll =
        decode(SearchPoll.serializer(), unlocked(CodeNative.SEARCH_POLL, json { put("search", search); put("max", max) }))

    /** SE_SEARCH_STOP: stops and forgets the job (one that is gone is fine). */
    fun searchStop(search: Long) {
        runCatching { unlocked(CodeNative.SEARCH_STOP, json { put("search", search) }) }
    }

    /**
     * SE_REPLACE_ALL over [files]: open ones change as one unsaved undo step each (with the lines that changed), closed
     * ones are rewritten on disk. Only files that changed come back.
     */
    fun replaceAll(query: CodeQuery, replacement: String, files: List<String>): List<CodeReplaced> = locked {
        val input = buildJsonObject {
            put("query", codeJson.encodeToJsonElement(CodeQuery.serializer(), query))
            put("replacement", replacement)
            put("files", JsonArray(files.map(::JsonPrimitive)))
        }.toString().toByteArray(Charsets.UTF_8)
        val changed = decode(ListSerializer(CodeReplaced.serializer()), run(CodeNative.REPLACE_ALL, input))
        val now = timeSource.markNow()
        changed.forEach { replaced -> replaced.buffer?.let { userChanged[it] = now } }
        changed
    }

    @Serializable
    data class FindAnswer(val matches: List<CodeFindMatch>, val truncated: Boolean, val revision: Long = 0)

    /** [skipped]: files not read because they are reached through a link (final with [done], 0 before). */
    @Serializable
    data class SearchPoll(val matches: List<CodeSearchMatch>, val done: Boolean, val truncated: Boolean, val skipped: Int = 0)

    /** SE_CLOSE_PROJECT. Later calls fail with [CodeFailure.NotOpen]. */
    internal fun closeProject(close: (Long) -> Unit = ::closeHandle) {
        val handle = lock.withLock {
            if (project == 0L) return
            val handle = project
            project = 0
            buffers.clear()
            editorBuffers.clear()
            agentHolds.clear()
            userChanged.clear()
            handle
        }
        // Outside the lock: SE_CLOSE_PROJECT may wait up to 3 s for language servers to close on their machines.
        close(handle)
    }

    // Git (Phase 4 Task 5)

    /**
     * A git action (SE_GIT_*) outside this session's lock, like [classify]: the engine takes its own project lock for the
     * ones that change files (checkout, stash, resolve, abort), so typing never waits here. Call it off the main thread
     * (CodeGitClient does). Refusals are git failures ([CodeFailure.fromGit]): only this path reads a git meaning into a
     * code, so a buffer's SE_STALE elsewhere stays [CodeFailure.Stale].
     */
    fun git(action: Int, input: ByteArray): CodeNative.Output {
        val handle = lock.withLock { project }
        if (handle == 0L) codeFail(CodeFailure.NotOpen)
        return try {
            CodeNative.run(action, handle, 0, input)
        } catch (refused: CodeNative.BridgeException) {
            throw CodeFailure.fromGit(refused)
        }
    }

    /**
     * A Run tab action (SE_RUN_SUGGEST, SE_RUN_REMOTE): outside the session lock like [git], but the bridge's refusal is
     * thrown unchanged ([CodeNative.BridgeException]), so only the Run tab decodes its codes (never the shared
     * CodeFailure.from). Keep it off the main thread.
     */
    fun runAction(action: Int, input: ByteArray): CodeNative.Output {
        val handle = lock.withLock { project }
        if (handle == 0L) codeFail(CodeFailure.NotOpen)
        return CodeNative.run(action, handle, 0, input)
    }

    /**
     * A language-server or no-server action (SE_LSP_*, SE_WORD_COMPLETE, SE_OUTLINE) outside this session's lock, like
     * [runAction]: none takes the engine's project lock for long, and SE_LSP_WAIT holds none while it waits, so typing
     * never waits here. A closed project is SE_HANDLE; a refusal comes back as the bridge's error unchanged (only the
     * language service reads its codes). Never on the main thread: plan, start, sync-and-restart and peek connect to a
     * machine, a stop with `waitMs` waits for it, and the wait blocks. CodeLanguageService is the only caller.
     */
    fun lsp(action: Int, input: ByteArray): CodeNative.Output {
        val handle = lock.withLock { project }
        if (handle == 0L) throw CodeNative.BridgeException(CodeNative.HANDLE, null, "closed", 0)
        return CodeNative.run(action, handle, 0, input)
    }

    /** A network git action (SE_GIT_FETCH, SE_GIT_PULL, SE_GIT_PUSH): the request is checked and the job started; its id. */
    fun gitJob(action: Int, input: ByteArray): Long = decode(JobStarted.serializer(), git(action, input)).job

    // Plumbing

    @Serializable
    private data class JobStarted(val job: Long)

    @Serializable
    private data class LinesAnswer(val lines: List<CodeStyledLine>, val scopes: List<String>? = null)

    @Serializable
    private data class DeleteAnswer(val closed: List<Long>)

    @Serializable
    private data class SearchStarted(val search: Long)

    @Serializable
    private data class ClassifyAnswer(val risks: List<CodeRisk>)

    private inline fun <T> locked(body: () -> T): T = lock.withLock {
        if (project == 0L) codeFail(CodeFailure.NotOpen)
        body()
    }

    /** A call the engine runs without the project lock: the session's lock is held only to read the handle. */
    private fun unlocked(action: Int, input: ByteArray, revision: Long = 0): CodeNative.Output {
        val handle = lock.withLock { project }
        if (handle == 0L) codeFail(CodeFailure.NotOpen)
        return native(action, handle, revision, input)
    }

    private fun run(action: Int, input: ByteArray, revision: Long = 0): CodeNative.Output = native(action, project, revision, input)

    private fun json(build: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit): ByteArray =
        buildJsonObject(build).toString().toByteArray(Charsets.UTF_8)

    companion object {
        /** How much of a very long line is read for drawing, in UTF-16 units (a cut line is read whole for a copy). */
        const val MAX_DRAWN_COLUMNS = 10_000
        /** SE_LINES answers at most this many lines (more is SE_LIMIT). */
        const val MAX_LINES = 2_000

        /** SE_CLOSE_PROJECT for a handle no session holds any more (failures dropped: the handle is gone either way). */
        internal fun closeHandle(handle: Long) {
            runCatching { native(CodeNative.CLOSE_PROJECT, handle, 0, null) }
        }

        /** [CodeNative.run] with a refusal mapped by [CodeFailure.from]. */
        internal fun native(action: Int, project: Long, revision: Long, input: ByteArray?): CodeNative.Output =
            try {
                CodeNative.run(action, project, revision, input)
            } catch (refused: CodeNative.BridgeException) {
                throw CodeFailure.from(refused)
            }

        internal fun <T> decode(serializer: kotlinx.serialization.KSerializer<T>, output: CodeNative.Output): T =
            try {
                codeJson.decodeFromString(serializer, output.text())
            } catch (unreadable: IllegalArgumentException) {
                throw CodeNative.BridgeException(CodeNative.PANIC, "unreadable answer", output.revision)
            }
    }
}
