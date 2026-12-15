package com.usesenko.app.sandbox

import android.content.Context
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.UUID

/** One guest process owns its reader, pending command and bounded diagnostics. */
class PersistentShell(
    private val context: Context,
    private val sessionId: String,
    private val sessionBindMounts: Map<String, String>,
) {
    private class Command(val parser: ShellCommandOutput) {
        val done = CompletableDeferred<Pair<String, Int>>()
    }
    private class Owner(val process: RustRuntimeProcess) {
        val writer = process.outputStream.bufferedWriter(Charsets.UTF_8)
        val writes = Any()
        var command: Command? = null
        var stopped = false
        val first = StringBuilder()
        val last = StringBuilder()
        var count = 0L
        fun remember(text: String) {
            count += text.length
            val take = minOf(1024 - first.length, text.length)
            first.append(text.take(take))
            last.append(text.drop(take))
            if (last.length > 2048) last.delete(0, last.length - 2048)
        }
        fun diagnostic(): String {
            val skipped = count - first.length - last.length
            return first.toString().trim() + (if (skipped > 0) "\n…[$skipped bytes elided]…\n" else if (last.isNotEmpty()) "\n" else "") + last.toString().trim()
        }
    }
    private val lifecycle = Any()
    private val commands = Mutex()
    private var owner: Owner? = null
    @Volatile var lastExitCode: Int? = null
        private set
    val isAlive: Boolean get() = synchronized(lifecycle) { owner?.let { !it.stopped && it.process.isAlive } == true }
    fun debugBindMount(linuxPath: String): String? = sessionBindMounts[linuxPath]
    fun deathTail(): String = synchronized(lifecycle) { owner?.diagnostic().orEmpty() }

    suspend fun ensureStarted(): Unit = withContext(Dispatchers.IO) {
        synchronized(lifecycle) {
            if (owner?.let { !it.stopped && it.process.isAlive } == true) return@synchronized
            val process = SandboxKernel.runtime.startProcess(
                arguments = listOf("/bin/sh", "-c", "cd /root || exit; exec /bin/sh"),
                environment = SandboxKernel.customEnvironment + mapOf("SENKO_CHAT_SESSION_ID" to sessionId, "TERM" to "dumb", "PS1" to ""),
                mounts = SandboxKernel.runtimeMounts(sessionBindMounts),
                scope = { SandboxKernel.runtimeScope(sessionId) },
                renewableBudget = true,
            )
            val fresh = Owner(process)
            owner = fresh
            lastExitCode = null
            Thread({ read(fresh) }, "senko-shell-output").apply { isDaemon = true; start() }
        }
    }

    private fun read(source: Owner) {
        try {
            source.process.inputStream.reader(Charsets.UTF_8).use { input ->
                val buffer = CharArray(4096)
                while (true) {
                    val size = input.read(buffer)
                    if (size < 0) break
                    val text = String(buffer, 0, size)
                    synchronized(lifecycle) {
                        source.remember(text)
                        source.command?.let { pending ->
                            pending.parser.append(text)?.let { code ->
                                source.command = null
                                pending.done.complete(pending.parser.output() to code)
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // Closing a stopped process also closes its reader.
        } finally {
            val code = runCatching { source.process.waitFor() }.getOrDefault(-1)
            synchronized(lifecycle) {
                if (owner === source) lastExitCode = code
                source.command?.let { it.done.complete(it.parser.output(true) to -1) }
                source.command = null
            }
        }
    }

    suspend fun executeCommand(command: String, timeout: Long = 600_000L, lineCallback: ((String) -> Unit)? = null): Pair<String, Int> = commands.withLock {
        ensureStarted()
        val marker = UUID.randomUUID().toString().take(8)
        val pending = Command(ShellCommandOutput(marker, onText = { text ->
            text.replace("\r", "").split('\n').filter { it.isNotEmpty() }.forEach { lineCallback?.invoke(it) }
        }))
        val source = synchronized(lifecycle) { checkNotNull(owner) }
        val result = try { withTimeoutOrNull(timeout) {
            runInterruptible(Dispatchers.IO) {
                synchronized(lifecycle) { source.command = pending }
                synchronized(source.writes) {
                    source.writer.write(command + "\necho \"__SENKO_DONE_${marker}_EXIT_$?__\"\n")
                    source.writer.flush()
                }
            }
            pending.done.await()
        } } catch (failure: Throwable) {
            synchronized(lifecycle) { source.stopped = true; source.command = null; source.process.destroyForcibly() }
            throw failure
        }
        if (result != null) result else {
            if (timeout > 0) synchronized(lifecycle) {
                source.stopped = true
                source.command = null
                source.process.destroyForcibly()
            }
            "[Command timed out after ${timeout / 1000}s]" to 124
        }
    }

    suspend fun applyEnvironment(envVars: Map<String, String>, previousKeys: Set<String> = emptySet()): Unit = withContext(Dispatchers.IO) {
        require((envVars.keys + previousKeys).all { it.matches(Regex("[A-Za-z_][A-Za-z0-9_]*")) }) { "Invalid environment variable name" }
        val script = buildString {
            (previousKeys - envVars.keys).forEach { append("unset $it\n") }
            envVars.forEach { (name, value) -> append("export $name='${value.replace("'", "'\\''")}'\n") }
        }
        val source = synchronized(lifecycle) { owner?.takeIf { !it.stopped && it.process.isAlive } }
        if (source != null && script.isNotEmpty()) synchronized(source.writes) { source.writer.write(script); source.writer.flush() }
    }

    fun stop() {
        synchronized(lifecycle) { owner?.takeIf { !it.stopped && it.process.isAlive }?.let { it.stopped = true; it.process.destroyForcibly() } }
    }
}
