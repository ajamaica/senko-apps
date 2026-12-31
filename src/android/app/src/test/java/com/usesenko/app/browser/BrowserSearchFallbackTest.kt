package com.usesenko.app.browser

import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class BrowserSearchFallbackTest {
    private val google = "https://www.google.com/search?q=Shanghai+Disneyland+free+Wi-Fi"
    private val bing = "https://www.bing.com/search?q=Shanghai+Disneyland+free+Wi-Fi"

    @Before fun setUp() = BrowserSearchFallback.forget()
    @After fun tearDown() = BrowserSearchFallback.forget()

    @Test
    fun searchesMoveToBingAndNothingElseDoes() {
        val to = BrowserSearchFallback::alternative
        assertEquals(bing, to("$google&hl=en"))
        assertEquals("https://www.bing.com/search?q=c%2B%2B%20%E4%B8%8A%E6%B5%B7", to("https://google.com.hk/search?q=c%2B%2B%20%E4%B8%8A%E6%B5%B7"))
        assertEquals("https://www.bing.com/", to("https://www.google.co.jp/"))
        assertEquals("https://www.bing.com/search?q=senko", to("https://duckduckgo.com/?q=senko"))
        assertEquals("https://www.bing.com/search?q=senko", to("https://html.duckduckgo.com/html/?q=senko"))
        assertEquals("https://www.bing.com/search?q=two+words", to("HTTPS://WWW.Google.com:443/search?q=two words#top"))
        assertNull("only searches move", to("https://www.google.com/maps/place/Shanghai"))
        assertNull(to("https://accounts.google.com/"))
        assertNull(to("https://google.example.com/search?q=x"))
        assertNull(to("https://notgoogle.com/search?q=x"))
        assertNull(to("https://www.bing.com/search?q=x"))
        assertNull(to("senko://shared/google.com/search?q=x"))
        assertNull(to("about:blank"))
    }

    @Test
    fun anUnreachableEngineIsRememberedForAWhile() {
        assertFalse(BrowserSearchFallback.isKnownUnreachable("www.google.com", now = 0))
        BrowserSearchFallback.noteUnreachable("WWW.Google.com", now = 0)
        assertTrue(BrowserSearchFallback.isKnownUnreachable("www.google.com", now = BrowserSearchFallback.MEMORY_MS - 1))
        assertFalse(BrowserSearchFallback.isKnownUnreachable("www.google.com", now = BrowserSearchFallback.MEMORY_MS + 1))
    }

    @Test
    fun aSearchThatIsNotReachedRunsOnBingAndTheEngineIsSkippedNextTime() = runTest {
        val loaded = mutableListOf<String>()
        val load: suspend (String) -> NavigationOutcome = { url ->
            loaded += url
            if (url.contains("google")) NavigationOutcome.NoResponse else NavigationOutcome.Finished
        }
        val first = BrowserReach.open(google, load = load)
        assertEquals(listOf(google, bing), loaded)
        assertEquals(BrowserReach.Landing(NavigationOutcome.Finished, bing,
            "www.google.com cannot be reached on this network, so this search ran on www.bing.com instead. Use www.bing.com for further searches."), first)

        loaded.clear()
        val again = BrowserReach.open(google, load = load)
        assertEquals("no second wait on the engine that did not answer", listOf(bing), loaded)
        assertEquals(bing, again.target)
        assertTrue(again.detour.orEmpty().startsWith("www.google.com cannot be reached"))
    }

    @Test
    fun aFailedConnectionAlsoMovesTheSearch() = runTest {
        val landing = BrowserReach.open(google) { url ->
            if (url.contains("google")) NavigationOutcome.Failed("net::ERR_CONNECTION_RESET") else NavigationOutcome.TimedOut
        }
        assertEquals(NavigationOutcome.TimedOut, landing.outcome)
        assertEquals(bing, landing.target)
    }

    @Test
    fun otherSitesAndAFallbackThatAlsoFailsReportTheFirstFailure() = runTest {
        val loaded = mutableListOf<String>()
        val nothing: suspend (String) -> NavigationOutcome = { loaded += it; NavigationOutcome.NoResponse }
        assertEquals(BrowserReach.Landing(NavigationOutcome.NoResponse, "https://www.youtube.com/", null),
            BrowserReach.open("https://www.youtube.com/", load = nothing))
        assertEquals(listOf("https://www.youtube.com/"), loaded)

        // Offline: Bing does not answer either, so Google is not blamed or remembered.
        assertEquals(BrowserReach.Landing(NavigationOutcome.NoResponse, google, null), BrowserReach.open(google, load = nothing))
        assertFalse(BrowserSearchFallback.isKnownUnreachable("www.google.com"))
    }

    @Test
    fun aSiteThatLoadsIsLeftAlone() = runTest {
        val loaded = mutableListOf<String>()
        val landing = BrowserReach.open(google) { loaded += it; NavigationOutcome.Finished }
        assertEquals(BrowserReach.Landing(NavigationOutcome.Finished, google, null), landing)
        assertEquals(listOf(google), loaded)
    }

    @Test
    fun messagesNameTheSite() {
        assertEquals("www.google.com did not respond within 15 seconds, so no page was loaded. The site may be blocked or unreachable " +
            "on this network, and trying it again is unlikely to help. Use a different site.", BrowserReach.noResponseMessage(google, 15))
        assertEquals("example.com could not be loaded (net::ERR_NAME_NOT_RESOLVED), so no page was loaded. The site may be blocked or " +
            "unreachable on this network. Use a different site if it fails again.",
            BrowserReach.failedMessage("https://example.com/x", "net::ERR_NAME_NOT_RESOLVED"))
    }
}
