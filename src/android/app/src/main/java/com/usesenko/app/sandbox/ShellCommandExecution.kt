package com.usesenko.app.sandbox

import android.content.Context
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext

/** Coroutine entry for the owned one-shot Rust process execution path. */
object ShellExecutor {
    data class ShellResult(val output: String, val exitCode: Int, val durationMs: Long)

    private val processes = ConcurrentHashMap.newKeySet<Process>()

    val currentProcess: Process? get() = processes.firstOrNull()

    suspend fun execute(
        context: Context,
        command: String,
        timeout: Long = 600_000L,
        environment: Map<String, String> = emptyMap(),
        lineCallback: ((String) -> Unit)? = null,
        bindMounts: Map<String, String>? = null,
        sessionId: String? = null,
        backgroundCheck: Boolean = false,
        /** The command's first line: the chat's `cd /root || exit;` unless a scope says otherwise (ShellScope.CodeProject). */
        startLine: String = ShellScope.CHAT_START_LINE,
        /** True: [environment] is the process's whole environment (a Code shell's, already filtered), not added to the runtime's defaults. */
        replaceEnvironment: Boolean = false,
        /** A Code project's shell: the runtime confines it, with [extraMounts] (its private /tmp) added to the session's. */
        confinement: RustConfinement? = null,
        extraMounts: List<RustDirectoryMount> = emptyList(),
    ): ShellResult {
        return withContext(Dispatchers.IO) {
        SandboxKernel.boot(context)
        val started = System.currentTimeMillis()
        val process = SandboxKernel.runtime.startProcess(
            arguments = listOf("/bin/sh", "-c", "$startLine\n$command"),
            environment = if (replaceEnvironment) environment else SandboxKernel.customEnvironment + environment,
            mounts = (bindMounts?.let(SandboxKernel::runtimeMounts) ?: ExecutionCoordinator.fileMounts(context, sessionId)) + extraMounts,
            scope = { SandboxKernel.runtimeScope(sessionId, backgroundCheck) },
            confinement = confinement,
        )
        processes.add(process)
        val line = StringBuilder()
        var emitted = 0
        try {
            val result = runInterruptible {
                OneShotProcess.run(process, timeout, killTree = { it.destroyForcibly() }, onChunk = { chars, count ->
                    if (lineCallback != null) for (index in 0 until count) {
                        if (emitted >= 1_000_000) break
                        val character = chars[index]
                        emitted++
                        if (character == '\n' || line.length >= 16384) {
                            runCatching { lineCallback(line.toString()) }; line.clear()
                        }
                        if (character != '\r' && character != '\n') line.append(character)
                    }
                })
            }
            if (line.isNotEmpty()) runCatching { lineCallback?.invoke(line.toString()) }
            val suffix = if (result.timedOut) "\n[Command timed out after ${timeout / 1000}s]" else ""
            ShellResult(result.output.trimEnd() + suffix, result.exitCode, System.currentTimeMillis() - started)
        } finally {
            processes.remove(process)
            if (process.isAlive) process.destroyForcibly()
        }
        }
    }

    fun destroyCurrent() { processes.toList().forEach { it.destroyForcibly() } }
}
