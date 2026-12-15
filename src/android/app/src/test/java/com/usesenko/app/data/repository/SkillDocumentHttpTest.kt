package com.usesenko.app.data.repository

import kotlinx.coroutines.*
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class SkillDocumentHttpTest {
    private lateinit var server: MockWebServer
    private lateinit var client: OkHttpClient
    private val warnings = mutableListOf<String>()
    private fun http(calls: Call.Factory = client) = SkillDownloadHttp(calls, warnings::add, allows = { true }) { error("document must not retry") }
    private fun url() = server.url("/SKILL.md").toString()
    @Before fun start() {
        server = MockWebServer().also { it.start() }
        client = OkHttpClient.Builder().retryOnConnectionFailure(false).followRedirects(false).build()
    }
    @After fun stop() {
        client.connectionPool.evictAll(); client.dispatcher.executorService.shutdown(); server.shutdown()
    }

    @Test fun documentUsesGetWithoutContentsApiHeadersAndDecodesTheDeclaredCharset() = runBlocking {
        server.enqueue(MockResponse().setHeader("Content-Type", "text/plain; charset=utf-16le")
            .setBody(Buffer().write("雪".toByteArray(Charsets.UTF_16LE))))
        assertEquals("雪", http().document(url()))
        val request = server.takeRequest(); assertEquals("GET", request.method); assertNull(request.getHeader("Accept"))
        assertTrue(warnings.isEmpty())
    }

    @Test fun emptySuccessfulDocumentRemainsAnEmptyString() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(204))
        assertEquals("", http().document(url())); assertEquals(1, server.requestCount)
    }

    @Test fun allNonSuccessfulStatusesReturnNullWithoutApplicationRetries() = runBlocking {
        for (status in listOf(300, 400, 403, 404, 429, 500, 503)) {
            server.enqueue(MockResponse().setResponseCode(status).setBody("error page"))
            val before = server.requestCount
            assertNull(http().document(url())); assertEquals(before + 1, server.requestCount)
        }
        assertTrue(warnings.isEmpty())
    }

    @Test fun factoryIoFailureReturnsNullAndRetainsTheWarningMessage() = runBlocking {
        var attempts = 0
        assertNull(http(Call.Factory { attempts++; throw IOException("fixture") }).document(url()))
        assertEquals(1, attempts); assertEquals(listOf("httpGetString failed ${url()}: fixture"), warnings)
    }

    private fun limited(limit: Int) = SkillDownloadHttp(client, warnings::add, limit, allows = { true }) { error("document must not retry") }

    @Test fun aFileIsLimitedLikeAPickedFileAndADocumentAndAListingToFarLess() {
        val defaults = SkillDownloadHttp(client)
        assertEquals(20 * 1024 * 1024, defaults.limit)
        assertEquals(SkillArchiveReader.ARCHIVE_LIMIT, defaults.limit)
        // A skill's document is text a model reads; a listing names at most a thousand files.
        assertEquals(1024 * 1024, defaults.documentLimit)
        assertEquals(4 * 1024 * 1024, defaults.listingLimit)
        // A smaller file limit bounds the other two as well.
        assertEquals(64, limited(64).documentLimit); assertEquals(64, limited(64).listingLimit)
    }

    @Test fun aRefusalNamesTheLimitThatWasPassed() = runBlocking {
        server.enqueue(MockResponse().setBody("x".repeat(65)))
        val refused = runCatching { limited(64).document(url()) }.exceptionOrNull() as SkillDownloadTooLarge
        assertEquals(64, refused.limitBytes)
    }

    @Test fun aCompressedDocumentIsMeasuredAsItUnpacksNotAsItTravels() = runBlocking {
        // A megabyte of one letter travels as about a kilobyte: only its unpacked size passes the limit.
        val packed = okio.Buffer().also { buffer ->
            java.util.zip.GZIPOutputStream(buffer.outputStream()).use { it.write(ByteArray(1024 * 1024) { 'x'.code.toByte() }) }
        }
        assertTrue(packed.size < 8 * 1024)
        server.enqueue(MockResponse().setHeader("Content-Encoding", "gzip").setBody(packed))
        val refused = runCatching { limited(64 * 1024).document(url()) }.exceptionOrNull()
        assertTrue("$refused", refused is SkillDownloadTooLarge)
        assertEquals("gzip", server.takeRequest().getHeader("Accept-Encoding"))
    }

    @Test fun aDocumentAtTheLimitIsAcceptedAndOneByteMoreIsRefused() = runBlocking {
        server.enqueue(MockResponse().setBody("x".repeat(64)))
        assertEquals("x".repeat(64), limited(64).document(url()))
        server.enqueue(MockResponse().setBody("x".repeat(65)))
        val refused = runCatching { limited(64).document(url()) }.exceptionOrNull()
        assertTrue("$refused", refused is SkillDownloadTooLarge)
        assertEquals("no retry", 2, server.requestCount)
        assertTrue("a refusal is not a network warning", warnings.isEmpty())
    }

    @Test fun aDocumentThatDoesNotDeclareItsLengthIsCutOffWhenItPassesTheLimit() = runBlocking {
        // 256 KiB in chunks, sent at 4 KiB every 100 ms: reading all of it would take more than six seconds.
        server.enqueue(MockResponse().setChunkedBody("x".repeat(256 * 1024), 1024).throttleBody(4096, 100, TimeUnit.MILLISECONDS))
        val started = System.nanoTime()
        val refused = withTimeout(3_000) { runCatching { limited(8 * 1024).document(url()) }.exceptionOrNull() }
        assertTrue("$refused", refused is SkillDownloadTooLarge)
        assertTrue("the download stopped at the limit", System.nanoTime() - started < 3_000_000_000L)
    }

    @Test fun malformedRequestUrlsNeverCreateACall() = runBlocking {
        var calls = 0
        assertNull(http(Call.Factory { calls++; error("unexpected") }).document("not a url"))
        assertEquals(0, calls); assertEquals(1, warnings.size); assertTrue(warnings.single().startsWith("httpGetString failed not a url:"))
    }

    @Test fun cancellationExceptionsEscapeWithoutWarnings() = runBlocking {
        val stop = CancellationException("stop")
        assertSame(stop, runCatching { http(Call.Factory { throw stop }).document(url()) }.exceptionOrNull())
        assertTrue(warnings.isEmpty())
    }

    @Test fun successfulAndErrorResponsesReleaseTheirCalls() = runBlocking {
        val ended = CountDownLatch(2)
        val observed = client.newBuilder().eventListener(object : EventListener() {
            override fun callEnd(call: Call) { ended.countDown() }
        }).build()
        server.enqueue(MockResponse().setBody("body")); server.enqueue(MockResponse().setResponseCode(500).setBody("error"))
        assertEquals("body", http(observed).document(url())); assertNull(http(observed).document(url()))
        assertTrue(ended.await(2, TimeUnit.SECONDS))
    }

    @Test fun cancellingDocumentHeadersStopsTheUnderlyingCallPromptly() = runBlocking {
        server.enqueue(MockResponse().setHeadersDelay(2, TimeUnit.SECONDS).setBody("late"))
        lateinit var active: Call
        val failed = CountDownLatch(1)
        val observed = client.newBuilder().eventListener(object : EventListener() {
            override fun callFailed(call: Call, ioe: IOException) { failed.countDown() }
        }).build()
        val transport = http(Call.Factory { request -> observed.newCall(request).also { active = it } })
        val work = launch(Dispatchers.IO) { transport.document(url()) }
        assertNotNull(server.takeRequest(2, TimeUnit.SECONDS))
        withTimeout(500) { work.cancelAndJoin() }
        assertTrue(active.isCanceled()); assertTrue(failed.await(2, TimeUnit.SECONDS))
        assertEquals(1, server.requestCount); assertTrue(warnings.isEmpty())
    }

    @Test fun cancellingDocumentBodyStopsTheReadPromptly() = runBlocking {
        server.enqueue(MockResponse().setBody("ab").throttleBody(1, 2, TimeUnit.SECONDS))
        val reading = CountDownLatch(1); val failed = CountDownLatch(1)
        val observed = client.newBuilder().eventListener(object : EventListener() {
            override fun responseBodyStart(call: Call) { reading.countDown() }
            override fun callFailed(call: Call, ioe: IOException) { failed.countDown() }
        }).build()
        val work = launch(Dispatchers.IO) { http(observed).document(url()) }
        assertTrue(reading.await(2, TimeUnit.SECONDS))
        withTimeout(500) { work.cancelAndJoin() }
        assertTrue(failed.await(2, TimeUnit.SECONDS)); assertEquals(1, server.requestCount); assertTrue(warnings.isEmpty())
    }
}
