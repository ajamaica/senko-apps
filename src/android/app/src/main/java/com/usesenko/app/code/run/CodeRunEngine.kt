package com.usesenko.app.code.run

import android.content.Context
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.sandbox.SandboxKernel
import java.util.Base64
import java.util.concurrent.Executors
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/** The engine's Run actions the Run tab uses (tests stub it). Every call is off the main thread or never blocks. */
interface CodeRunEngine {
    /** SE_CONFIGURE and the credential provider in place (CodeCoordinator.prepareEngine). */
    suspend fun prepare(): Boolean

    /** SE_RUN_SUGGEST: data from the project's files; nothing runs. */
    suspend fun suggest(): List<CodeRunSuggestion>

    /** Which of [tools] the runtime has on its PATH folders (looked up by name; nothing runs). */
    suspend fun deviceTools(tools: Set<String>): Set<String>

    /** SE_RUN_REMOTE: the job's id; a refusal is thrown as [CodeNative.BridgeException], unchanged. */
    suspend fun startRemote(request: JsonObject): Long

    /** The job's updates, polled on its own dispatcher (timeoutMs 250: typing echoes quickly). */
    fun stream(job: Long): CodeJobStream

    /** SE_JOB_INPUT, queued; never blocks the caller. */
    fun input(job: Long, bytes: ByteArray)

    /** SE_JOB_RESIZE, queued. */
    fun resize(job: Long, columns: Int, rows: Int)

    /** The project closed: queued input and resizes finish, then the engine's own thread goes. */
    fun close() {}
}

/**
 * The app's: the open project's [session] for SE_RUN_SUGGEST and SE_RUN_REMOTE (outside the session lock, refusals
 * unchanged: [CodeSession.runAction]), the job actions on project 0, all on [io] or a queue of their own, never the main
 * thread or the Code IO worker.
 */
class CodeSessionRunEngine(
    private val session: CodeSession,
    private val context: Context,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) : CodeRunEngine {
    private val controls = Executors.newSingleThreadExecutor { Thread(it, "code-run-controls").apply { isDaemon = true } }

    /** One thread per open project, ended with it (never left behind after the project closed). */
    override fun close() { controls.shutdown() }

    override suspend fun prepare(): Boolean = com.usesenko.app.code.core.CodeCoordinator.prepareEngine(context)

    override suspend fun suggest(): List<CodeRunSuggestion> = withContext(io) {
        CodeRunSuggestion.decode(session.runAction(CodeNative.RUN_SUGGEST, "{}".toByteArray()).text())
    }

    override suspend fun deviceTools(tools: Set<String>): Set<String> = withContext(io) {
        runCatching {
            SandboxKernel.boot(context)
            SandboxKernel.runtime.withFiles { files ->
                tools.filter { tool -> PATH_FOLDERS.any { folder -> runCatching { files.stat("$folder/$tool") }.isSuccess } }.toSet()
            }
        }.getOrDefault(emptySet())
    }

    override suspend fun startRemote(request: JsonObject): Long = withContext(io) {
        val answer = kotlinx.serialization.json.Json.parseToJsonElement(
            session.runAction(CodeNative.RUN_REMOTE, request.toString().toByteArray(Charsets.UTF_8)).text()) as? JsonObject
        (answer?.get("job") as? JsonPrimitive)?.longOrNull ?: throw CodeNative.BridgeException(CodeNative.INVALID, "other", "", 0)
    }

    override fun stream(job: Long) = CodeJobStream(job, timeoutMs = 250, dispatcher = io)

    override fun input(job: Long, bytes: ByteArray) {
        val copy = bytes.copyOf()
        runCatching {
            controls.execute {
                var start = 0
                while (start < copy.size) {
                    val end = minOf(copy.size, start + MAX_INPUT_BYTES)
                    val body = buildJsonObject { put("job", job); put("data", Base64.getEncoder().encodeToString(copy.copyOfRange(start, end))) }
                    // A full queue (SE_LIMIT) or an ended job drops the bytes, as typing into a stopped command does.
                    runCatching { CodeNative.run(CodeNative.JOB_INPUT, 0, 0, body.toString().toByteArray(Charsets.UTF_8)) }
                    start = end
                }
            }
        }
    }

    override fun resize(job: Long, columns: Int, rows: Int) {
        val body = buildJsonObject { put("job", job); put("cols", columns.coerceIn(1, 500)); put("rows", rows.coerceIn(1, 300)) }
        runCatching { controls.execute { runCatching { CodeNative.run(CodeNative.JOB_RESIZE, 0, 0, body.toString().toByteArray(Charsets.UTF_8)) } } }
    }

    companion object {
        const val MAX_INPUT_BYTES = 64 shl 10
        val PATH_FOLDERS = listOf("/usr/local/sbin", "/usr/local/bin", "/usr/sbin", "/usr/bin", "/sbin", "/bin", "/opt/bin")
    }
}
