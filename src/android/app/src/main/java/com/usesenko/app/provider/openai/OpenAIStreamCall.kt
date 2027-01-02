package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.logging.AppLogger
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.ProducerScope
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import okhttp3.Call
import okhttp3.Connection
import okhttp3.Request
import okhttp3.Response

/** Only connection/upload and header wait have deadlines; response bodies remain unbounded. */
internal class OpenAIHeaderDeadline(
    private val started: Long,
    private val uploadMs: Long,
    private val headersMs: Long,
) {
    enum class Phase(val label: String) { UPLOAD("upload"), HEADERS("ttfb") }
    private var uploaded: Long? = null
    private var stopped = false
    private var timedOut: Phase? = null

    @Synchronized fun uploadFinished(now: Long) { if (!stopped) uploaded = now }
    @Synchronized fun finish() { stopped = true }
    @Synchronized fun waiting(): Boolean = !stopped
    @Synchronized fun timeout(): Phase? = timedOut

    @Synchronized fun poll(now: Long): Phase? {
        if (stopped) return null
        val start = uploaded ?: started
        val budget = if (uploaded == null) uploadMs else headersMs
        if ((now - start) / 1_000_000L < budget) return null
        val phase = if (uploaded == null) Phase.UPLOAD else Phase.HEADERS
        timedOut = phase
        stopped = true
        return phase
    }
}

/** Owns one call and its response, including resources delivered after cancellation. */
internal class OpenAIStreamCall(
    private val uploadMs: Long = 120_000,
    private val headersMs: Long = 120_000,
    private val pollMs: Long = 250,
    private val now: () -> Long = System::nanoTime,
    private val warn: (String) -> Unit = { AppLogger.warning("OpenAIProvider", it) },
) {
    private val lock = Any()
    private var closed = false
    private var call: Call? = null
    private var response: Response? = null
    private var connection: Connection? = null
    private var deadline: OpenAIHeaderDeadline? = null

    fun uploadFinished() = synchronized(lock) { deadline?.uploadFinished(now()); Unit }
    fun connected(value: Connection) = synchronized(lock) { if (!closed) connection = value }
    fun released(value: Connection) = synchronized(lock) { if (connection === value) connection = null }

    suspend fun execute(factory: Call.Factory, request: Request): Response = coroutineScope {
        val next = factory.newCall(request.newBuilder().tag(OpenAIStreamCall::class.java, this@OpenAIStreamCall).build())
        val timing = OpenAIHeaderDeadline(now(), uploadMs, headersMs)
        val rejected = synchronized(lock) {
            if (closed) true else {
                check(call == null) { "A stream session owns only one call" }
                call = next
                deadline = timing
                false
            }
        }
        if (rejected) {
            next.cancel()
            throw CancellationException("Stream closed")
        }
        ensureActive()
        // This dispatcher must be independent of the blocking execute/read worker.
        val watchdog = launch(Dispatchers.Default) {
            while (timing.waiting()) {
                val phase = timing.poll(now())
                if (phase != null) {
                    val seconds = (if (phase == OpenAIHeaderDeadline.Phase.UPLOAD) uploadMs else headersMs) / 1000
                    warn("[T-android-ttfb-upload-split] no response headers (${phase.label} phase, ${seconds}s) — cancelling call + evicting connection (stale pooled connection?)")
                    val expiredConnection = synchronized(lock) { connection }
                    next.cancel()
                    // Evict only the connection captured for this call, never the pool.
                    runCatching { expiredConnection?.socket()?.close() }
                    break
                }
                delay(pollMs)
            }
        }
        try {
            val received = next.execute()
            val alreadyClosed = synchronized(lock) {
                if (closed) true else { response = received; false }
            }
            if (alreadyClosed) {
                received.close()
                throw CancellationException("Stream closed")
            }
            received
        } catch (error: IOException) {
            if (timing.timeout() != null) {
                throw LLMError.TransientError("no response from server (${headersMs / 1000}s TTFB) — check network/proxy")
            }
            throw error
        } finally {
            timing.finish()
            watchdog.cancel()
        }
    }

    /**
     * Ends a call whose reply was read to its end: the response is handed back to be closed without cancelling the
     * call, so its connection goes back to the pool for the next request. A later [close] does nothing.
     */
    fun release(): Response? = synchronized(lock) {
        if (closed) return null
        closed = true
        deadline?.finish()
        response.also {
            call = null
            response = null
            connection = null
        }
    }

    fun close() {
        val resources = synchronized(lock) {
            if (closed) return
            closed = true
            deadline?.finish()
            (call to response).also {
                call = null
                response = null
                connection = null
            }
        }
        // Cancel first to unblock execute/readLine before closing a response source.
        runCatching { resources.first?.cancel() }
        runCatching { resources.second?.close() }
    }
}

/** Keep cancellation cleanup independent of the blocking HTTP/SSE worker. */
internal fun <T> openAIStreamFlow(
    sessionFactory: () -> OpenAIStreamCall = { OpenAIStreamCall() },
    produce: suspend ProducerScope<T>.(OpenAIStreamCall) -> Unit,
): Flow<T> = callbackFlow {
    val session = sessionFactory()
    val worker = launch(Dispatchers.IO) {
        try {
            produce(session)
            // The reply is complete: tell the collector first, then let the connection go back to the pool. Closing
            // the collector's side cancels the call (awaitClose below), which would throw the connection away.
            val finished = session.release()
            channel.close()
            runCatching { finished?.close() }
        } catch (error: Throwable) {
            channel.close(error)
        } finally {
            session.close()
        }
    }
    awaitClose {
        session.close()
        worker.cancel()
    }
}
