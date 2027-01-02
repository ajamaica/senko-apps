package com.usesenko.app.sandbox

import android.content.Context
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import java.lang.ref.WeakReference
import java.util.concurrent.CopyOnWriteArrayList

/**
 * The folder the next Terminal screen's shell starts in: Code's Open Terminal names its project's folder on the link,
 * and the screen that opens takes it (once). Kept beside the route rather than in it, so the route stays as it is.
 */
object TerminalStartFolder {
    @Volatile var pending: String? = null
    fun take(): String? = pending.also { pending = null }
}

/** Where a terminal's output goes: the first [count] bytes of [bytes], which are the caller's again once this returns. */
fun interface TerminalOutput {
    fun write(bytes: ByteArray, count: Int)
}

/** A restartable terminal. A generation owns all of its asynchronous I/O. */
class TerminalSession(private val context: Context) {
    enum class State { IDLE, BOOTING, RUNNING, STOPPED }
    private val status = MutableStateFlow(State.IDLE)
    private val clears = MutableStateFlow(0)
    val state: StateFlow<State> = status.asStateFlow()
    /**
     * Takes the program's output, on the thread that reads it: the terminal's screen is written there, and the program
     * waits while it is. Output with no one to take it is dropped.
     */
    @Volatile var output: TerminalOutput? = null
    val clearVersion: StateFlow<Int> = clears.asStateFlow()
    val isRunning: Boolean get() = status.value == State.RUNNING
    private val lifecycle = Any()
    private class Owner {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        var process: RustRuntimeProcess? = null
        val input = kotlinx.coroutines.channels.Channel<ByteArray>(kotlinx.coroutines.channels.Channel.UNLIMITED)
        /** The guest paths this terminal's process has mounted. */
        @Volatile var mounted: Set<String> = emptySet()
    }
    private var owner: Owner? = null
    private var columns = DEFAULT_COLS
    private var rows = DEFAULT_ROWS
    init { terminals.add(WeakReference(this)) }

    /**
     * [directory] (a Code project's folder in the environment, SandboxKernel.codeRunRoot) is where the shell starts;
     * anything else, or a folder that is gone, starts where every terminal does.
     */
    fun start(sessionId: String? = null, initialCols: Int = DEFAULT_COLS, initialRows: Int = DEFAULT_ROWS, directory: String? = null) {
        synchronized(lifecycle) {
            if (owner != null) return
            columns = initialCols.coerceIn(1, 65535); rows = initialRows.coerceIn(1, 65535)
            val fresh = Owner()
            owner = fresh
            status.value = State.BOOTING
            fresh.scope.launch {
                try {
                    SandboxKernel.boot(context)
                    val configuration = sessionId?.let { ExecutionCoordinator.oneShotContext(context, it) }
                    // A Code project's conversation: oneShotContext already left out the GitHub and SSH credentials, so
                    // the person's variables aren't added again on top.
                    val ownsShell = sessionId != null && ExecutionCoordinator.ownsShell(sessionId)
                    val variables = if (ownsShell) emptyMap() else ExecutionCoordinator.envVarRepository?.allAsDict().orEmpty()
                    val environment = GuestEnvironment.compose(SandboxKernel.customEnvironment + configuration?.second.orEmpty(), variables) + mapOf(
                        "LANG" to "C.UTF-8", "LC_ALL" to "C.UTF-8", "TZ" to SandboxKernel.posixTz(), "TERM" to "xterm-256color", "PS1" to "\\w # ",
                    )
                    // A resize that arrived while booting decides the size the process starts with.
                    val (startColumns, startRows) = synchronized(lifecycle) {
                        if (owner !== fresh) return@launch
                        columns to rows
                    }
                    val bindings = configuration?.first ?: ExecutionCoordinator.sharedMounts()
                    fresh.mounted = bindings.keys.toSet()
                    val home = if (sessionId == null) "/root" else GuestPaths.ROOT
                    // The project's folder is an argument, never part of the script.
                    val project = directory?.takeIf { sessionId == null && SandboxKernel.codeRunRoot(it) }
                    val arguments = if (project == null) listOf("/bin/sh", "-c", "cd $home || exit; exec /bin/sh -l -i")
                        else listOf("/bin/sh", "-c", "cd -- \"\$0\" 2>/dev/null || cd $home || exit; exec /bin/sh -l -i", project)
                    val process = SandboxKernel.runtime.startProcess(
                            arguments = arguments,
                            environment = environment,
                            mounts = SandboxKernel.runtimeMounts(bindings),
                            scope = { SandboxKernel.runtimeScope(sessionId) },
                            columns = startColumns, rows = startRows, renewableBudget = true,
                        )
                    synchronized(lifecycle) {
                        if (owner !== fresh) { process.destroyForcibly(); return@launch }
                        fresh.process = process
                        status.value = State.RUNNING
                    }
                    fresh.scope.launch {
                        try {
                            for (chunk in fresh.input) {
                                // A line is about to run: it must see the files as they are now. The editor, Files and
                                // the other apps change the shared folders from outside the runtime, and a shell that
                                // has stayed open since would otherwise be refused them (a replaced file is "stale", a
                                // new one is missing).
                                if (chunk.any { it == '\r'.code.toByte() || it == '\n'.code.toByte() }) SandboxKernel.importHostChanges()
                                process.outputStream.write(chunk); process.outputStream.flush()
                            }
                        }
                        catch (_: java.io.IOException) { /* The reader reports process termination. */ }
                    }
                    process.inputStream.use { input ->
                        val buffer = ByteArray(OUTPUT_CHUNK)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output?.write(buffer, count)
                        }
                    }
                    val exit = process.waitFor()
                    if (synchronized(lifecycle) { owner === fresh }) say("\r\n[Process exited: $exit]\r\n")
                } catch (cancelled: CancellationException) { throw cancelled
                } catch (failure: Exception) {
                    if (synchronized(lifecycle) { owner === fresh }) say("Error: ${failure.message}\r\n")
                } finally {
                    synchronized(lifecycle) {
                        if (owner === fresh) {
                            owner = null
                            status.value = State.STOPPED
                            fresh.process?.takeIf { it.isAlive }?.destroyForcibly()
                        }
                    }
                    fresh.input.close()
                    fresh.scope.cancel()
                }
            }
        }
    }

    /** A line of the session's own on the terminal. */
    private fun say(text: String) {
        val bytes = text.toByteArray()
        output?.write(bytes, bytes.size)
    }

    fun sendRawBytes(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        synchronized(lifecycle) {
            owner?.takeIf { it.process != null }?.input?.trySend(bytes.copyOf())
        }
    }
    fun sendText(text: String) { sendRawBytes(text.replace("\r\n", "\n").replace("\n", "\r").toByteArray(Charsets.UTF_8)) }
    fun setWindowSize(newCols: Int, newRows: Int) {
        if (newCols <= 0 || newRows <= 0) return
        synchronized(lifecycle) {
            columns = newCols.coerceAtMost(65535); rows = newRows.coerceAtMost(65535)
            owner?.process?.let { runCatching { it.resize(columns, rows) } }
        }
    }
    fun stop() {
        synchronized(lifecycle) {
            val previous = owner
            owner = null
            status.value = State.STOPPED
            previous?.process?.destroyForcibly()
            previous?.input?.close()
            previous?.scope?.cancel()
        }
    }
    private fun mounts(paths: Collection<String>): Boolean =
        synchronized(lifecycle) { owner?.mounted.orEmpty().let { mounted -> paths.any { it in mounted } } }
    fun clearOutput() { clears.value += 1 }

    companion object {
        const val DEFAULT_COLS = 80
        const val DEFAULT_ROWS = 24
        /** What one read of the program's output holds: it is parsed while it is still in the processor's cache. */
        private const val OUTPUT_CHUNK = 1 shl 16
        private val terminals = CopyOnWriteArrayList<WeakReference<TerminalSession>>()
        private fun each(body: (TerminalSession) -> Unit) {
            terminals.forEach { reference -> reference.get()?.let(body) ?: terminals.remove(reference) }
        }
        fun stopAll() { each { it.stop() } }
        /** Stops the terminals whose process mounts one of [removed]. */
        fun stopMounting(removed: Collection<String>) {
            each { terminal -> if (terminal.mounts(removed)) terminal.stop() }
        }
        fun broadcastTimezone(tz: String) { broadcastProxy(mapOf("TZ" to tz)) }
        fun broadcastProxy(env: Map<String, String>) {
            val script = env.entries.joinToString("") { (key, value) -> "export $key='${value.replace("'", "'\\''")}'\n" }
            each { it.sendText(script) }
        }
    }
}
