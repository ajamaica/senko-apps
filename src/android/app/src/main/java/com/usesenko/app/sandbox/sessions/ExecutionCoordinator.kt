package com.usesenko.app.sandbox

import android.content.Context
import com.usesenko.app.code.senko.CodeShellConfinement
import com.usesenko.app.code.senko.CodeShellEnvironment
import com.usesenko.app.data.ServiceIntegration
import com.usesenko.app.data.repository.EnvVarRepository
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/** Serializes commands within each chat while keeping each chat's guest state separate. */
object ExecutionCoordinator {
    data class CommandResult(val output: String, val exitCode: Int, val durationMs: Long)
    var envVarRepository: EnvVarRepository? = null
    var managedEnvironment: (suspend (sessionId: String) -> Map<String, String>)? = null
    /**
     * Whether a session's stored conversation owns its shell (a Code project's chat, by its stored document kind): true,
     * false, or null when the session isn't stored (yet). Set at app start; null in tests that don't need it.
     */
    var storedConversationOwnsShell: (suspend (sessionId: String) -> Boolean?)? = null
    /** Sessions whose stored conversation was found not to own its shell (a session never changes kind). */
    private val ordinarySessions: MutableSet<String> = ConcurrentHashMap.newKeySet()
    /** One Code command at a time per session (each in its own fresh process). */
    private val codeLocks = ConcurrentHashMap<String, Mutex>()
    /** GitHub's credential keys, from the app's integrations catalog (read once). */
    @Volatile private var integrations: List<ServiceIntegration>? = null
    private lateinit var appContext: Context
    private class Session(val shell: PersistentShell, val mounted: Set<String>) {
        val lock = Mutex()
        @Volatile var retired = false
        var keys: Set<String> = emptySet()
    }
    private val sessions = ConcurrentHashMap<String, Session>()
    private val creation = Mutex()
    private val privateDirectories = listOf("attachments", "offloads", "workspace", "browser")
    private val sharedDirectories = listOf("memory", "skills", "shared", "mcp-servers")

    fun init(context: Context) { appContext = context.applicationContext }

    private fun mounts(context: Context, sessionId: String): Map<String, String> = buildMap {
        privateDirectories.forEach { name ->
            put("${GuestPaths.ROOT}/$name", File(context.filesDir, "senko-sessions/$sessionId/$name").apply { mkdirs() }.absolutePath)
        }
        sharedDirectories.forEach { name ->
            put("${GuestPaths.ROOT}/$name", File(context.filesDir, "senko-global/$name").apply { mkdirs() }.absolutePath)
        }
        putAll(SandboxKernel.connectedFolderMounts(context))
    }

    private suspend fun environment(sessionId: String): Map<String, String> {
        val managed = runCatching { managedEnvironment?.invoke(sessionId).orEmpty() }.getOrDefault(emptyMap())
        // The app's values (the runtime's defaults, the proxy, the managed service's) win over the user's of the same name.
        return GuestEnvironment.compose(SandboxKernel.customEnvironment + managed, envVarRepository?.allAsDict().orEmpty())
    }

    /**
     * Whether [sessionId]'s conversation owns its shell (a Code project's): marked in [ShellScopeRegistry], or found so by
     * its stored document kind (then marked). Its commands then run only in a project scope, never the chat's own.
     */
    suspend fun ownsShell(sessionId: String): Boolean {
        if (ShellScopeRegistry.isOwned(sessionId)) return true
        if (sessionId in ordinarySessions) return false
        val stored = try {
            storedConversationOwnsShell?.invoke(sessionId)
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Throwable) {
            // The store couldn't answer: treated as a Code conversation for this call (no chat shell, no host tools).
            return true
        }
        when (stored) {
            true -> markOwned(sessionId)
            false -> ordinarySessions += sessionId
            null -> Unit
        }
        return ShellScopeRegistry.isOwned(sessionId)
    }

    /** A session whose stored row was read (or made) by its chat with a kind that doesn't own its shell. */
    fun noteOrdinary(sessionId: String) {
        if (!ShellScopeRegistry.isOwned(sessionId)) ordinarySessions += sessionId
    }

    /** What is known without asking the store: true owns its shell, false ordinary, null not known yet. */
    fun knownOwnsShell(sessionId: String): Boolean? = when {
        ShellScopeRegistry.isOwned(sessionId) -> true
        sessionId in ordinarySessions -> false
        else -> null
    }

    /** [ownsShell] from a thread that may block (a native handler's worker thread, never the main thread). */
    fun ownsShellBlocking(sessionId: String): Boolean =
        ShellScopeRegistry.isOwned(sessionId) || kotlinx.coroutines.runBlocking { ownsShell(sessionId) }

    /**
     * Marks [sessionId] as owning its shell. The first time, its persistent chat shell (if one runs, with the chat's whole
     * environment) is stopped, so nothing started there before keeps running beside the project shell.
     */
    fun markOwned(sessionId: String) {
        if (ShellScopeRegistry.markOwned(sessionId)) sessions.remove(sessionId)?.let { it.retired = true; it.shell.stop() }
    }

    /**
     * Runs [command] for [sessionId]. [scope] [ShellScope.Chat] (the default) is the chat's persistent shell as before,
     * refused ([ShellUnavailableException]) for a session whose conversation owns its shell. [ShellScope.CodeProject] runs
     * a fresh one-shot shell in the project root with the project's environment ([codeEnvironment]) and marks the session.
     */
    suspend fun execute(
        sessionId: String,
        command: String,
        timeout: Long = 600_000L,
        scope: ShellScope = ShellScope.Chat,
        lineCallback: ((String) -> Unit)? = null,
    ): CommandResult {
        when (scope) {
            is ShellScope.CodeProject -> {
                markOwned(sessionId)
                return executeInProject(sessionId, command, timeout, scope, lineCallback)
            }
            ShellScope.Chat -> if (ownsShell(sessionId)) throw ShellUnavailableException()
        }
        val start = System.currentTimeMillis()
        val session = creation.withLock {
            val context = appContext
            if (!SandboxKernel.isBooted) SandboxKernel.boot(context)
            sessions[sessionId] ?: run {
                val bindings = mounts(context, sessionId)
                bindings.forEach { (guest, host) -> SandboxKernel.addBindMount(guest, host) }
                Session(PersistentShell(context, sessionId, bindings), bindings.keys.toSet()).also { sessions[sessionId] = it }
            }
        }
        return session.lock.withLock {
            // Marked meanwhile (a Code command started between the check above and here): no chat shell.
            if (ShellScopeRegistry.isOwned(sessionId)) { sessions.remove(sessionId, session); session.shell.stop(); throw ShellUnavailableException() }
            if (session.retired) throw kotlinx.coroutines.CancellationException("Session stopped")
            session.shell.ensureStarted()
            if (session.retired) { session.shell.stop(); throw kotlinx.coroutines.CancellationException("Session stopped") }
            SandboxKernel.runtime.refreshMounts()
            val values = environment(sessionId)
            session.shell.applyEnvironment(values, session.keys)
            session.keys = values.keys.toSet()
            val result = session.shell.executeCommand(command, timeout, lineCallback)
            SandboxKernel.runtime.checkpoint()
            // The model reads this text: strip terminal control noise and keep head and tail within the cap.
            val output = TerminalSanitizer.truncateIfNeeded(TerminalSanitizer.sanitize(result.first))
            CommandResult(output, result.second, System.currentTimeMillis() - start)
        }
    }

    /**
     * A one-shot process's mounts and environment for [sessionId]. A session whose conversation owns its shell (a Code
     * project's) gets the environment without GitHub or SSH credentials (CodeShellEnvironment.filtered).
     */
    suspend fun oneShotContext(context: Context, sessionId: String): Pair<Map<String, String>, Map<String, String>> {
        val environment = environment(sessionId) + mapOf("SENKO_CHAT_SESSION_ID" to sessionId, "TZ" to SandboxKernel.posixTz(), "TERM" to "dumb")
        if (!ownsShell(sessionId)) return mounts(context, sessionId) to environment
        val catalog = integrations(context)
        return mounts(context, sessionId) to CodeShellEnvironment.filtered(environment, catalog, CodeShellEnvironment.githubToken(environment, catalog))
    }

    private fun integrations(context: Context): List<ServiceIntegration> = integrations
        ?: runCatching { ServiceIntegration.catalog(context) }.getOrDefault(emptyList()).also { integrations = it }

    /**
     * A Code project's environment for [sessionId]: the runtime's defaults, Senko's managed variables, the person's, the
     * session's own, then without GitHub or SSH credentials and with the project's own HOME (CodeShellEnvironment).
     */
    internal suspend fun codeEnvironment(sessionId: String, scope: ShellScope.CodeProject): Map<String, String> {
        val merged = SandboxKernel.customEnvironment + environment(sessionId) +
            mapOf("SENKO_CHAT_SESSION_ID" to sessionId, "TZ" to SandboxKernel.posixTz(), "TERM" to "dumb")
        return CodeShellEnvironment.forProject(merged, integrations(appContext), scope.home)
    }

    /** One command in a fresh `/bin/sh` in the project root; nothing carries over to the next. */
    private suspend fun executeInProject(
        sessionId: String,
        command: String,
        timeout: Long,
        scope: ShellScope.CodeProject,
        lineCallback: ((String) -> Unit)?,
    ): CommandResult = codeLocks.getOrPut(sessionId) { Mutex() }.withLock {
        val start = System.currentTimeMillis()
        val context = appContext
        if (!SandboxKernel.isBooted) SandboxKernel.boot(context)
        SandboxKernel.runtime.refreshMounts()
        // The runtime confines the whole session (children included): it writes only the project, its HOME and its own
        // /tmp, and sees nothing of the chats' home or the folders Senko reads later (CodeShellConfinement).
        val scratch = CodeShellConfinement.scratchDirectory(context, sessionId).apply { mkdirs() }
        val result = ShellExecutor.execute(
            context, command, timeout, environment = codeEnvironment(sessionId, scope), lineCallback = lineCallback,
            sessionId = sessionId, startLine = scope.startLine, replaceEnvironment = true,
            confinement = CodeShellConfinement.confinement(scope.guestRoot, scope.home),
            extraMounts = listOf(RustDirectoryMount(scratch.canonicalPath, CodeShellConfinement.SCRATCH, readOnly = false)),
        )
        SandboxKernel.runtime.checkpoint()
        CommandResult(TerminalSanitizer.truncateIfNeeded(TerminalSanitizer.sanitize(result.output)), result.exitCode, System.currentTimeMillis() - start)
    }

    fun fileMounts(context: Context, sessionId: String?): List<RustDirectoryMount> = SandboxKernel.runtimeMounts(
        if (sessionId != null) mounts(context, sessionId)
        else sharedMounts()
    )

    /** Global mounts without any chat's private folders, for work that belongs to no chat. */
    fun sharedMounts(): Map<String, String> =
        SandboxKernel.bindMounts.filterKeys { it !in privateDirectories.map { name -> "${GuestPaths.ROOT}/$name" } }

    fun sessionDidTerminate(sessionId: String) { stopCurrentCommand(sessionId) }
    fun stopCurrentCommand(sessionId: String? = null) {
        fun retire(id: String) { sessions.remove(id)?.let { it.retired = true; it.shell.stop() } }
        if (sessionId != null) {
            // Native offload workers outlive the shell process unless they are cancelled with it.
            NativeOffloadServer.cancelSession(sessionId)
            retire(sessionId)
        } else {
            sessions.keys.toList().forEach(::retire)
            ShellExecutor.destroyCurrent()
        }
    }
    fun stopCurrentCommand() { stopCurrentCommand(null) }

    /** Stops the chat shells and terminals that mount one of [removed]; with null, all of them. */
    fun stopShellsMounting(removed: Collection<String>?) {
        if (removed == null) {
            stopCurrentCommand()
            TerminalSession.stopAll()
            return
        }
        for ((id, session) in sessions.entries.toList()) {
            if (removed.any { it in session.mounted }) stopCurrentCommand(id)
        }
        TerminalSession.stopMounting(removed)
    }
    suspend fun broadcastTimezoneChange() {
        if (!SandboxKernel.isBooted) return
        val timezone = SandboxKernel.updateTimezone()
        val values = mapOf("TZ" to timezone)
        sessions.values.forEach { it.shell.applyEnvironment(values) }
        TerminalSession.broadcastTimezone(timezone)
    }
    suspend fun broadcastProxyChange() {
        if (!SandboxKernel.isBooted) return
        val values = SandboxKernel.updateProxy(appContext)
        sessions.values.forEach { it.shell.applyEnvironment(values) }
        TerminalSession.broadcastProxy(values)
    }
}
