package com.usesenko.app.code.core


import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/** A job's progress report (SE_JOB_WAIT): "counting", "receiving", "resolving", "sending" (git); [total] 0 when not known. */
data class CodeJobProgress(val phase: String, val done: Long, val total: Long)

/** What a [CodeJobStream] yields. */
sealed interface CodeJobEvent {
    class Output(val bytes: ByteArray) : CodeJobEvent

    data class Progress(val progress: CodeJobProgress) : CodeJobEvent

    /** The end: [status] 0 and the action's answer, or the failure's status and `{"failure":code,...}` (JSON text). */
    data class Done(val status: Int, val result: String?) : CodeJobEvent

    /** The engine no longer knows the job (forgotten, or its project closed): nobody can tell how it ended. */
    data object Lost : CodeJobEvent
}

/** SE_JOB_WAIT and SE_JOB_CANCEL; tests pass their own. */
interface CodeJobPort {
    /** One SE_JOB_WAIT answer (JSON text); a refusal is thrown as [CodeNative.BridgeException]. */
    fun wait(job: Long, afterSeq: Long, timeoutMs: Int): String

    fun cancel(job: Long)
}

/** The engine's job actions (project 0, any thread). */
object CodeEngineJobs : CodeJobPort {
    override fun wait(job: Long, afterSeq: Long, timeoutMs: Int): String {
        val input = buildJsonObject { put("job", job); put("afterSeq", afterSeq); put("timeoutMs", timeoutMs) }
        return CodeNative.run(CodeNative.JOB_WAIT, 0, 0, input.toString().toByteArray(Charsets.UTF_8)).text()
    }

    override fun cancel(job: Long) {
        runCatching {
            CodeNative.run(CodeNative.JOB_CANCEL, 0, 0, buildJsonObject { put("job", job) }.toString().toByteArray(Charsets.UTF_8))
        }
    }
}

/**
 * One engine job (fetch, pull, push), followed by SE_JOB_WAIT on a dispatcher of its own ([Dispatchers.IO] by default,
 * reconcile §4.a.11): never the main thread, never the coordinator's `Code-native-io` worker, never under a session's
 * lock. [events] yields the job's output, each new progress report and its end, then completes; [CodeJobEvent.Lost] means
 * the outcome is unknown, so the caller reads the status again rather than calling it a success or a failure. A
 * collector that stops early (the Git tab went away, the project closed) cancels the job. Collect it once.
 * iOS twin: Code/Git/CodeJobStream.swift.
 */
class CodeJobStream(
    val job: Long,
    /** How long one SE_JOB_WAIT may wait (git jobs: at most 1000; shorter keeps a stop quick). */
    private val timeoutMs: Int = 250,
    private val port: CodeJobPort = CodeEngineJobs,
    private val dispatcher: CoroutineDispatcher = Dispatchers.IO,
) {
    val events: Flow<CodeJobEvent> = flow {
        var seq = 0L
        var last: CodeJobProgress? = null
        var ended = false
        try {
            while (true) {
                // A wait that brought nothing has no suspension point: a collector that left is seen here.
                currentCoroutineContext().ensureActive()
                val text = try {
                    port.wait(job, seq, timeoutMs)
                } catch (refused: CodeNative.BridgeException) {
                    // No room for the answer right now: the update waits in the job.
                    if (refused.status == CodeNative.LIMIT) { delay(100); continue }
                    ended = true
                    emit(CodeJobEvent.Lost)
                    return@flow
                }
                val update = runCatching { codeJson.parseToJsonElement(text) as? JsonObject }.getOrNull()
                if (update == null) {
                    ended = true
                    emit(CodeJobEvent.Lost)
                    return@flow
                }
                (update["out"] as? JsonPrimitive)?.takeIf { it.isString && it.content.isNotEmpty() }?.let { out ->
                    runCatching { java.util.Base64.getDecoder().decode(out.content) }.getOrNull()?.let { emit(CodeJobEvent.Output(it)) }
                }
                (update["seq"] as? JsonPrimitive)?.longOrNull?.let { seq = it }
                (update["progress"] as? JsonObject)?.let { report ->
                    val phase = (report["phase"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                    if (phase != null) {
                        val progress = CodeJobProgress(phase, (report["done"] as? JsonPrimitive)?.longOrNull ?: 0,
                            (report["total"] as? JsonPrimitive)?.longOrNull ?: 0)
                        if (progress != last) { last = progress; emit(CodeJobEvent.Progress(progress)) }
                    }
                }
                if ((update["state"] as? JsonPrimitive)?.content == "done") {
                    val status = (update["status"] as? JsonPrimitive)?.longOrNull?.toInt() ?: CodeNative.PANIC
                    val result = update["result"]?.takeIf { it !is JsonNull }?.toString()
                    ended = true
                    emit(CodeJobEvent.Done(status, result))
                    return@flow
                }
            }
        } finally {
            // The collector stopped before the end: the job stops too.
            if (!ended) port.cancel(job)
        }
    }.flowOn(dispatcher)

    /** Asks the job to stop (SE_JOB_CANCEL), off the caller's thread; it still ends with its own last update, usually `cancelled`. */
    fun cancel() {
        CoroutineScope(SupervisorJob() + dispatcher).launch { port.cancel(job) }
    }
}
