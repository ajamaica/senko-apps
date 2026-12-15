package com.usesenko.app.sandbox

import android.content.Context
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.file.Files
import java.util.concurrent.ConcurrentHashMap

/** Owns the shared Rust store and guest lifecycles. Call boot only after stopping
 * the legacy backend and its host writers. Import never modifies their source.
 * Routing is switched by the app coordinator, not by constructing this owner. */
class RustRuntimeKernel(
    context: Context,
    val directory: File = activeDirectory(context),
    private val sourceOverride: File? = null,
) {
    private val context = context.applicationContext
    private val bootLock = Mutex()
    private val base = directory
    private val storage = File(base, "store")
    private val nativeDirectory = File(base, "native")
    private val source = sourceOverride ?: RootfsManager.getInstance(this.context).rootfsDir
    private val lifecycle = Any()
    private var accepting = true
    private class Owner(val session: RustRuntimeTransport) {
        @Volatile var process: RustRuntimeProcess? = null
        @Volatile var closeFailed = false
    }
    private val owners = ConcurrentHashMap<RustRuntimeTransport, Owner>()
    private val failedFiles = ConcurrentHashMap.newKeySet<RustRuntimeFiles>()
    @Volatile var isBooted = false
        private set

    suspend fun boot() = bootLock.withLock {
        if (isBooted) return@withLock
        withContext(Dispatchers.IO) {
            retryFailedCloses()
            val manager = RootfsManager.getInstance(context)
            if (!File(storage, "rootfs.bin").exists()) {
                // A missing/incorrect marker in an existing installation is not
                // permission to erase it and silently replace the user's files.
                check(!source.exists() || sourceOverride != null || manager.isInstalled) {
                    "Existing Alpine installation needs recovery before Rust migration; original files were retained"
                }
                if (!source.exists()) manager.installIfNeeded()
            }
            check(nativeDirectory.isDirectory || nativeDirectory.mkdirs()) { "Cannot create native runtime directory" }
            val assets = Files.createTempDirectory(context.cacheDir.toPath(), "senko-runtime-assets-").toFile()
            try {
                manager.stageRuntimeAssets(assets)
                val mounts = listOf(RustDirectoryMount(assets.canonicalPath, "/run/senko-assets"))
                val process = createProcess(
                    arguments = listOf("/bin/sh", "-c", BOOTSTRAP),
                    environment = defaultEnvironment(), mounts = mounts,
                    scope = { RustOffloadScope(null) }, renewableBudget = true,
                )
                val result = runInterruptible {
                    OneShotProcess.run(process, 120_000, killTree = { it.destroyForcibly() })
                }
                check(result.exitCode == 0) { "Rust runtime setup failed (${result.exitCode}): ${result.output}" }
                isBooted = true
                // The store now holds everything; the old Alpine folder (a PRoot install or
                // the fresh-install seed) is only read when no store exists, so free its space.
                if (sourceOverride == null && File(storage, "rootfs.bin").isFile) source.deleteRecursively()
            } finally {
                assets.deleteRecursively()
            }
        }
    }

    /** Every mount and identity is supplied by the app owner. Guest environment
     * values do not determine the chat, run, background policy, or write grants. */
    fun startProcess(
        arguments: List<String>,
        environment: Map<String, String> = emptyMap(),
        mounts: List<RustDirectoryMount> = emptyList(),
        scope: () -> RustOffloadScope,
        columns: Int? = null,
        rows: Int = 24,
        renewableBudget: Boolean = true,
        /** A Code project's shell (CodeShellConfinement): the runtime confines the session's view and network. */
        confinement: RustConfinement? = null,
    ): RustRuntimeProcess = synchronized(lifecycle) {
        check(accepting) { "Runtime maintenance is in progress" }
        check(isBooted) { "Rust runtime must be booted before starting a process" }
        retryFailedCloses()
        createProcess(arguments, defaultEnvironment() + environment, mounts, scope, columns, rows, renewableBudget, confinement)
    }

    /** The callback must finish all host I/O before returning; checkout paths
     * are temporary. Failed closes remain owned for retry. */
    fun <T> withFiles(mounts: List<RustDirectoryMount> = emptyList(), writing: Boolean = false,
                      body: (RustRuntimeFiles) -> T): T = synchronized(lifecycle) {
        check(accepting) { "Runtime maintenance is in progress" }
        check(isBooted) { "Rust runtime must be booted before file access" }
        retryFailedCloses()
        val files = RustRuntimeFiles(source.absolutePath, storage.absolutePath, nativeDirectory.absolutePath,
            mounts.map { it.copy(source = File(it.source).canonicalPath) }, legacyAndroid = true)
        try {
            val result = body(files)
            if (writing) files.commit()
            return result
        } finally {
            try { files.close() } catch (failure: Exception) { failedFiles.add(files); throw failure }
        }
    }

    private fun createProcess(
        arguments: List<String>, environment: Map<String, String>, mounts: List<RustDirectoryMount>,
        scope: () -> RustOffloadScope, columns: Int? = null, rows: Int = 24, renewableBudget: Boolean,
        confinement: RustConfinement? = null,
    ): RustRuntimeProcess {
        val canonicalMounts = mounts.map { it.copy(source = File(it.source).canonicalPath) }
        // A Code project's shell gets only the allowlisted variables, whatever was merged before (defaults, the person's,
        // Senko's managed ones): no credential of any kind (CodeShellEnvironment.allowed).
        val environment = if (confinement == null) environment else com.usesenko.app.code.senko.CodeShellEnvironment.allowed(environment)
        // A confined session (a Code project's shell) gets no native command and no native folder at all: its host-tool
        // allowlist is empty (CodeShellHostTools.ALLOWED), so nothing is lost, and the session-id gate in
        // NativeOffloadServer stays the second check, for unconfined shells started for a Code conversation.
        val confined = confinement != null
        val commands = if (confined) emptyList() else
            NativeOffloadServer.registeredHandlers.sorted().map { RustNativeCommand("/usr/local/bin/$it", it) }
        val session = RustRuntimeSession(
            rootfs = source.absolutePath, args = arguments, env = environment.map { "${it.key}=${it.value}" },
            storage = storage.absolutePath, legacyAndroid = true, mounts = canonicalMounts,
            nativeCommands = commands, nativeDirectory = if (confined) null else nativeDirectory.absolutePath,
            columns = columns, rows = rows, createMountTargets = true,
            // A confined session (a Code project's shell) also can't reach the device's own servers.
            network = if (confinement == null) RustNetworkPolicy.HOST else RustNetworkPolicy.EXTERNAL, confinement = confinement,
        )
        val owner = Owner(session)
        owners[session] = owner
        return try {
            // Third layer: a confined session's handler refuses whatever reaches it.
            val handler = if (confined) RustRuntimeHandler { native, job ->
                job.stderr.write(CodeShellHostTools.refusal(native.handler).toByteArray())
                CodeShellHostTools.EXIT
            } else NativeOffloadServer.runtimeHandler { scope().copy(mounts = canonicalMounts) }
            RustRuntimeProcess(
                session, handler,
                mergeError = true, renewableBudget = renewableBudget,
                closeFailure = { _, failure ->
                    owner.closeFailed = true
                    Log.e("RustRuntime", "Checkpoint failed; keeping session for retry", failure)
                },
                onClosed = { owners.remove(it) },
            ).also { owner.process = it }
        } catch (failure: Throwable) {
            session.cancel()
            try { session.close(); owners.remove(session) } catch (_: Exception) { owner.closeFailed = true }
            throw failure
        }
    }

    /** Called off the UI thread before suspension and after host file edits. */
    fun checkpoint() {
        for (owner in owners.values.toList()) {
            try { owner.session.checkpoint() } catch (failure: Exception) {
                if (owners.containsKey(owner.session)) throw failure
            }
        }
        retryFailedCloses()
    }

    fun refreshMounts() {
        for (owner in owners.values.toList()) {
            if (owner.closeFailed) continue
            try { owner.session.refreshMounts() } catch (failure: Exception) {
                if (owners.containsKey(owner.session)) throw failure
            }
        }
    }

    fun cancelAll() {
        for (owner in owners.values) {
            owner.session.cancel()
            owner.process?.destroy()
        }
    }

    /** Failed saves keep their only handle until an explicit retry succeeds. */
    fun retryFailedCloses() {
        for (files in failedFiles.toList()) { files.close(); failedFiles.remove(files) }
        for (owner in owners.values.toList()) {
            if (!owner.closeFailed) continue
            owner.session.close()
            owners.remove(owner.session, owner)
        }
    }

    /** Stop new work before touching store generations. Existing file callbacks finish first. */
    fun quiesce() = synchronized(lifecycle) {
        accepting = false
        val active = owners.values.toList()
        active.forEach { it.process?.destroyForcibly() ?: it.session.cancel() }
        active.forEach { owner ->
            check(owner.process?.waitFor(30, java.util.concurrent.TimeUnit.SECONDS) != false) {
                "Runtime did not stop; original store retained"
            }
        }
        retryFailedCloses()
        check(owners.isEmpty()) { "Runtime still has active owners" }
    }

    fun resumeAfterMaintenance() = synchronized(lifecycle) { accepting = true }

    /** Guest tar preserves links, modes and timestamps without exporting host symlinks. */
    fun homeArchive(backup: File, restore: Boolean) {
        check(backup.isDirectory || backup.mkdirs())
        val command = if (restore) "tar -xpf /run/senko-backup/root.tar -C /"
            else "tar -cpf /run/senko-backup/root.tar -C / root"
        val process = createProcess(listOf("/bin/sh", "-c", command), defaultEnvironment(),
            listOf(RustDirectoryMount(backup.canonicalPath, "/run/senko-backup", restore)),
            scope = { RustOffloadScope(null) }, renewableBudget = true)
        val result = OneShotProcess.run(process, 120_000, killTree = { it.destroyForcibly() })
        check(result.exitCode == 0) { "Home archive failed: ${result.output}" }
    }

    companion object {
        fun activeDirectory(context: Context): File {
            val base = File(context.filesDir, "senko-runtime")
            val pointer = File(base, "current")
            if (!pointer.exists() && !File(base, "current.bak").exists()) return base
            val name = android.util.AtomicFile(pointer).readFully().toString(Charsets.UTF_8).trim()
            require(name.matches(Regex("generation-[a-f0-9-]{36}"))) { "Invalid runtime generation pointer" }
            return File(base, name).also {
                check(File(it, "store/rootfs.bin").isFile) { "Selected runtime store is missing; retained sources were not modified" }
            }
        }

        fun activate(context: Context, directory: File) {
            val base = File(context.filesDir, "senko-runtime")
            require(directory.parentFile == base && directory.name.matches(Regex("generation-[a-f0-9-]{36}")))
            val file = android.util.AtomicFile(File(base, "current"))
            val output = file.startWrite()
            try {
                output.write(directory.name.toByteArray(Charsets.UTF_8))
                file.finishWrite(output)
            } catch (failure: Throwable) { file.failWrite(output); throw failure }
        }

        internal const val BOOTSTRAP = "set -e; mkdir -p /root /tmp /opt/bin /var/senko; " +
            // /var/senko replaced /var/minis: carry over an older environment once, then keep
            // /var/minis as an alias so existing skills, shortcuts and chats still resolve.
            "if [ -d /var/minis ] && [ ! -L /var/minis ]; then /bin/busybox cp -a /var/minis/. /var/senko/; rm -rf /var/minis; fi; " +
            "ln -sfn /var/senko /var/minis; " +
            "mkdir -p /var/senko/attachments /var/senko/offloads /var/senko/workspace /var/senko/browser /var/senko/memory " +
            "/var/senko/skills /var/senko/shared /var/senko/mcp-servers /var/senko/mounts; " +
            "/bin/busybox cp -R /run/senko-assets/. /; " +
            "rm -f /usr/lib/python3*/EXTERNALLY-MANAGED; " +
            // The minis-* commands became senko-*; drop the old scripts and native stubs,
            // and the profile script that is now /etc/profile.d/senko.sh.
            "cd /usr/local/bin; rm -f minis-browser-use minis-config minis-debug minis-hangtest minis-model-use " +
            "minis-sessions-cli minis-wait minis-mcp-cli minis-open minis-scheduled; cd /; " +
            "rm -f /etc/profile.d/minis.sh; " +
            "if test -d /usr/local/lib/minis-mcp-cli && test ! -L /usr/local/lib/minis-mcp-cli; then chmod -R u+w /usr/local/lib/minis-mcp-cli; rm -rf /usr/local/lib/minis-mcp-cli; fi; " +
            "if test -d /usr/local/lib/senko-mcp-cli; then chmod -R a-w /usr/local/lib/senko-mcp-cli; fi; sync"

        internal fun defaultEnvironment() = mapOf(
            "PATH" to "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/bin",
            "HOME" to "/root", "ENV" to "/etc/profile", "LANG" to "C.UTF-8", "CHARSET" to "UTF-8",
            "BROWSER" to "/usr/local/bin/senko-open", "NO_COLOR" to "1", "PYTHONDONTWRITEBYTECODE" to "1",
            "GOMAXPROCS" to "2", "NODE_COMPILE_CACHE" to "/root/.cache/node-compile", "TERM" to "dumb", "PS1" to "",
        )
    }
}
