package com.usesenko.app.code.run

import android.content.Context
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.senko.CodeShellEnvironment
import com.usesenko.app.data.ServiceIntegration
import com.usesenko.app.sandbox.RustRuntimeProcess
import com.usesenko.app.sandbox.SandboxKernel
import java.util.concurrent.Executors
import kotlin.concurrent.thread

/** A run started on this device, on its own terminal. Writes and resizes never block the caller. */
interface CodeLocalRun {
    val isAlive: Boolean
    fun write(bytes: ByteArray)
    fun resize(columns: Int, rows: Int)
    /** Ctrl-C on the terminal: the runtime's line discipline sends SIGINT to the command's foreground group. */
    fun interrupt()
    /** Ends it outright (the runtime's cancel; it exits with 130). */
    fun kill()
}

/** What a run on this device needs: the folder as the runtime sees it, the private HOME, the run's id (its scratch folder), the command, the terminal's first size and the environment. */
data class CodeLocalRunRequest(
    val runId: String,
    val guestRoot: String,
    val home: String,
    val command: String,
    val columns: Int,
    val rows: Int,
    val environment: Map<String, String>,
) {
    override fun toString(): String = "CodeLocalRunRequest($runId)"
}

/** Starts runs on this device for the Run tab. Tests stub it. */
interface CodeLocalRunning {
    /** [output] and [onExit] come on the run's own reader thread, in order: every output chunk, then the exit once. */
    suspend fun start(request: CodeLocalRunRequest, output: (ByteArray) -> Unit, onExit: (Int) -> Unit): CodeLocalRun
}

/**
 * The Run tab's runs on this device: the Code containment contract, as the project's shell has it. The runtime session is
 * confined to the project root, the project's private empty HOME and a scratch folder at `/tmp` of its own
 * (CodeShellConfinement; `.git/config`, hooks, info and objects/info read-only), gets the environment allowlist only
 * ([environment]: the Code shell's chain over the person's variables, with every GitHub credential and the SSH agent gone,
 * `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_TERMINAL_PROMPT=0`), no native host tools and network
 * `external` ([SandboxKernel.startCodeRun]). Never the person's Terminal. iOS twin: Code/Run/CodeLocalRunner.swift.
 */
class CodeLocalRunner(private val context: Context) : CodeLocalRunning {
    override suspend fun start(request: CodeLocalRunRequest, output: (ByteArray) -> Unit, onExit: (Int) -> Unit): CodeLocalRun {
        val process = SandboxKernel.startCodeRun(context, request.runId, request.guestRoot, request.home, request.command,
            request.environment, request.columns, request.rows)
        return ProcessRun(process, output, onExit)
    }

    /** One process: a reader thread hands its terminal's bytes to [output], then its exit to [onExit]; writes go through a queue of their own. */
    private class ProcessRun(private val process: RustRuntimeProcess, output: (ByteArray) -> Unit, onExit: (Int) -> Unit) : CodeLocalRun {
        private val writer = Executors.newSingleThreadExecutor { Thread(it, "code-run-input").apply { isDaemon = true } }

        init {
            thread(name = "code-run-output", isDaemon = true) {
                try {
                    process.inputStream.use { input ->
                        val buffer = ByteArray(8192)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            if (count > 0) output(buffer.copyOf(count))
                        }
                    }
                } catch (_: java.io.IOException) {
                    // The process ended or was cancelled: its exit follows.
                }
                val status = runCatching { process.waitFor() }.getOrDefault(125)
                writer.shutdownNow()
                onExit(status)
            }
        }

        override val isAlive: Boolean get() = process.isAlive

        override fun write(bytes: ByteArray) {
            if (bytes.isEmpty()) return
            val copy = bytes.copyOf()
            runCatching {
                writer.execute {
                    runCatching { process.outputStream.write(copy); process.outputStream.flush() }
                }
            }
        }

        override fun resize(columns: Int, rows: Int) {
            runCatching { writer.execute { runCatching { process.resize(columns.coerceIn(1, 500), rows.coerceIn(1, 300)) } } }
        }

        override fun interrupt() = write(byteArrayOf(3))

        override fun kill() { process.destroyForcibly() }
    }

    companion object {
        /** The run's id for [project]: its scratch folder (CodeShellConfinement.scratchDirectory), one per project, apart from every chat's. */
        fun runId(project: CodeProjectId): String = "code-run-" + project.raw.lowercase()

        /**
         * The environment a run gets from [variables] (the runtime's own variables and the person's): the Code shell's
         * chain (CodeShellEnvironment.forProject: no GitHub credential by name or by value, no SSH agent, the private
         * [home], no global or system git config), no prompt for credentials, then only the allowlisted names (the
         * runtime applies the allowlist again). Senko's managed variables are never added.
         */
        fun environment(variables: Map<String, String>, integrations: List<ServiceIntegration>, home: String): Map<String, String> =
            CodeShellEnvironment.allowed(CodeShellEnvironment.forProject(variables, integrations, home) + ("GIT_TERMINAL_PROMPT" to "0"))
    }
}
