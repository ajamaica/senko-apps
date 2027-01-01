package com.usesenko.app.code.core

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import com.usesenko.app.BuildConfig
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.senko.CodeCommitIdentity
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** How a clone is started and followed: the engine's SE_CLONE_* by default; tests drive the coordinator with their own. */
interface CodeCloneStarter {
    fun start(url: String, parent: File, name: String, depth: Int): Long
    /**
     * [auth] null is the anonymous clone; [CodeCloneAuth.GITHUB] lets the engine ask the credential provider for the
     * token. Starters that only clone anonymously (tests) refuse a GitHub clone rather than make it anonymous.
     */
    fun start(url: String, parent: File, name: String, depth: Int, auth: CodeCloneAuth?): Long {
        if (auth != null) throw CodeFailureException(CodeFailure.Clone(CodeCloneFailure.AUTH_REQUIRED))
        return start(url, parent, name, depth)
    }
    fun poll(clone: Long): CodeCloneState
    fun cancel(clone: Long)
}

/** The engine's shallow clone (SE_CLONE_START/POLL/CANCEL): anonymous, or with `"auth":"github"`. */
object CodeEngineCloner : CodeCloneStarter {
    @Serializable
    private data class Started(val clone: Long)

    override fun start(url: String, parent: File, name: String, depth: Int): Long = start(url, parent, name, depth, null)

    override fun start(url: String, parent: File, name: String, depth: Int, auth: CodeCloneAuth?): Long {
        val output = CodeSession.native(CodeNative.CLONE_START, 0, 0, request(url, parent, name, depth, auth))
        return CodeSession.decode(Started.serializer(), output).clone
    }

    /** SE_CLONE_START's JSON: `"auth"` only for a GitHub clone (the engine refuses unknown fields and values). */
    fun request(url: String, parent: File, name: String, depth: Int, auth: CodeCloneAuth?): ByteArray = buildJsonObject {
        put("url", url); put("parent", parent.path); put("name", name); put("depth", depth)
        if (auth != null) put("auth", auth.wire)
    }.toString().toByteArray(Charsets.UTF_8)

    override fun poll(clone: Long): CodeCloneState =
        CodeSession.decode(CodeCloneState.serializer(), CodeSession.native(CodeNative.CLONE_POLL, 0, 0, cloneJson(clone)))

    override fun cancel(clone: Long) {
        runCatching { CodeSession.native(CodeNative.CLONE_CANCEL, 0, 0, cloneJson(clone)) }
    }

    private fun cloneJson(clone: Long) = buildJsonObject { put("clone", clone) }.toString().toByteArray(Charsets.UTF_8)
}

/**
 * The sole owner of Code's engine projects and of the project registry (on ImagesModel's model): every operation is a
 * `suspend fun` that runs on one `Code-native-io` worker, where [live] is read and written. Sessions are leased: [open]
 * takes a hold and [close] releases it. An unheld project stays open (reopening is cheap) until, past [MAX_IDLE_OPEN]
 * open projects, the least recently used one with no holder and no open buffer is closed ([CodeSession.closeIfIdle],
 * one step under the session's lock); [closeAll] and [forget] close outright. Typing goes straight to the [CodeSession] from
 * [open], on the caller's thread under the session's lock; the workspace runs the session's slow calls off the main
 * thread. iOS
 * twin: Code/Core/CodeCoordinator.swift.
 */
class CodeCoordinator(
    private val store: CodeStore,
    private val cloner: CodeCloneStarter = CodeEngineCloner,
    private val pollMillis: Long = 200,
    /** A SAF tree's POSIX path, or null when it has none (MountedFoldersStore.resolvePosixPath). */
    private val resolveTree: suspend (Uri) -> String? = { null },
) : CodeSearchBackend {
    private class Live(val session: CodeSession, val root: File, var used: Long)

    private val worker = Executors.newSingleThreadExecutor { Thread(it, "Code-native-io") }
    private val io = worker.asCoroutineDispatcher()
    private val live = mutableMapOf<CodeProjectId, Live>()
    /**
     * SE_CLOSE_PROJECT runs here, never on [worker]: with language servers running it waits up to 3 s for them to close
     * on their machines, and the worker serves every project's opens and saves meanwhile. A reopen of a project still
     * closing waits for that close first ([awaitClosed]).
     */
    private val closer = Executors.newSingleThreadExecutor { Thread(it, "Code-close") }
    private val closing = java.util.concurrent.ConcurrentHashMap<CodeProjectId, java.util.concurrent.Future<*>>()
    private var clock = 0L

    // Library

    /** The recents, after the trash's old entries are purged ([CodeStore.purgeTrash], projects open now kept). */
    suspend fun recents(): List<CodeRecent> {
        val now = withContext(io) {
            runCatching { store.purgeTrash(keeping = live.keys.toSet()) }
            store.recents()
        }
        val waiting = now.filter { it.pendingName != null }
        if (waiting.isEmpty()) return now
        for (recent in waiting) settleName(recent.id)
        return withContext(io) { store.recents() }
    }

    suspend fun create(name: String): CodeRecent = withContext(io) { store.create(name) }

    /** Names a new project or clone can't take ([CodeStore.libraryNames]). */
    suspend fun libraryNames(): Set<String> = withContext(io) { store.libraryNames() }

    /** A picked SAF tree: opened in place by its POSIX path, or [CodeOpenFolder.CopyNeeded] (offer [copyIntoLibrary]). */
    suspend fun openFolder(tree: Uri): CodeOpenFolder {
        val path = resolveTree(tree)
        return withContext(io) { store.openFolder(path) }
    }

    /** A folder already in the library (one copied there from outside the app, such as the perf gate's) as a recent. */
    suspend fun addLibraryFolder(name: String): CodeRecent = withContext(io) { store.addLibraryFolder(name) }

    /**
     * Copy into Code: the tree's files copied into a new library folder [name] (through a hidden temporary folder, so a
     * failed copy leaves nothing behind), at most [MAX_COPY_ENTRIES] entries and [MAX_COPY_BYTES] bytes.
     */
    suspend fun copyIntoLibrary(context: Context, tree: Uri, name: String): CodeRecent = withContext(io) {
        CodeStore.checkName(name)
        val target = File(store.library, name)
        if (target.exists()) codeFail(CodeFailure.NameTaken)
        val temp = File(store.library, ".senko-copy-${UUID.randomUUID()}")
        try {
            if (!temp.mkdirs()) codeFail(CodeFailure.Storage("copy failed"))
            TreeCopy(context, tree).copyInto(temp)
            if (!temp.renameTo(target)) codeFail(CodeFailure.Storage("copy failed"))
            store.addLibraryFolder(name)
        } finally {
            if (temp.exists()) temp.deleteRecursively()
        }
    }

    /**
     * Clones [url] into the library as [name], emitting the engine's states; completes after DONE with the project
     * recorded, or throws [CodeFailure.Clone]. Cancelling the collector cancels the clone.
     */
    fun clone(url: String, name: String, auth: CodeCloneAuth? = null, identity: CodeCommitIdentity? = null): Flow<CodeCloneState> = flow {
        CodeStore.checkName(name)
        store.library.mkdirs()
        if (File(store.library, name).exists()) codeFail(CodeFailure.NameTaken)
        val clone = cloner.start(url, store.library, name, CLONE_DEPTH, auth)
        try {
            while (true) {
                val state = cloner.poll(clone)
                emit(state)
                when (state.phase) {
                    CodeClonePhase.DONE -> {
                        val recent = store.addLibraryFolder(name)
                        // The project keeps the URL it came from as `origin` (the one fetch, pull and push use) and,
                        // for a GitHub clone, the account's commit identity.
                        CodeProjectSettingsStore(store.appData).update(recent.id) { settings ->
                            settings.copy(remotes = settings.remotes + ("origin" to url),
                                commitIdentity = settings.commitIdentity ?: identity)
                        }
                        return@flow
                    }
                    CodeClonePhase.FAILED -> codeFail(CodeFailure.Clone(state.failure ?: CodeCloneFailure.IO))
                    else -> delay(pollMillis)
                }
            }
        } catch (cancelled: CancellationException) {
            cloner.cancel(clone)
            throw cancelled
        }
    }.flowOn(io)

    // Projects

    /** Opens the project (or returns the session already open) with its saved editor state. */
    suspend fun open(id: CodeProjectId): Pair<CodeSession, CodeProjectState> {
        settleName(id)
        awaitClosed(id)
        return withContext(io) { openOnWorker(id) }
    }

    private fun openOnWorker(id: CodeProjectId): Pair<CodeSession, CodeProjectState> {
        clock += 1
        live[id]?.takeIf { it.session.isOpen }?.let { entry ->
            entry.used = clock
            // Best effort, as for a new open: a registry that can't be written never leaves a hold no caller got.
            runCatching { store.touch(id) }
            entry.session.hold()
            return entry.session to store.state(id)
        }
        live.remove(id)
        val recent = store.recent(id) ?: codeFail(CodeFailure.NotOpen)
        val root = store.resolve(recent)
        // The recovery folder is the one place SE_SAVE_COPY may write (it need not exist yet).
        val request = buildJsonObject {
            put("root", root.absolutePath)
            put("trash", store.trashFor(id).absolutePath)
            put("recovery", store.recoveryFolder(id).absolutePath)
        }
        val output = CodeSession.native(CodeNative.OPEN_PROJECT, 0, 0, request.toString().toByteArray(Charsets.UTF_8))
        val session = CodeSession(id, output.project)
        session.hold()
        live[id] = Live(session, root, clock)
        runCatching { store.touch(id, CodeStore.isGit(root)) }
        closeIdleProjects(keeping = id)
        return session to store.state(id)
    }

    /** A close of [id] still running ([closer]) finishes first, off the worker. */
    private suspend fun awaitClosed(id: CodeProjectId) {
        val pending = closing[id] ?: return
        withContext(Dispatchers.IO) { runCatching { pending.get() } }
        closing.remove(id, pending)
    }

    /** How a project's handle is closed: on [closer], remembered until done. */
    private fun closeLater(id: CodeProjectId): (Long) -> Unit = { handle ->
        closing[id] = closer.submit { CodeSession.closeHandle(handle) }
    }

    /** The recent [id] names, or null (Senko's chat names the project after it). */
    suspend fun recent(id: CodeProjectId): CodeRecent? = withContext(io) { store.recent(id) }

    /** The folder of the open project [id], or null when it isn't open. */
    suspend fun root(id: CodeProjectId): File? = withContext(io) { live[id]?.root }

    /** The project's folder in Code's app data (beside its state; [forget] removes it): where its Senko cards are kept. */
    fun appDataFolder(id: CodeProjectId): File = File(store.appData, id.raw)

    /**
     * Saves the project's editor state in app data. A failed write keeps the last state and throws (the workspace's saver
     * tries again on the next change).
     */
    suspend fun saveState(state: CodeProjectState, id: CodeProjectId) {
        withContext(io) { store.saveState(state, id) }
    }

    /**
     * The open project's current branch, read from `.git/HEAD` (read-only, never written; the engine has no read path for
     * `.git`). A detached HEAD shows its short hash; null without a readable HEAD.
     */
    suspend fun gitBranch(id: CodeProjectId): String? = withContext(io) {
        val root = live[id]?.root ?: return@withContext null
        runCatching { File(root, ".git/HEAD").readText() }.getOrNull()?.let(CodeStore::branch)
    }

    // A project's files outside a workspace (tests and fixtures; the workspace calls its session).

    suspend fun listDir(id: CodeProjectId, rel: String): List<CodeEntry> = withContext(io) { session(id).listDir(rel) }

    suspend fun createEntry(rel: String, dir: Boolean, project: CodeProjectId) = withContext(io) { session(project).create(rel, dir) }

    suspend fun rename(from: String, to: String, project: CodeProjectId) = withContext(io) { session(project).rename(from, to) }

    /** Moves [rel] to the project's trash (engine), closing its buffers. Callers ask first. */
    suspend fun delete(rel: String, project: CodeProjectId) {
        withContext(io) { session(project).delete(rel) }
    }

    /**
     * Files matching [query] for quick open (SE_FIND_FILES), best first, off the main thread and off the worker (the
     * engine walks without the project's lock), so a slow walk never holds up an open or a save.
     */
    suspend fun findFiles(query: String, project: CodeProjectId): List<CodeFileHit> {
        val session = withContext(io) { session(project) }
        return withContext(Dispatchers.IO) { session.findFiles(query, QUICK_OPEN_LIMIT) }
    }

    // Recovery copies (CodeStore's, on the worker)

    /** Where [path]'s recovery copy is written (the folder made, the index updated). */
    suspend fun recoveryFile(path: String, project: CodeProjectId): File = withContext(io) { store.recoveryFile(path, project) }

    suspend fun recoveries(project: CodeProjectId): Map<String, File> = withContext(io) { store.recoveries(project) }

    /** The store's recovery calls on the caller's thread (the index has its own lock): no hop to the worker. */
    fun recoveryFileNow(path: String, project: CodeProjectId): File = store.recoveryFile(path, project)

    fun removeRecoveryNow(path: String, project: CodeProjectId) {
        runCatching { store.removeRecovery(path, project) }
    }

    fun moveRecoveriesNow(from: String, to: String, project: CodeProjectId) {
        runCatching { store.moveRecoveries(from, to, project) }
    }

    fun removeRecoveriesNow(under: String, project: CodeProjectId) {
        runCatching { store.removeRecoveries(under, project) }
    }

    suspend fun removeRecovery(path: String, project: CodeProjectId) {
        withContext(io) { runCatching { store.removeRecovery(path, project) } }
    }

    /**
     * Whether removing the project from the recents would discard unsaved edits: buffers a close nobody answered kept
     * open in the engine, or recovery copies. The library asks first.
     */
    suspend fun hasUnsavedWork(id: CodeProjectId): Boolean = withContext(io) {
        val kept = live[id]?.session?.let { it.holders == 0 && it.isOpen && it.hasOpenBuffers } ?: false
        kept || store.recoveries(id).isNotEmpty()
    }

    // Project search

    /**
     * SE_SEARCH for [query], as pages in path order, each with the disk stamps of its files (what a project replace
     * compares later). The engine call runs on [Dispatchers.IO], not on the worker, so [cancelSearch] and every other
     * operation go on meanwhile; cancelling the collector leaves the engine search to [cancelSearch].
     */
    override fun search(query: CodeQuery, replacement: String?, project: CodeProjectId): Flow<CodeSearchPage> = flow {
        val (session, root) = withContext(io) { live[project]?.let { it.session to it.root } } ?: codeFail(CodeFailure.NotOpen)
        // A file changed at or after this moment may have been read before or after the change: it gets no stamp, so a
        // replace skips it.
        val started = System.currentTimeMillis() * 1000
        // The engine's streaming job: each poll's matches go out as soon as they are there; the job stops with the
        // collector (a newer search, the panel closed), with a failure, or at its end.
        val job = session.searchStart(query, replacement)
        var done = false
        try {
            while (!done) {
                val poll = try {
                    session.searchPoll(job, SEARCH_PAGE)
                } catch (full: CodeFailureException) {
                    // SE_LIMIT: the answer couldn't be kept; nothing was lost, the next poll has it.
                    if (full.failure != CodeFailure.Limit) throw full
                    delay(SEARCH_POLL_MILLIS)
                    continue
                }
                done = poll.done
                if (poll.matches.isNotEmpty() || done) {
                    val stamps = stamps(poll.matches.map { it.path }.toSet(), root).filterValues { it.modified < started - STAMP_MARGIN_MICROS }
                    emit(CodeSearchPage(poll.matches, done && poll.truncated, stamps, skipped = if (done) poll.skipped else 0))
                }
                // A full page means more are waiting: poll again at once.
                if (!done && poll.matches.size < SEARCH_PAGE) delay(SEARCH_POLL_MILLIS)
            }
        } finally {
            if (!done) session.searchStop(job)
        }
    }.flowOn(Dispatchers.IO)

    /** Searches stop with their collector ([search]); nothing else is running to cancel. */
    override suspend fun cancelSearch(project: CodeProjectId) = Unit

    /** The disk stamps of [paths] now; a missing file has none. */
    override suspend fun diskStamps(paths: List<String>, project: CodeProjectId): Map<String, CodeDiskStamp> = withContext(io) {
        live[project]?.root?.let { stamps(paths.toSet(), it) } ?: emptyMap()
    }

    /**
     * A project replace in files no tab has open: each file whose disk stamp still equals `files[path]` goes to
     * SE_REPLACE_ALL (one call, rewritten on disk); the others (edited, saved or deleted since the preview) are skipped.
     */
    override suspend fun replaceAll(query: CodeQuery, replacement: String, files: Map<String, CodeDiskStamp>,
                                    project: CodeProjectId, openNow: suspend (String) -> CodeOpenFile?): CodeReplaceReport {
        // One file per call, each checked right before its write (codeReplaceEach). The engine calls run on the worker;
        // the tab check hops to the model's thread.
        return withContext(io) {
            val entry = live[project] ?: codeFail(CodeFailure.NotOpen)
            codeReplaceEach(files, stamp = { path -> stamps(setOf(path), entry.root)[path] }, openNow = openNow,
                replace = { path -> entry.session.replaceAll(query, replacement, listOf(path)) })
        }
    }

    /** Modification time and size of each path under [root] (the project's own files; read only). */
    private fun stamps(paths: Set<String>, root: File): Map<String, CodeDiskStamp> = paths.mapNotNull { path ->
        val file = File(root, path)
        val attributes = runCatching {
            java.nio.file.Files.readAttributes(file.toPath(), java.nio.file.attribute.BasicFileAttributes::class.java)
        }.getOrNull() ?: return@mapNotNull null
        if (!attributes.isRegularFile) return@mapNotNull null
        path to CodeDiskStamp(attributes.lastModifiedTime().to(java.util.concurrent.TimeUnit.MICROSECONDS), attributes.size())
    }.toMap()

    /**
     * Renames a project nobody holds ([CodeStore.renameProject]); a held one, or one whose unsaved buffers a close kept,
     * is refused ([CodeFailure.InUse]).
     */
    suspend fun renameProject(id: CodeProjectId, name: String) {
        withContext(io) { closeUnheld(id, dropBuffers = false) }
        // Its folder changes only once the engine let go of it.
        awaitClosed(id)
        withContext(io) { store.renameProject(id, name) }
    }

    /**
     * Renames a project from its own workspace: the title now, a library project's folder once nobody holds it
     * ([CodeStore.renameOpenProject]).
     */
    suspend fun renameOpenProject(id: CodeProjectId, name: String) {
        withContext(io) { store.renameOpenProject(id, name) }
        settleName(id)
    }

    /** The folder's waiting rename, unless a workspace holds the project or it has unsaved edits kept open. */
    private suspend fun settleName(id: CodeProjectId) {
        val free = withContext(io) { store.recent(id)?.pendingName != null && runCatching { closeUnheld(id, dropBuffers = false) }.isSuccess }
        if (!free) return
        awaitClosed(id)
        withContext(io) { if (id !in live) store.settleName(id) }
    }

    /** Deletes a project nobody holds ([CodeStore.deleteProject]); a held one is refused. The person confirmed first. */
    suspend fun deleteProject(id: CodeProjectId) {
        withContext(io) { closeUnheld(id, dropBuffers = true) }
        // Its folder changes only once the engine let go of it.
        awaitClosed(id)
        withContext(io) { store.deleteProject(id) }
    }

    /**
     * Forgets a recent: its state, recovery copies and trash go; its folder stays. A held project is refused
     * ([CodeFailure.InUse]); one with unsaved work ([hasUnsavedWork]) is closed with it, after the library asked.
     */
    suspend fun forget(id: CodeProjectId) {
        withContext(io) { closeUnheld(id, dropBuffers = true) }
        // Its folder changes only once the engine let go of it.
        awaitClosed(id)
        withContext(io) { store.forget(id) }
    }

    /** Releases the hold [open] took; a name given meanwhile goes to the folder. The project stays open while unheld, until the idle limit closes it. */
    suspend fun close(id: CodeProjectId) {
        withContext(io) { live[id]?.session?.release() }
        settleName(id)
    }

    /** Every open project's id (tests and diagnostics). */
    suspend fun openProjects(): List<CodeProjectId> = withContext(io) { live.keys.toList() }

    /** Closes every open project outright: SE_CLOSE_PROJECT drops unsaved buffers (tests, the app going away). */
    suspend fun closeAll() {
        withContext(io) { live.keys.toList().forEach { runCatching { closeNow(it) } } }
        closing.keys.toList().forEach { awaitClosed(it) }
    }

    /** Stops the worker; the coordinator is unusable afterwards. */
    fun shutdown() {
        worker.shutdown()
        closer.shutdown()
    }

    // Plumbing

    private fun session(id: CodeProjectId): CodeSession = live[id]?.session ?: codeFail(CodeFailure.NotOpen)

    private fun closeNow(id: CodeProjectId) {
        val entry = live.remove(id) ?: return
        entry.session.closeProject(closeLater(id))
    }

    /** Closes [id] when nobody holds it; [dropBuffers] closes it with buffers a close kept (their edits go). */
    private fun closeUnheld(id: CodeProjectId, dropBuffers: Boolean) {
        val entry = live[id] ?: return
        if (entry.session.holders > 0) codeFail(CodeFailure.InUse)
        if (dropBuffers) entry.session.closeProject(closeLater(id)) else if (!entry.session.closeIfIdle(closeLater(id))) codeFail(CodeFailure.InUse)
        live.remove(id)
    }

    /** Past [MAX_IDLE_OPEN], closes the least recently used projects that no one holds and that have no open buffer. */
    private fun closeIdleProjects(keeping: CodeProjectId) {
        val candidates = live.entries.filter { it.key != keeping }.sortedBy { it.value.used }.map { it.key }
        for (oldest in candidates) {
            if (live.size <= MAX_IDLE_OPEN) return
            val entry = live[oldest] ?: continue
            if (entry.session.closeIfIdle(closeLater(oldest))) live.remove(oldest)
        }
    }

    /** A SAF tree walked through DocumentsContract, copied into a plain folder. */
    private class TreeCopy(private val context: Context, private val tree: Uri) {
        private var entries = 0
        private var bytes = 0L

        fun copyInto(target: File) = copyChildren(DocumentsContract.getTreeDocumentId(tree), target)

        private fun copyChildren(documentId: String, target: File) {
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, documentId)
            val columns = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
            )
            val rows = context.contentResolver.query(children, columns, null, null, null) ?: codeFail(CodeFailure.Storage("tree unreadable"))
            val found = mutableListOf<Triple<String, String, Boolean>>()
            rows.use { cursor ->
                while (cursor.moveToNext()) {
                    val name = cursor.getString(1) ?: continue
                    found += Triple(cursor.getString(0), name, cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR)
                }
            }
            for ((childId, name, isDir) in found) {
                if (name.isEmpty() || name == "." || name == ".." || '/' in name) continue
                entries += 1
                if (entries > MAX_COPY_ENTRIES) codeFail(CodeFailure.Limit)
                val out = File(target, name)
                if (isDir) {
                    if (!out.mkdir()) codeFail(CodeFailure.Storage("copy failed"))
                    copyChildren(childId, out)
                } else {
                    val uri = DocumentsContract.buildDocumentUriUsingTree(tree, childId)
                    val input = context.contentResolver.openInputStream(uri) ?: codeFail(CodeFailure.Storage("copy failed"))
                    input.use { source ->
                        out.outputStream().use { sink ->
                            val buffer = ByteArray(64 * 1024)
                            while (true) {
                                val read = source.read(buffer)
                                if (read < 0) break
                                bytes += read
                                if (bytes > MAX_COPY_BYTES) codeFail(CodeFailure.Limit)
                                sink.write(buffer, 0, read)
                            }
                        }
                    }
                }
            }
        }
    }

    companion object {
        /** The bridge allows 8 projects in the process; keep room under it. */
        const val MAX_IDLE_OPEN = 4
        const val CLONE_DEPTH = 50
        /** Quick open's answers: at most this many rows. */
        const val QUICK_OPEN_LIMIT = 50
        /** Matches a page of project search holds at most (one poll of the engine's search job). */
        const val SEARCH_PAGE = 500
        /** How often a running search job is polled. */
        const val SEARCH_POLL_MILLIS = 50L
        /**
         * Files modified less than this before a search started get no stamp: a coarse clock or a 1–2 s file system can
         * round a write made during the search down to before it began.
         */
        const val STAMP_MARGIN_MICROS = 2_000_000L
        const val MAX_COPY_ENTRIES = 500_000
        const val MAX_COPY_BYTES = 2L shl 30

        @Volatile private var instance: CodeCoordinator? = null
        @Volatile private var testRemotesAsked = false

        /**
         * The app's coordinator, on the app's store and mounted folders. Making it configures the engine once
         * ([configureApp], on the coordinator's worker, so it runs before the worker's first engine call).
         */
        fun shared(context: Context): CodeCoordinator = instance ?: synchronized(this) {
            instance ?: run {
                val app = context.applicationContext
                com.usesenko.app.code.git.CodeGitHub.attach(app)
                CodeCoordinator(CodeStore.application(app), resolveTree = { tree ->
                    (app as SenkoApp).mountedFoldersStore.resolvePosixPath(tree, app)
                }).also { coordinator ->
                    instance = coordinator
                    coordinator.worker.execute { configureApp(app) }
                }
            }
        }

        /**
         * The engine's folders: the state folder is `noBackupFilesDir/code/engine`, where the engine keeps known hosts
         * and git records. No Code shell can see or write it: the runtime's guest sees only its image and the folders
         * bound into it (`files/senko-global/{memory,skills,shared,mcp-servers}`, a chat's `files/senko-sessions/<id>/…`,
         * the runtime's assets, the folders the person mounted, and for a Code shell its project, private HOME and a
         * scratch /tmp), and `no_backup` is a sibling of `files/`, never bound, never offered through the system's
         * document picker, and never in Auto Backup. The test remotes' folder (`noBackupFilesDir/code/test-remotes`, where
         * UI tests keep `file://` remotes) only in debug builds and only when asked ([askTestRemotes]); never in release.
         */
        fun engineFolders(context: Context, testRemotes: Boolean = testRemotesAsked): Pair<File, File?> {
            val base = File(context.noBackupFilesDir, "code")
            return File(base, "engine") to if (BuildConfig.DEBUG && testRemotes) File(base, "test-remotes") else null
        }

        /** SE_CONFIGURE with these folders (made if missing). The engine keeps the last configuration. */
        fun configureEngine(stateDir: File, testRemoteRoot: File?) {
            listOfNotNull(stateDir, testRemoteRoot).forEach { folder ->
                if (!folder.isDirectory && !folder.mkdirs()) codeFail(CodeFailure.Storage("state folder"))
            }
            val request = buildJsonObject {
                put("stateDir", stateDir.absolutePath)
                testRemoteRoot?.let { put("testRemoteRoot", it.absolutePath) }
            }
            CodeSession.native(CodeNative.CONFIGURE, 0, 0, request.toString().toByteArray(Charsets.UTF_8))
        }

        /**
         * Debug builds only, for UI tests (CodeActivity's [com.usesenko.app.code.ui.CodeActivity.EXTRA_TEST_REMOTES], or an
         * instrumented test's argument): configures the engine again with the test remotes' folder.
         */
        fun askTestRemotes(context: Context) {
            if (!BuildConfig.DEBUG) return
            testRemotesAsked = true
            val app = context.applicationContext
            shared(app).worker.execute { configureApp(app) }
        }

        /** Debug builds only: a UI test asked for the test remotes ("Use this remote?" may then store a `file://` remote). */
        fun testRemotesOn(): Boolean = BuildConfig.DEBUG && testRemotesAsked

        /** Whether the last [configureApp] succeeded (the engine has the app's folders and provider). */
        @Volatile private var configured = false

        /**
         * The engine configured for the app (SE_CONFIGURE and the credential provider), on the coordinator's worker, even
         * when no project was opened this launch: Settings › Build machines calls it before any SSH action. Tried again
         * while it fails; false with Code off or when the engine refused.
         */
        suspend fun prepareEngine(context: Context): Boolean {
            if (!CodeFeature.isEnabled) return false
            val app = context.applicationContext
            val coordinator = shared(app)
            return withContext(coordinator.io) {
                if (!configured) configureApp(app)
                configured
            }
        }

        /** Registers the credential provider and configures the engine; with Code off, nothing. Failures are dropped
         * (git and SSH actions answer `notConfigured` then, and [prepareEngine] tries again). */
        private fun configureApp(app: Context) {
            if (!CodeFeature.isEnabled) return
            // Configured only with the provider in place too: without it the token and the seed answer "none", and the
            // failures would read as sign-in problems.
            configured = runCatching {
                check(com.usesenko.app.code.git.CodeCredentialProvider.register(app)) { "no provider" }
                val (state, remotes) = engineFolders(app)
                configureEngine(state, remotes)
            }.isSuccess
        }
    }
}
