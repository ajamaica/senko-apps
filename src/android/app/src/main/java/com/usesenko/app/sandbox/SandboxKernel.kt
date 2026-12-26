package com.usesenko.app.sandbox

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.util.Log
import com.usesenko.app.data.FileMentionIndex
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.data.isAcceptableTreeDocumentId
import java.io.File
import java.util.TimeZone
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.abs

/** App owner for the shared Rust guest runtime, namespaces, and lifecycle. */
object SandboxKernel {

    private const val TAG = "SandboxKernel"

    @Volatile
    var isBooted: Boolean = false
        private set

    var applicationContext: Context? = null
        private set
    private val previewLock = Any()

    /** Custom environment variables injected into every guest command. */
    val customEnvironment: MutableMap<String, String> = java.util.concurrent.ConcurrentHashMap()

    /** Bind mounts: Linux path -> host filesystem path. */
    val bindMounts: MutableMap<String, String> = java.util.concurrent.ConcurrentHashMap()

    private val bootLock = Mutex()
    lateinit var runtime: RustRuntimeKernel
        private set

    /** Import the legacy installation once, then own all execution in Rust. */
    /**
     * The link sweep the app starts at launch ([sweepAppFolderLinks]). The first boot waits for it,
     * so no runtime attaches to an app folder before the sweep is done.
     */
    @Volatile
    private var startupLinkSweep: kotlinx.coroutines.Job? = null

    /** Called once by the app at launch with the running sweep. */
    fun awaitLinkSweepBeforeBoot(sweep: kotlinx.coroutines.Job) { startupLinkSweep = sweep }

    /**
     * One host-side pass over every app-owned mount folder (the shared ones and each chat's)
     * removing links that break the runtime's rule, for links made before the rule existed.
     * Connected folders are never touched.
     */
    /**
     * [sweepAppFolderLinks] once per app version: [marker] (outside every mount and every backup)
     * names the version whose sweep completed, and is written only after it did. Later links are
     * the runtime's: it cleans app-owned mounts on attach and refresh. Null when skipped.
     */
    fun sweepAppFolderLinksOncePerVersion(filesDir: File, marker: File, version: String): GuestFolderFiles.Sweep? {
        if (runCatching { marker.readText() }.getOrNull() == version) return null
        val sweep = sweepAppFolderLinks(filesDir)
        if (sweep.failed == 0) runCatching { marker.parentFile?.mkdirs(); marker.writeText(version) }
        return sweep
    }

    fun sweepAppFolderLinks(filesDir: File): GuestFolderFiles.Sweep {
        var total = GuestFolderFiles.Sweep(0, 0)
        val global = File(filesDir, "senko-global")
        for (name in sharedFolderNames) total += GuestFolderFiles.removeRuleBreakingLinks(File(global, name))
        val sessions = File(filesDir, "senko-sessions")
        if (java.nio.file.Files.isDirectory(sessions.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
            for (session in sessions.listFiles().orEmpty()) {
                if (!java.nio.file.Files.isDirectory(session.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue
                for (name in perSessionSubdirs) total += GuestFolderFiles.removeRuleBreakingLinks(File(session, name))
            }
        }
        return total
    }

    suspend fun boot(context: Context) = bootLock.withLock {
        if (isBooted) return@withLock
        startupLinkSweep?.join()
        withContext(Dispatchers.IO) {
            applicationContext = context.applicationContext
            if (!::runtime.isInitialized) runtime = RustRuntimeKernel(context)
            removeUnfinishedBackups(context)
            for ((key, value) in RustRuntimeKernel.defaultEnvironment()) customEnvironment.putIfAbsent(key, value)
            customEnvironment["TZ"] = posixTz()
            customEnvironment.putAll(systemProxyEnv(context))
            registerGlobalBindMounts(context)
            applyMountedFoldersSnapshot(context)
            runtime.boot()
            isBooted = true
            removeStaleMountPoints()
            com.usesenko.app.ui.sandbox.MirrorSpeedTestViewModel.applyAllActiveMirrors(context)
            com.usesenko.app.ui.sandbox.MirrorSpeedTestViewModel.autoDetectOnceIfNeeded(context)
        }
    }

    suspend fun reset(context: Context, keepUserData: Boolean): File? {
        if (keepUserData) boot(context)
        return bootLock.withLock {
            withContext(Dispatchers.IO) {
                val previous = if (::runtime.isInitialized) runtime else null
                val wasBooted = isBooted
                val base = File(context.filesDir, "senko-runtime")
                val candidateDirectory = File(base, "generation-${java.util.UUID.randomUUID()}")
                check(base.isDirectory || base.mkdirs())
                check(candidateDirectory.mkdir())
                val source = File(candidateDirectory, "import")
                var candidate: RustRuntimeKernel? = null
                var pointerMoved = false
                var backup: File? = null
                // Null until this attempt set the fresh-install flag; then what the flag was before.
                var flagBefore: Boolean? = null
                try {
                    previous?.quiesce()
                    ExecutionCoordinator.stopCurrentCommand()
                    if (keepUserData) {
                        // Named before anything is written into it, so a failure of the archive
                        // itself still leaves the rollback a folder to delete.
                        val folder = File(context.filesDir, "runtime-backups/${java.util.UUID.randomUUID()}")
                        backup = folder
                        requireNotNull(previous).homeArchive(folder, restore = false)
                    }
                    RootfsManager.getInstance(context).extractFreshRuntime(source)
                    candidate = RustRuntimeKernel(context, candidateDirectory, source)
                    candidate.boot()
                    backup?.let { candidate.homeArchive(it, restore = true) }
                    candidate.quiesce()
                    pointerMoved = true
                    RustRuntimeKernel.activate(context, candidateDirectory)
                    runtime = candidate
                    applicationContext = context.applicationContext
                    for ((key, value) in RustRuntimeKernel.defaultEnvironment()) customEnvironment.putIfAbsent(key, value)
                    registerGlobalBindMounts(context)
                    applyMountedFoldersSnapshot(context)
                    isBooted = true
                    candidate.resumeAfterMaintenance()
                    context.getSharedPreferences("mirror_settings", Context.MODE_PRIVATE).let { settings ->
                        val before = settings.getBoolean("rootfs.freshInstall", false)
                        settings.edit().putBoolean("rootfs.freshInstall", true).apply()
                        flagBefore = before
                    }
                    com.usesenko.app.ui.sandbox.MirrorSpeedTestViewModel.applyAllActiveMirrors(context)
                    com.usesenko.app.ui.sandbox.MirrorSpeedTestViewModel.autoDetectOnceIfNeeded(context)
                    // The reset has succeeded, and only now does its backup get the mark that lets
                    // a restore be offered: a process that dies before this line leaves an archive
                    // without it, which the next boot deletes.
                    backup?.let { File(it, BACKUP_COMPLETE).writeText("") }
                    // Until here the previous generation is whole on disk, so a failure above can
                    // put it back; nothing below can fail the reset.
                    source.deleteRecursively()
                    // /root was already restored into the new generation; nothing else reads the
                    // retired generations or the old Alpine folder. The backup stays, so the
                    // caller can offer to restore it; it replaces any earlier backup.
                    removeRetiredRuntimes(context, candidateDirectory, backup)
                    backup
                } catch (failure: Throwable) {
                    val current = candidate != null && ::runtime.isInitialized && runtime === candidate
                    ResetRollback<RustRuntimeKernel>(
                        cancel = { it.cancelAll() },
                        resume = { it.resumeAfterMaintenance() },
                        restorePointer = { selectRuntimeDirectory(context, it.directory) },
                        makeCurrent = { runtime = it; isBooted = wasBooted },
                        keepCurrent = { isBooted = true },
                        retireSessions = { ExecutionCoordinator.stopCurrentCommand() },
                        discardAttempt = { discardResetAttempt(context, candidate, candidateDirectory, backup, flagBefore) },
                    ).undo(candidate, previous, current, pointerMoved, failure)
                    throw failure
                }
            }
        }
    }

    private fun selectRuntimeDirectory(context: Context, directory: File) =
        selectRuntimeDirectory(File(context.filesDir, "senko-runtime"), directory) { RustRuntimeKernel.activate(context, it) }

    /**
     * Remove what a rolled-back reset made: the new generation's folder, the backup of this
     * attempt (a later restore must never be offered an archive from a reset that failed), and
     * the fresh-install flag when the attempt set it. Called only once the previous runtime is
     * current again on disk. Nothing here may fail the rollback.
     */
    private fun discardResetAttempt(
        context: Context, candidate: RustRuntimeKernel?, candidateDirectory: File, backup: File?, flagBefore: Boolean?,
    ) {
        try {
            // Its work was cancelled; wait until it has let go of its files. If it does not, the
            // folder stays for the next successful reset to remove.
            candidate?.quiesce()
            candidateDirectory.deleteRecursively()
        } catch (failure: Throwable) {
            Log.w(TAG, "Half-made runtime left on disk: ${failure.javaClass.simpleName}")
        }
        try {
            backup?.deleteRecursively()
            File(context.filesDir, "runtime-backups").takeIf { it.list().isNullOrEmpty() }?.delete()
            if (flagBefore == false) {
                context.getSharedPreferences("mirror_settings", Context.MODE_PRIVATE).edit().remove("rootfs.freshInstall").apply()
            }
        } catch (failure: Throwable) {
            Log.w(TAG, "Reset leftovers not fully removed: ${failure.javaClass.simpleName}")
        }
    }

    /** Delete every runtime except [active]: older generations, a failed reset's partial one,
     *  the pre-generation store at the base, and the old Alpine folder. Call only after
     *  [active] is the activated, booted generation. With a [backup] just made, every other
     *  home backup goes too, so there is never more than one; without one, backups are left alone. */
    private fun removeRetiredRuntimes(context: Context, active: File, backup: File?) {
        val base = File(context.filesDir, "senko-runtime")
        base.listFiles()?.filter { it.isDirectory && it.name.startsWith("generation-") && it != active }
            ?.forEach { it.deleteRecursively() }
        if (active != base) listOf("store", "native").forEach { File(base, it).deleteRecursively() }
        File(context.filesDir, "alpine-rootfs").deleteRecursively()
        val backups = File(context.filesDir, "runtime-backups")
        if (backup != null) backups.listFiles()?.filter { it.name != backup.name }?.forEach { it.deleteRecursively() }
        backups.takeIf { it.list().isNullOrEmpty() }?.delete()
    }

    /**
     * Delete the backup folders no reset finished: those without the mark. Runs at boot, when no
     * reset can be under way. Never fails its caller.
     */
    internal fun removeUnfinishedBackups(context: Context) {
        try {
            val backups = File(context.filesDir, "runtime-backups")
            backups.listFiles()?.filter { it.isDirectory && !File(it, BACKUP_COMPLETE).isFile }?.forEach { it.deleteRecursively() }
            backups.takeIf { it.list().isNullOrEmpty() }?.delete()
        } catch (failure: Throwable) {
            Log.w(TAG, "Unfinished backups not removed: ${failure.javaClass.simpleName}")
        }
    }

    /** Written into a backup folder after its archive is whole. */
    private const val BACKUP_COMPLETE = "complete"

    /**
     * The home backup a restore may use, or null: a folder under `runtime-backups` that carries
     * the mark a reset writes last and a non-empty archive. A reset that died before the mark, or
     * was rolled back, is never offered. Of several (there should be one) the newest mark wins.
     */
    fun homeBackup(context: Context): File? =
        File(context.filesDir, "runtime-backups").listFiles().orEmpty()
            .filter { it.isDirectory && File(it, BACKUP_COMPLETE).isFile && File(it, "root.tar").length() > 0 }
            .maxByOrNull { File(it, BACKUP_COMPLETE).lastModified() }

    suspend fun restoreHome(context: Context, backup: File) {
        boot(context)
        bootLock.withLock {
            withContext(Dispatchers.IO) {
                try {
                    runtime.quiesce()
                    ExecutionCoordinator.stopCurrentCommand()
                    runtime.homeArchive(backup, restore = true)
                } finally { runtime.resumeAfterMaintenance() }
            }
        }
    }

    fun <T> withSessionFiles(context: Context, sessionId: String?, writing: Boolean = false, body: (RustRuntimeFiles) -> T): T {
        if (!isBooted) kotlinx.coroutines.runBlocking(Dispatchers.IO) { boot(context) }
        return runtime.withFiles(ExecutionCoordinator.fileMounts(context, sessionId), writing, body)
    }

    /** Immutable preview copy. UI consumers may retain this path after the file view closes. */
    fun cachedReadFile(context: Context, sessionId: String?, guest: String): File? = runCatching {
        withSessionFiles(context, sessionId) { files ->
            check(!files.stat(guest).isDirectory) { "Cannot preview a directory" }
            val source = files.path(guest)
            val directory = File(context.cacheDir, "runtime-previews").also { check(it.isDirectory || it.mkdirs()) }
            val temporary = File.createTempFile("preview-", ".tmp", directory)
            try {
                val digest = java.security.MessageDigest.getInstance("SHA-256")
                source.inputStream().use { input -> temporary.outputStream().use { output ->
                    val buffer = ByteArray(65536)
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        check(total <= 512L * 1024 * 1024) { "Preview exceeds runtime file limit" }
                        digest.update(buffer, 0, count); output.write(buffer, 0, count)
                    }
                } }
                val suffix = File(guest).extension.lowercase(java.util.Locale.ROOT).filter { it in 'a'..'z' || it in '0'..'9' }.take(16)
                val name = digest.digest().joinToString("") { "%02x".format(it) } + if (suffix.isEmpty()) "" else ".$suffix"
                val destination = File(directory, name)
                synchronized(previewLock) {
                    java.nio.file.Files.move(temporary.toPath(), destination.toPath(),
                        java.nio.file.StandardCopyOption.ATOMIC_MOVE, java.nio.file.StandardCopyOption.REPLACE_EXISTING)
                    destination.setLastModified(System.currentTimeMillis())
                    var size = directory.listFiles().orEmpty().sumOf { it.length() }
                    for (file in directory.listFiles().orEmpty().filter { it != destination && !it.name.endsWith(".tmp") }.sortedBy { it.lastModified() }) {
                        if (size <= 256L * 1024 * 1024) break
                        val bytes = file.length(); if (file.delete()) size -= bytes
                    }
                }
                destination
            } finally { temporary.delete() }
        }
    }.getOrNull()

    // Code runs (Phase 4 Task 9c)

    /**
     * A command the person started from a Code project's Run tab, on a terminal of [columns] × [rows]. It is confined
     * exactly as the project's shell is (CodeShellConfinement.confinement, the one builder): it writes only the project
     * ([projectRoot], a guest path in Code's library), its private [home] and its own scratch folder at `/tmp` (one per
     * [runId]); `.git/config`, hooks, info and `objects/info` stay read-only; the chats' home and Senko's folders are hidden;
     * no native host tool; network `external` (RustRuntimeKernel.createProcess, which also keeps only
     * CodeShellEnvironment.allowed of the environment). The confinement is always built here: there is no way to start an
     * unconfined process through this entry, and anything that doesn't check out ([runId], [projectRoot] or [home] of the
     * wrong shape) throws before anything starts. The script starts in the project with HOME made
     * (ShellScope.CodeProject.startLine). Never the person's Terminal ([TerminalSession]). Suspends for boot; the returned
     * process's input and output are the terminal's.
     */
    suspend fun startCodeRun(
        context: Context, runId: String, projectRoot: String, home: String, command: String,
        environment: Map<String, String>, columns: Int, rows: Int,
    ): RustRuntimeProcess {
        require(codeRunId(runId)) { "Invalid run identifier" }
        require(codeRunRoot(projectRoot)) { "Invalid project root" }
        require(codeRunHome(home)) { "Invalid project home" }
        require('\u0000' !in command) { "Invalid command" }
        boot(context)
        return withContext(Dispatchers.IO) {
            runtime.refreshMounts()
            val scratch = com.usesenko.app.code.senko.CodeShellConfinement.scratchDirectory(context, runId).apply { mkdirs() }
            check(scratch.isDirectory) { "No scratch folder" }
            ShellScopeRegistry.markOwned(runId)
            val confinement = com.usesenko.app.code.senko.CodeShellConfinement.confinement(projectRoot, home)
            val env = environment + mapOf("TERM" to "xterm-256color", "TZ" to posixTz())
            val script = ShellScope.CodeProject(projectRoot, home).startLine + "\n" + command + "\n"
            runtime.startProcess(
                arguments = listOf("/bin/sh", "-c", script),
                environment = env,
                // The global folders without any chat's own (attachments, offloads, workspace, browser); the confinement
                // hides the rest of Senko's folders anyway.
                mounts = runtimeMounts(ExecutionCoordinator.sharedMounts()) +
                    RustDirectoryMount(scratch.canonicalPath, com.usesenko.app.code.senko.CodeShellConfinement.SCRATCH, readOnly = false),
                scope = { RustOffloadScope(runId) },
                columns = columns.coerceIn(1, 500), rows = rows.coerceIn(1, 300),
                renewableBudget = true,
                confinement = confinement,
            )
        }
    }

    /** `code-run-<project id>`: lowercase letters, digits and dashes. */
    internal fun codeRunId(id: String) = id.startsWith("code-run-") && id.length <= 128 && id.all { it in 'a'..'z' || it in '0'..'9' || it == '-' }

    private val hostImportLock = Any()
    private var lastHostImport = 0L

    /**
     * Brings what changed in the shared folders outside the runtime into every running shell. Blocking: call it off the
     * UI thread. Safe to call often: lines sent in a burst (a paste, key repeat) share one walk. A failure is left for
     * the next command's own refresh to report.
     */
    fun importHostChanges() {
        if (!isBooted || !::runtime.isInitialized) return
        synchronized(hostImportLock) {
            if (android.os.SystemClock.elapsedRealtime() - lastHostImport < HOST_IMPORT_GAP_MS) return
            runCatching { runtime.refreshMounts() }
            lastHostImport = android.os.SystemClock.elapsedRealtime()
        }
    }
    private const val HOST_IMPORT_GAP_MS = 100L

    /** A folder inside Code's library as the runtime sees it, with no `..`, `.` or empty step and no control character. */
    internal fun codeRunRoot(root: String): Boolean {
        val prefix = com.usesenko.app.code.senko.CodeProject.GUEST_LIBRARY
        if (!root.startsWith(prefix) || root.any { it.isISOControl() }) return false
        val rest = root.removePrefix(prefix).trimEnd('/')
        return rest.isNotEmpty() && rest.split('/').all { it.isNotEmpty() && it != "." && it != ".." }
    }

    /** A project's private HOME (CodeShellEnvironment.home). */
    internal fun codeRunHome(home: String): Boolean {
        val name = home.removePrefix("/home/senko-code/")
        return home.startsWith("/home/senko-code/") && name.isNotEmpty() && name.all { it in 'a'..'z' || it in '0'..'9' || it == '-' }
    }

    /**
     * One mount per entry, in the map's order. The guest runtime refuses every file view and shell
     * when one host folder is mounted twice, so of several entries with one canonical source only
     * the first is mounted. A writable mount that holds a read-only one is mounted read-only
     * ([readOnlyWhereNested]): read-only wins.
     */
    fun runtimeMounts(mounts: Map<String, String>): List<RustDirectoryMount> {
        val sources = HashSet<String>()
        val result = ArrayList<RustDirectoryMount>(mounts.size)
        for ((guest, host) in mounts) {
            val source = File(host).canonicalPath
            if (sources.add(source)) result += RustDirectoryMount(source, guest, isLinuxPathUnderReadOnlyMount(guest), isAppOwnedMount(guest))
            else if (isLinuxPathUnderReadOnlyMount(guest)) {
                // A skipped entry for the same folder that is read-only makes the kept one read-only.
                val index = result.indexOfFirst { it.source == source }
                if (index >= 0) result[index] = result[index].copy(readOnly = true)
            }
        }
        // A count only: the folders stay out of the log.
        if (result.size < mounts.size) Log.w(TAG, "${mounts.size - result.size} mount(s) skipped: their host folder is already mounted")
        val (checked, locked) = readOnlyWhereNested(result)
        if (locked > 0) Log.w(TAG, "$locked mount(s) made read-only: a read-only folder is inside them")
        return checked
    }

    /** The app's own folders: the shared ones and a chat's. Connected folders, and anything else, are not. */
    internal fun isAppOwnedMount(guest: String): Boolean =
        guest.removePrefix("${GuestPaths.ROOT}/").let { name -> guest.startsWith("${GuestPaths.ROOT}/") && (name in sharedFolderNames || name in perSessionSubdirs) }

    fun runtimeScope(sessionId: String?, backgroundCheck: Boolean = false): RustOffloadScope {
        val tracker = com.usesenko.app.service.SessionActivityTracker
        val runId = sessionId?.takeIf { it in tracker.activeSessions.value }?.let { tracker.runProgress.value[it]?.runId }
        return RustOffloadScope(sessionId, runId, backgroundCheck = backgroundCheck)
    }

    // ── Bind mount table ────────────────────────────────────────────────────

    private const val CONNECTED_PREFIX = ConnectedFolders.PREFIX
    private const val EXTERNAL_STORAGE_AUTHORITY = "com.android.externalstorage.documents"

    /** Folders every chat shares; each lives under `senko-global` in the files dir. */
    private val sharedFolderNames = listOf("memory", "skills", "shared", "mcp-servers")

    /** Folders each chat owns. The table only knows the last chat's, so lookups skip them. */
    private val perSessionSubdirs: Set<String> = setOf("attachments", "offloads", "workspace", "browser")

    fun addBindMount(linuxPath: String, hostPath: String) {
        bindMounts[linuxPath] = hostPath
    }

    fun removeBindMount(linuxPath: String) {
        bindMounts.remove(linuxPath)
    }

    fun clearBindMounts() {
        bindMounts.clear()
    }

    /** Point the four shared guest folders at this context's files dir, creating them if needed. */
    fun registerGlobalBindMounts(context: Context) {
        val home = File(context.filesDir, "senko-global")
        for (name in sharedFolderNames) {
            val folder = File(home, name)
            folder.mkdirs()
            bindMounts["${GuestPaths.ROOT}/$name"] = folder.absolutePath
        }
    }

    // ── Connected folders ───────────────────────────────────────────────────

    /** The folders the user connected. Assigned once at app start; read on every use. */
    @Volatile
    var mountedFoldersStore: MountedFoldersStore? = null

    private val connectedFolders = ConnectedFolders(bindMounts, { mountedFoldersStore?.entries?.value }, ::logLine)

    private fun logLine(priority: Int, message: String) {
        Log.println(priority, TAG, message)
    }

    /** The host paths of the connected folders as they are mapped right now, for the log labels. */
    fun connectedHostPaths(): List<String> = bindMounts.filterKeys { it.startsWith(CONNECTED_PREFIX) }.values.toList()

    /**
     * Make the connected-folder part of [bindMounts] match the store as it is right now.
     * Only keys under the connected-folders prefix are touched.
     */
    fun applyMountedFoldersSnapshot(context: Context) = refreshConnectedFolders(context, storeChanged = false) { }

    /** The host folder of a stored connected folder as the kernel would mount it now, or null. */
    internal fun connectedFolderHostPath(context: Context, entryId: String): String? =
        connectedFolders.hostPath(folderDevices.get()(context), entryId)

    /**
     * Take the snapshot and deal with what it found. [stopShells] stops the guest shells that
     * still hold the old mounts.
     */
    internal fun refreshConnectedFolders(
        context: Context,
        storeChanged: Boolean,
        stopShells: (removed: Collection<String>?) -> Unit = ExecutionCoordinator::stopShellsMounting,
    ) {
        val result = connectedFolders.snapshot(folderDevices.get()(context))
        // The log labels are prepared from the mapped host paths: whatever changed them, they are made again.
        com.usesenko.app.logging.LogPathRoots.invalidate()
        // A store change alters mounts in other ways too (a new name, the write switch). Without
        // one, shells are stopped only when a folder went away, for example a revoked grant.
        // Then only the shells that hold a removed folder; the others keep running.
        if (storeChanged) stopShells(null) else if (result.removed.isNotEmpty()) stopShells(result.removed)
        // A disconnected folder leaves the mount point the runtime made for it inside the guest.
        // Clearing it reads and writes the guest's store, so it does not run on the caller's thread,
        // and it starts only after the shells that held the folder were stopped. A snapshot that
        // could not read the grants removed nothing, so there is nothing to clear.
        if (result.grantsRead && result.removed.isNotEmpty() && isBooted) {
            Thread({ removeStaleMountPoints() }, "senko-mount-points").apply { isDaemon = true }.start()
        }
    }

    /** How the connected-folder code reaches the device. JVM tests, which have none, put their own here. */
    internal val folderDevices = java.util.concurrent.atomic.AtomicReference<(Context) -> FolderDevice> { DeviceFolders(it) }

    private val mountPointCleanup = Any()

    /**
     * Remove the empty folders under the guest's connected-folders folder that no connected
     * folder uses now. A folder that holds anything is the guest's own and stays. Needs a booted
     * runtime that accepts work; when it cannot run, the next boot or disconnect tries again.
     */
    internal fun removeStaleMountPoints() = synchronized(mountPointCleanup) {
        if (!isBooted || !::runtime.isInitialized) return@synchronized
        try {
            val parent = CONNECTED_PREFIX.trimEnd('/')
            // No connected folder is mounted in this view, so every entry is the guest's own folder.
            runtime.withFiles(emptyList()) { files ->
                // Only a real folder: if the guest put a link there, its target is not ours to tidy.
                if (!files.stat(parent, follow = false).isDirectory) return@withFiles
                var removed = false
                for (entry in files.list(parent)) {
                    val path = CONNECTED_PREFIX + entry.path.substringAfterLast('/')
                    if (!entry.isDirectory || bindMounts.containsKey(path)) continue
                    try {
                        files.remove(path, directory = true)
                        removed = true
                    } catch (_: Exception) {
                        // Not empty: files the guest wrote there stay where they are.
                    }
                }
                // Most boots find nothing to remove, and then nothing is written.
                if (removed) files.commit()
            }
        } catch (failure: Throwable) {
            Log.w(TAG, "Leftover mount points not removed: ${failure.javaClass.simpleName}")
        }
    }

    fun isLinuxPathUnderReadOnlyMount(linuxPath: String): Boolean {
        // Fold first, then map the legacy root, so neither `..` nor the old name can dodge the check.
        val path = GuestPaths.normalize(foldedGuestPath(linuxPath) ?: return false)
        if (!path.startsWith(CONNECTED_PREFIX)) return false
        val name = path.substring(CONNECTED_PREFIX.length).substringBefore('/')
        if (name.isEmpty()) return false
        val folder = mountedFoldersStore?.entries?.value?.firstOrNull { it.name == name } ?: return false
        return !folder.effectiveWritable
    }

    /**
     * An absolute guest path with empty and `.` segments dropped and each `..` taking back the
     * segment before it (at the root it takes nothing). Null for a path that is not absolute.
     * Links are not followed: the guest runtime enforces a mount's own flag for those.
     */
    private fun foldedGuestPath(path: String): String? {
        if (!path.startsWith('/')) return null
        val kept = ArrayList<String>()
        for (segment in path.split('/')) {
            when (segment) {
                "", "." -> Unit
                ".." -> if (kept.isNotEmpty()) kept.removeAt(kept.size - 1)
                else -> kept += segment
            }
        }
        return "/" + kept.joinToString("/")
    }

    /** Connected folders that can be reached on the host right now, for the file mention index. */
    fun mountEntriesForIndex(context: Context): List<FileMentionIndex.MountEntry> =
        connectedFolders.mountable(folderDevices.get()(context)).map { FileMentionIndex.MountEntry(it.folder.name, File(it.hostPath)) }

    /** The connected folders a chat's shell or file view mounts right now: guest path to host path. */
    internal fun connectedFolderMounts(context: Context): Map<String, String> =
        // Host paths are the ones resolved just now from the granted addresses, the same the
        // snapshot uses. The path kept in the store file is never mounted.
        connectedFolders.mounts(folderDevices.get()(context))

    /** The real device behind [ConnectedFolders]. */
    private class DeviceFolders(private val context: Context) : FolderDevice {
        override fun hostPath(treeUri: String): String? = hostPathOfTree(context, treeUri)

        override fun grantedTreeAddresses(): Set<String> =
            context.contentResolver.persistedUriPermissions.filter { it.isReadPermission }.mapTo(HashSet()) { it.uri.toString() }

        override fun accessSummary(): String = storageAccessSummary(context)
    }

    /** Host path behind an external-storage tree address, or null when it cannot be reached. */
    private fun hostPathOfTree(context: Context, treeUri: String): String? {
        try {
            val uri = Uri.parse(treeUri)
            if (uri.authority != EXTERNAL_STORAGE_AUTHORITY) return null
            val documentId = DocumentsContract.getTreeDocumentId(uri)
            val volume = documentId.substringBefore(':')
            val relative = documentId.substringAfter(':', "")
            if (!isAcceptableTreeDocumentId(documentId)) {
                // No volume, or a relative path that climbs: it would name a folder outside the grant.
                Log.w(TAG, "Connected folder address refused: no volume or a '..' in its path")
                return null
            }
            val volumeRoot = if (volume.equals("primary", ignoreCase = true)) {
                Environment.getExternalStorageDirectory()
            } else {
                removableVolumeRoot(context, volume)
            }
            if (volumeRoot == null) {
                Log.w(TAG, "No storage volume for a connected folder (primary=${volume.isEmpty() || volume.equals("primary", ignoreCase = true)})")
                return null
            }
            return reachableFolderPath(if (relative.isEmpty()) volumeRoot else File(volumeRoot, relative), ::logLine)
        } catch (failure: Throwable) {
            Log.w(TAG, "Connected folder did not resolve: ${failure.javaClass.simpleName}: ${com.usesenko.app.logging.LogPathRoots.shown(com.usesenko.app.util.SecretRedaction.errorAnswer(failure.message.orEmpty(), 120))}")
            return null
        }
    }

    /** Root folder of a non-primary volume. Only API 30 and later expose it. */
    private fun removableVolumeRoot(context: Context, volume: String): File? {
        val storage = context.getSystemService(Context.STORAGE_SERVICE) as? StorageManager ?: return null
        val match = storage.storageVolumes.firstOrNull { it.uuid.equals(volume, ignoreCase = true) } ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) match.directory else null
    }

    /** One line for the log on how this app may reach shared storage. Guarded per API level. */
    private fun storageAccessSummary(context: Context): String {
        val api = Build.VERSION.SDK_INT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return "api=$api allFilesAccess=${Environment.isExternalStorageManager()}"
        }
        val canRead = context.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        val legacy = if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q) Environment.isExternalStorageLegacy().toString() else "n/a"
        return "api=$api readStorage=$canRead legacyStorage=$legacy"
    }

    // ── Time zone ───────────────────────────────────────────────────────────

    /**
     * The device's current UTC offset as a POSIX `TZ` value, for example `LCL-5:30` for +05:30.
     * POSIX counts westward, so the sign is the reverse of the usual one.
     */
    fun posixTz(): String {
        val offsetMinutes = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1000 / 60
        val hours = offsetMinutes / 60
        val minutes = abs(offsetMinutes % 60)
        // The sign is the whole offset's, so +00:30 is `-0:30`. Zero prints as `+0`.
        val sign = if (offsetMinutes > 0) "-" else "+"
        // Built by hand: a formatter would use the default locale's digits, which the guest cannot read.
        val minutePart = if (minutes == 0) "" else ":" + minutes.toString().padStart(2, '0')
        return "LCL$sign${abs(hours)}$minutePart"
    }

    /** Recompute `TZ` for new guest commands and return it. */
    fun updateTimezone(): String {
        val zone = posixTz()
        customEnvironment["TZ"] = zone
        Log.i(TAG, "Time zone is now $zone")
        return zone
    }

    // ── Proxy ───────────────────────────────────────────────────────────────

    private val proxyAddressNames = listOf("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY")
    private val proxyBypassNames = listOf("no_proxy", "NO_PROXY")
    private const val PROXY_BYPASS = "localhost,127.0.0.1,::1"

    /**
     * The system proxy as environment values. All six names are always present, empty when
     * there is no proxy, so a running shell can be told to drop the old values.
     */
    fun systemProxyEnv(context: Context): Map<String, String> {
        var bypass = PROXY_BYPASS
        val address = try {
            val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val proxy = connectivity?.defaultProxy
            val host = proxy?.host
            val port = proxy?.port ?: 0
            if (host.isNullOrBlank() || port <= 0) {
                ""
            } else {
                bypass = bypassList(proxy?.exclusionList)
                "http://${proxyAuthority(host)}:$port"
            }
        } catch (failure: Throwable) {
            Log.w(TAG, "System proxy lookup failed: ${failure.message}")
            ""
        }
        val values = HashMap<String, String>()
        for (name in proxyAddressNames) values[name] = address
        for (name in proxyBypassNames) values[name] = if (address.isEmpty()) "" else bypass
        return values
    }

    /**
     * The local addresses, then the hosts the system proxy itself excludes. The system writes a
     * wildcard as `*.name`; tools that read `no_proxy` expect a leading dot instead.
     */
    private fun bypassList(exclusions: Array<String>?): String {
        val hosts = LinkedHashSet(PROXY_BYPASS.split(','))
        for (entry in exclusions.orEmpty()) {
            var host = entry.trim()
            if (host.startsWith('[')) {
                // An IPv6 address is listed without brackets, like the local `::1`.
                if (!host.endsWith(']')) continue
                host = host.substring(1, host.length - 1)
            } else if (host.startsWith("*.")) {
                host = host.substring(1)
            } else if (host.length > 1 && host.startsWith('*')) {
                // `*name` also means "ends with name"; a lone `*` (every host) is passed on.
                host = host.substring(1)
            }
            if (host.isNotEmpty()) hosts += host
        }
        return hosts.joinToString(",")
    }

    /**
     * The host as it stands in a URL. An IPv6 literal needs brackets, or its last group reads as
     * the port, and the `%` before a zone id has to be written `%25` inside them.
     */
    private fun proxyAuthority(host: String): String {
        val bare = host.removePrefix("[").removeSuffix("]")
        if (':' !in bare) return host
        val zone = bare.indexOf('%')
        val address = if (zone < 0 || bare.startsWith("%25", zone)) bare
        else bare.substring(0, zone) + "%25" + bare.substring(zone + 1)
        return "[$address]"
    }

    /** Re-read the system proxy into the environment for new guest commands and return it. */
    fun updateProxy(context: Context): Map<String, String> {
        val values = systemProxyEnv(context)
        customEnvironment.putAll(values)
        val address = values["http_proxy"].orEmpty()
        Log.i(TAG, if (address.isEmpty()) "Proxy cleared" else "Proxy is now ${com.usesenko.app.util.SecretRedaction.address(address)}")
        return values
    }

    private fun mountedHostPath(base: File, tail: String): File? {
        if (tail.indexOf('\u0000') >= 0 || tail.split('/').any { it == ".." }) return null
        var file = base.canonicalFile
        for (part in tail.split('/').filter { it.isNotEmpty() && it != "." }) {
            file = File(file, part)
            if (java.nio.file.Files.isSymbolicLink(file.toPath())) return null
        }
        return file
    }

    /**
     * The host file a guest path names, for untrusted callers such as a web page. Unlike
     * [resolveSessionHostPath] it never reads through the guest file system, where a link planted
     * in one folder could name a file in another: a link anywhere on the path is refused.
     * [sessionId] null resolves only the session-independent folders.
     */
    fun resolveHostFileWithoutLinks(sessionId: String?, path: String, context: Context): File? {
        val linuxPath = GuestPaths.normalize(path)
        val rest = linuxPath.removePrefix("/var/senko/")
        val subdir = rest.substringBefore('/')
        if (!linuxPath.startsWith("/var/senko/")) return null
        if (subdir !in perSessionSubdirs) return mountedPath(linuxPath)
        if (sessionId == null || !sessionId.matches(Regex("[A-Za-z0-9_-]+"))) return null
        return mountedHostPath(File(context.filesDir, "senko-sessions/$sessionId/$subdir"), rest.substringAfter('/', ""))
    }

    fun resolveSessionHostPath(sessionId: String, path: String, context: Context): File? {
        if (!sessionId.matches(Regex("[A-Za-z0-9_-]+"))) return null
        val linuxPath = GuestPaths.normalize(path)
        val rest = linuxPath.removePrefix("/var/senko/")
        val subdir = rest.substringBefore('/')
        if (linuxPath.startsWith("/var/senko/") && subdir in perSessionSubdirs) {
            val base = File(context.filesDir, "senko-sessions/$sessionId/$subdir")
            val tail = rest.substringAfter('/', "")
            mountedHostPath(base, tail)?.let { return it }
        } else mountedPath(linuxPath)?.let { return it }
        return cachedReadFile(context, sessionId, linuxPath)
    }

    private fun mountedPath(linuxPath: String): File? {
        // Session-independent callers never inherit the last chat's mounts.
        for (mount in bindMounts.keys.sortedByDescending { it.length }) {
            if (mount.removePrefix("/var/senko/") in perSessionSubdirs) continue
            if (linuxPath == mount || linuxPath.startsWith("$mount/")) {
                return mountedHostPath(File(bindMounts[mount] ?: continue), linuxPath.removePrefix(mount).trimStart('/'))
            }
        }
        return null
    }

    /** Read-only resolution for UI clients. Base files are immutable preview copies. */
    fun resolveHostPath(path: String): File? {
        val linuxPath = GuestPaths.normalize(path)
        mountedPath(linuxPath)?.let { return it }
        val context = applicationContext ?: return null
        if (!isBooted) return null
        return cachedReadFile(context, null, linuxPath)
    }
}
