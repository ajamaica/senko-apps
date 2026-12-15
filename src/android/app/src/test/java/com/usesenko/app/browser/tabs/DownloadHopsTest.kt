package com.usesenko.app.browser

import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.QueueDispatcher
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.io.IOException
import java.util.concurrent.TimeUnit

/**
 * A browser download follows redirects itself, and each hop carries only the cookies the store
 * holds for that hop's address. Two local stub servers stand for two sites; the cookie store is a
 * made-up map keyed by server. Nothing leaves the machine.
 */
class DownloadHopsTest {
    private lateinit var first: MockWebServer
    private lateinit var second: MockWebServer

    @Before fun start() {
        first = MockWebServer().apply { (dispatcher as QueueDispatcher).setFailFast(true); start() }
        second = MockWebServer().apply { (dispatcher as QueueDispatcher).setFailFast(true); start() }
    }

    @After fun stop() {
        first.shutdown()
        second.shutdown()
    }

    /**
     * A stand-in cookie store: the first site has a made-up session cookie, the second none. Both stub servers run on
     * the same host, so it tells them apart by port; the WebView's real store goes by host and ignores the port, which
     * is what makes another host get none of the first host's cookies on the device.
     */
    private fun store(address: String): String? =
        if (address.contains(":${first.port}/")) "session=made-up-first-site-cookie" else null

    // Passes on the old code too on a desktop JVM, whose HttpURLConnection drops a hand-set Cookie when it follows a
    // redirect to another host; Android's (OkHttp-based) keeps it, which was the bug. It guards the new loop.
    @Test fun aRedirectToAnotherSiteCarriesNoneOfTheFirstSitesCookies() {
        first.enqueue(MockResponse().setResponseCode(302).setHeader("Location", second.url("/file.bin").toString()))
        second.enqueue(MockResponse().setBody("payload"))

        val connection = DownloadHops.open(first.url("/start").toString(), "made-up-agent", cookies = ::store)
        assertEquals("payload", connection.inputStream.bufferedReader().readText())
        connection.disconnect()

        assertEquals("session=made-up-first-site-cookie", first.takeRequest(5, TimeUnit.SECONDS)!!.getHeader("Cookie"))
        val hop = second.takeRequest(5, TimeUnit.SECONDS)!!
        assertNull("the second site must not get the first site's cookie", hop.getHeader("Cookie"))
        assertEquals("made-up-agent", hop.getHeader("User-Agent"))
    }

    @Test fun aRedirectBackToTheFirstSiteGetsItsCookiesAgain() {
        first.enqueue(MockResponse().setResponseCode(301).setHeader("Location", second.url("/bounce").toString()))
        second.enqueue(MockResponse().setResponseCode(307).setHeader("Location", first.url("/file.bin").toString()))
        first.enqueue(MockResponse().setBody("payload"))

        DownloadHops.open(first.url("/start").toString(), null, cookies = ::store).disconnect()

        assertEquals("session=made-up-first-site-cookie", first.takeRequest(5, TimeUnit.SECONDS)!!.getHeader("Cookie"))
        assertNull(second.takeRequest(5, TimeUnit.SECONDS)!!.getHeader("Cookie"))
        assertEquals("session=made-up-first-site-cookie", first.takeRequest(5, TimeUnit.SECONDS)!!.getHeader("Cookie"))
    }

    @Test fun aRedirectToAnotherSchemeIsRefused() {
        first.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "file:///data/made-up"))
        try {
            DownloadHops.open(first.url("/start").toString(), null, cookies = ::store)
            fail("a file: target must not be followed")
        } catch (expected: IOException) {
            assertTrue(expected.message.orEmpty().contains("file"))
        }
    }

    @Test fun redirectsStopAfterTheLimit() {
        repeat(DownloadHops.LIMIT + 1) { first.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "/again")) }
        try {
            DownloadHops.open(first.url("/start").toString(), null, cookies = ::store)
            fail("an endless redirect must end")
        } catch (expected: IOException) {
            assertEquals(DownloadHops.LIMIT + 1, first.requestCount)
        }
    }

    @Test fun aDownloadThatStartedOnHttpsNeverStepsDownToHttp() {
        fun follows(from: String, to: String) = DownloadHops.follows(java.net.URL(from), java.net.URL(to))
        assertFalse("https to http is refused", follows("https://files.stub.invalid/a", "http://files.stub.invalid/a"))
        assertFalse(follows("https://files.stub.invalid/a", "http://cdn.stub.invalid/a"))
        assertTrue(follows("http://files.stub.invalid/a", "https://files.stub.invalid/a"))
        assertTrue(follows("http://files.stub.invalid/a", "http://cdn.stub.invalid/a"))
        assertTrue(follows("https://files.stub.invalid/a", "https://cdn.stub.invalid/a"))
        assertFalse(follows("https://files.stub.invalid/a", "ftp://files.stub.invalid/a"))
    }
}
