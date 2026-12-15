package com.usesenko.app.data.repository

import kotlinx.coroutines.*
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class SkillDownloadHttpTest {
    private lateinit var server: MockWebServer
    private lateinit var client: OkHttpClient
    private val pauses = mutableListOf<Long>()
    private val warnings = mutableListOf<String>()
    private val reasons = mutableListOf<String>()
    private fun http(calls: Call.Factory = client) = SkillDownloadHttp(calls, warnings::add, allows = { true }) { pauses += it }
    private fun url() = server.url("/fixture").toString()
    @Before fun start() {
        server = MockWebServer().also { it.start() }
        client = OkHttpClient.Builder().retryOnConnectionFailure(false).build()
    }
    @After fun stop() {
        client.connectionPool.evictAll()
        client.dispatcher.executorService.shutdown()
        server.shutdown()
    }

    @Test fun contentsAndBytesKeepTheirOwnHeadersAndBodyDecoding() = runBlocking {
        server.enqueue(MockResponse().setHeader("Content-Type", "text/plain; charset=utf-16le")
            .setBody(okio.Buffer().write("雪".toByteArray(Charsets.UTF_16LE))))
        assertEquals("雪", http().contents(url(), reasons::add))
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("application/vnd.github.v3+json", request.getHeader("Accept"))
        server.enqueue(MockResponse().setBody(okio.Buffer().write(byteArrayOf(0, -1, 2))))
        assertArrayEquals(byteArrayOf(0, -1, 2), http().bytes(url()))
        assertNull(server.takeRequest().getHeader("Accept"))
        assertTrue(pauses.isEmpty())
        assertTrue(reasons.isEmpty())
    }

    @Test fun aSiblingFileOrListingOverTheLimitIsRefusedOnceWithoutARetry() = runBlocking {
        val limited = SkillDownloadHttp(client, warnings::add, 32, allows = { true }) { pauses += it }
        server.enqueue(MockResponse().setBody(okio.Buffer().write(ByteArray(33))))
        assertNull(limited.bytes(url()))
        server.enqueue(MockResponse().setBody("x".repeat(33)))
        assertNull(limited.contents(url(), reasons::add))
        assertEquals(2, server.requestCount)
        assertTrue(pauses.isEmpty())
        assertEquals(1, reasons.size)
        assertTrue(reasons.single(), reasons.single().contains("larger than"))
        server.enqueue(MockResponse().setBody(okio.Buffer().write(ByteArray(32))))
        assertEquals(32, limited.bytes(url())!!.size)
    }

    @Test fun transientStatusesRetryOnceForBothResponseKinds() = runBlocking {
        for (listing in listOf(false, true)) for (status in listOf(403, 429, 500, 503, 599)) {
            server.enqueue(MockResponse().setResponseCode(status))
            server.enqueue(MockResponse().setBody("ok"))
            val before = server.requestCount
            if (listing) assertEquals("ok", http().contents(url(), reasons::add))
            else assertArrayEquals("ok".toByteArray(), http().bytes(url()))
            assertEquals(before + 2, server.requestCount)
        }
        assertEquals(List(10) { 1500L }, pauses)
        assertTrue(reasons.isEmpty())
    }

    @Test fun terminalStatusesDoNotRetry() = runBlocking {
        for (listing in listOf(false, true)) for (status in listOf(300, 400, 401, 404, 422)) {
            server.enqueue(MockResponse().setResponseCode(status))
            val before = server.requestCount
            if (listing) assertNull(http().contents(url(), reasons::add))
            else assertNull(http().bytes(url()))
            assertEquals(before + 1, server.requestCount)
        }
        assertEquals(5, reasons.size)
        assertTrue(pauses.isEmpty())
    }

    @Test fun exhaustedContentsReportLastFailureAndRateLimitHint() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(503))
        server.enqueue(MockResponse().setResponseCode(403))
        assertNull(http().contents(url(), reasons::add))
        assertEquals(listOf("GitHub contents API HTTP 403 (likely anonymous rate limit — wait an hour or sign in) for ${url()}"), reasons)
        assertEquals(listOf(1500L), pauses)
        assertEquals(2, server.requestCount)
    }

    @Test fun exhaustedBlobRetriesReturnNullWithoutAThirdAttempt() = runBlocking {
        repeat(2) { server.enqueue(MockResponse().setResponseCode(500)) }
        assertNull(http().bytes(url()))
        assertEquals(2, server.requestCount)
        assertEquals(listOf(1500L), pauses)
    }

    @Test fun successfulEmptyBodiesDoNotRetry() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(204))
        assertEquals("", http().contents(url(), reasons::add))
        server.enqueue(MockResponse().setResponseCode(204))
        assertArrayEquals(byteArrayOf(), http().bytes(url()))
        assertTrue(pauses.isEmpty())
    }

    @Test fun requestConstructionFailuresKeepTheTwoAttemptLimit() = runBlocking {
        var attempts = 0
        val calls = Call.Factory { attempts++; throw IOException("fixture") }
        assertNull(http(calls).contents(url(), reasons::add))
        assertEquals(2, attempts)
        assertEquals(listOf("GitHub contents API IOException: fixture for ${url()}"), reasons)
        assertEquals(listOf(1500L), pauses)
    }

    @Test fun transientExceptionsCanRecoverOnTheSecondAttempt() = runBlocking {
        var attempts = 0
        val calls = Call.Factory { request ->
            if (attempts++ == 0) throw IOException("fixture")
            client.newCall(request)
        }
        server.enqueue(MockResponse().setBody("ok"))
        assertEquals("ok", http(calls).contents(url(), reasons::add))
        assertEquals(2, attempts)
        assertEquals(1, server.requestCount)
        assertTrue(reasons.isEmpty())
    }

    @Test fun cancellationExceptionsAreNeverConvertedIntoRetryFailures() = runBlocking {
        var attempts = 0
        val stop = CancellationException("fixture stop")
        val calls = Call.Factory { attempts++; throw stop }
        val error = runCatching { http(calls).contents(url(), reasons::add) }.exceptionOrNull()
        assertSame(stop, error)
        assertEquals(1, attempts)
        assertTrue(pauses.isEmpty())
        assertTrue(reasons.isEmpty())
    }

    @Test fun cancellingTheBackoffPreventsTheSecondRequest() = runBlocking {
        for (listing in listOf(false, true)) {
            server.enqueue(MockResponse().setResponseCode(503))
            val paused = CompletableDeferred<Long>()
            val transport = SkillDownloadHttp(client, warnings::add, allows = { true }) { millis ->
                paused.complete(millis)
                delay(millis)
            }
            val before = server.requestCount
            val work = launch(Dispatchers.IO) {
                if (listing) transport.contents(url(), reasons::add) else transport.bytes(url())
            }
            assertEquals(1500L, withTimeout(2000) { paused.await() })
            withTimeout(500) { work.cancelAndJoin() }
            assertEquals(before + 1, server.requestCount)
        }
        assertTrue(reasons.isEmpty())
    }

    @Test fun cancellationWhileWaitingForHeadersCancelsTheCallPromptly() = runBlocking {
        server.enqueue(MockResponse().setHeadersDelay(2, TimeUnit.SECONDS).setBody("late"))
        lateinit var active: Call
        val failed = CountDownLatch(1)
        val observed = client.newBuilder().eventListener(object : EventListener() {
            override fun callFailed(call: Call, ioe: IOException) { failed.countDown() }
        }).build()
        val transport = http(Call.Factory { request -> observed.newCall(request).also { active = it } })
        val work = launch(Dispatchers.IO) { transport.contents(url(), reasons::add) }
        assertNotNull(server.takeRequest(2, TimeUnit.SECONDS))
        withTimeout(500) { work.cancelAndJoin() }
        assertTrue(active.isCanceled())
        assertTrue(failed.await(2, TimeUnit.SECONDS))
        assertEquals(1, server.requestCount)
        assertTrue(reasons.isEmpty())
    }

    @Test fun cancellationDuringBodyReadReleasesTheCallWithoutRetrying() = runBlocking {
        server.enqueue(MockResponse().setBody("delayed-body").throttleBody(1, 2, TimeUnit.SECONDS))
        val reading = CountDownLatch(1)
        val failed = CountDownLatch(1)
        val observed = client.newBuilder().eventListener(object : EventListener() {
            override fun responseBodyStart(call: Call) { reading.countDown() }
            override fun callFailed(call: Call, ioe: IOException) { failed.countDown() }
        }).build()
        val work = launch(Dispatchers.IO) { http(observed).bytes(url()) }
        assertTrue(reading.await(2, TimeUnit.SECONDS))
        withTimeout(500) { work.cancelAndJoin() }
        assertTrue(failed.await(2, TimeUnit.SECONDS))
        assertEquals(1, server.requestCount)
        assertTrue(pauses.isEmpty())
    }
}
