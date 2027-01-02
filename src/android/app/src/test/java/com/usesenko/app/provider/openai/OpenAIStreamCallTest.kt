package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import java.io.IOException
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Connection
import okhttp3.Handshake
import okhttp3.MediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody
import okhttp3.Route
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.Timeout
import okio.buffer
import org.junit.Assert.*
import org.junit.Test

class OpenAIStreamCallTest {
    private val request = Request.Builder().url("https://example.test/stream").build()

    private class Body : ResponseBody() {
        val closes = AtomicInteger()
        private val bytes = object : ForwardingSource(Buffer().writeUtf8("body")) {
            override fun close() { closes.incrementAndGet(); super.close() }
        }.buffer()
        override fun contentType(): MediaType? = null
        override fun contentLength() = 4L
        override fun source(): BufferedSource = bytes
    }

    private class FakeCall(private val request: Request, val action: (FakeCall) -> Response) : Call {
        val cancellations = AtomicInteger()
        val cancelled = CountDownLatch(1)
        private var executed = false
        override fun request() = request
        override fun execute(): Response { executed = true; return action(this) }
        override fun cancel() { cancellations.incrementAndGet(); cancelled.countDown() }
        override fun isCanceled() = cancelled.count == 0L
        override fun isExecuted() = executed
        override fun timeout() = Timeout()
        override fun clone(): Call = FakeCall(request, action)
        override fun enqueue(responseCallback: Callback) = error("Expected blocking worker")
    }

    private class PhysicalConnection : Connection {
        val closes = AtomicInteger()
        private val socket = object : Socket() { override fun close() { closes.incrementAndGet() } }
        override fun socket(): Socket = socket
        override fun handshake(): Handshake? = null
        override fun protocol(): Protocol = Protocol.HTTP_1_1
        override fun route(): Route = error("Not used")
    }

    private fun response(request: Request, body: Body) = Response.Builder().request(request)
        .protocol(Protocol.HTTP_1_1).code(200).message("OK").body(body).build()

    @Test fun `normal completion closes the response once and never cancels the call`() = runBlocking {
        val body = Body()
        lateinit var call: FakeCall
        val factory = Call.Factory { req -> FakeCall(req) { response(req, body) }.also { call = it } }
        val session = OpenAIStreamCall()
        val values = openAIStreamFlow<Int>({ session }) {
            it.execute(factory, request)
            send(1)
            send(2)
        }.toList()
        assertEquals(listOf(1, 2), values)
        session.close()
        assertEquals(0, call.cancellations.get())
        assertEquals(1, body.closes.get())
    }

    @Test fun `a reply read to its end leaves its connection for the next request`() = runBlocking {
        val server = okhttp3.mockwebserver.MockWebServer()
        repeat(2) {
            server.enqueue(okhttp3.mockwebserver.MockResponse().setChunkedBody("data: one\n\ndata: [DONE]\n\n", 8))
        }
        server.start()
        try {
            val client = okhttp3.OkHttpClient()
            repeat(2) {
                val lines = openAIStreamFlow<String> { session ->
                    val reader = session.execute(client, Request.Builder().url(server.url("/stream")).build()).body!!.charStream().buffered()
                    // As the decoder does: stop at the closing line, with the end of the body still unread.
                    while (true) {
                        val line = reader.readLine() ?: break
                        if (line == "data: [DONE]") break
                        if (line.isNotEmpty()) send(line)
                    }
                }.toList()
                assertEquals(listOf("data: one"), lines)
                // The reply's end is told first; its connection is handed back right after.
                withTimeout(5_000) { while (client.connectionPool.idleConnectionCount() != 1) delay(5) }
            }
            assertEquals(0, server.takeRequest(5, TimeUnit.SECONDS)!!.sequenceNumber)
            assertEquals("the second request should travel on the first one's connection", 1, server.takeRequest(5, TimeUnit.SECONDS)!!.sequenceNumber)
        } finally {
            server.shutdown()
        }
    }

    @Test fun `decoder failure propagates and still closes resources`() = runBlocking {
        val body = Body()
        val expected = IllegalStateException("decoder failed")
        lateinit var call: FakeCall
        val factory = Call.Factory { req -> FakeCall(req) { response(req, body) }.also { call = it } }
        val error = runCatching {
            openAIStreamFlow<Int> { it.execute(factory, request); throw expected }.toList()
        }.exceptionOrNull()
        assertEquals(expected.javaClass, error?.javaClass)
        assertEquals(expected.message, error?.message)
        assertEquals(1, call.cancellations.get())
        assertEquals(1, body.closes.get())
    }

    @Test fun `network failures retain type and message when no deadline expired`() = runBlocking {
        val expected = IOException("connection failed")
        val factory = Call.Factory { req -> FakeCall(req) { throw expected } }
        val error = runCatching { openAIStreamFlow<Int> { it.execute(factory, request) }.toList() }.exceptionOrNull()
        assertEquals(expected.javaClass, error?.javaClass)
        assertEquals(expected.message, error?.message)
    }

    @Test fun `worker cancellation exception closes the flow instead of leaving it open`() = runBlocking {
        val expected = CancellationException("token cancelled")
        val error = runCatching {
            withTimeout(1_000) { openAIStreamFlow<Int> { throw expected }.toList() }
        }.exceptionOrNull()
        assertEquals(expected.javaClass, error?.javaClass)
        assertEquals(expected.message, error?.message)
    }

    @Test fun `late response after cancellation is closed without reaching decoder`() = runBlocking {
        val entered = CountDownLatch(1)
        val body = Body()
        lateinit var call: FakeCall
        val factory = Call.Factory { req ->
            FakeCall(req) {
                entered.countDown()
                check(it.cancelled.await(2, TimeUnit.SECONDS))
                response(req, body)
            }.also { call = it }
        }
        val decoded = AtomicInteger()
        val collector = launch {
            openAIStreamFlow<Int> {
                it.execute(factory, request)
                decoded.incrementAndGet()
            }.collect()
        }
        assertTrue(withContext(Dispatchers.IO) { entered.await(2, TimeUnit.SECONDS) })
        withTimeout(1_000) { collector.cancelAndJoin() }
        assertEquals(0, decoded.get())
        assertEquals(1, body.closes.get())
        assertEquals(1, call.cancellations.get())
    }

    @Test fun `call returned by factory after cancellation is cancelled before execution`() = runBlocking {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        lateinit var call: FakeCall
        val factory = Call.Factory { req ->
            entered.countDown()
            check(release.await(2, TimeUnit.SECONDS))
            FakeCall(req) { error("Must not execute") }.also { call = it }
        }
        val collector = launch { openAIStreamFlow<Int> { it.execute(factory, request) }.collect() }
        assertTrue(withContext(Dispatchers.IO) { entered.await(2, TimeUnit.SECONDS) })
        collector.cancel()
        release.countDown()
        withTimeout(1_000) { collector.join() }
        assertFalse(call.isExecuted())
        assertEquals(1, call.cancellations.get())
    }

    @Test fun `header deadline stops before a long response body`() = runBlocking {
        val clock = AtomicLong()
        val body = Body()
        lateinit var call: FakeCall
        val factory = Call.Factory { req -> FakeCall(req) { response(req, body) }.also { call = it } }
        openAIStreamFlow<Int>({ OpenAIStreamCall(1000, 2000, 1, clock::get) }) {
            it.execute(factory, request)
            clock.set(1_000_000_000_000)
            delay(20)
            assertFalse(call.isCanceled())
            send(1)
        }.toList()
        assertEquals(1, body.closes.get())
    }

    @Test fun `watchdog runs despite a blocking execute and translates upload deadline failure`() = runBlocking {
        checkTimeout(uploaded = false, releaseConnection = false)
    }

    @Test fun `header timeout evicts only the currently acquired connection`() = runBlocking {
        checkTimeout(uploaded = true, releaseConnection = false)
    }

    @Test fun `released connection is not evicted by a later timeout`() = runBlocking {
        checkTimeout(uploaded = true, releaseConnection = true)
    }

    private suspend fun checkTimeout(uploaded: Boolean, releaseConnection: Boolean) {
        val clock = AtomicLong()
        val old = PhysicalConnection()
        val current = PhysicalConnection()
        val logs = mutableListOf<String>()
        lateinit var call: FakeCall
        val factory = Call.Factory { req ->
            FakeCall(req) {
                val session = req.tag(OpenAIStreamCall::class.java)!!
                session.connected(old)
                session.released(old)
                session.connected(current)
                if (releaseConnection) session.released(current)
                if (uploaded) session.uploadFinished()
                clock.set(2_000_000_000)
                check(it.cancelled.await(2, TimeUnit.SECONDS)) { "Watchdog was blocked by execute()" }
                throw IOException("cancelled by watchdog")
            }.also { call = it }
        }
        val error = runCatching {
            openAIStreamFlow<Int>({ OpenAIStreamCall(1000, 2000, 1, clock::get, logs::add) }) {
                it.execute(factory, request)
            }.toList()
        }.exceptionOrNull()
        assertTrue("Unexpected failure $error", error is LLMError.TransientError)
        assertTrue(error!!.message.orEmpty().contains("2s TTFB"))
        assertTrue(call.isCanceled())
        assertEquals(0, old.closes.get())
        assertEquals(if (releaseConnection) 0 else 1, current.closes.get())
        assertTrue(logs.single().contains(if (uploaded) "ttfb phase" else "upload phase"))
    }
}
