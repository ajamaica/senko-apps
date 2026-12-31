package com.usesenko.app.ui.browser

import com.usesenko.app.browser.BrowserSearchFallback
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BrowserInputTest {
    @Test
    fun explicitSchemesPassThrough() {
        assertEquals("http://example.com/a?b=1", BrowserInputResolver.resolve("  http://example.com/a?b=1 "))
        assertEquals("about:blank", BrowserInputResolver.resolve("about:blank"))
    }

    @Test
    fun hostsGetHttps() {
        assertEquals("https://google.com", BrowserInputResolver.resolve("google.com"))
        assertEquals("https://news.ycombinator.com/item?id=1", BrowserInputResolver.resolve("news.ycombinator.com/item?id=1"))
        assertEquals("https://localhost:8080/x", BrowserInputResolver.resolve("localhost:8080/x"))
        assertEquals("https://192.168.0.1", BrowserInputResolver.resolve("192.168.0.1"))
    }

    @Test
    fun everythingElseSearches() {
        assertEquals("https://www.google.com/search?q=go", BrowserInputResolver.resolve("go"))
        assertEquals("https://www.google.com/search?q=what%20is%20a.b", BrowserInputResolver.resolve("what is a.b"))
        assertEquals("https://www.google.com/search?q=v1.2", BrowserInputResolver.resolve("v1.2"))
        assertEquals("https://www.google.com/search?q=caf%C3%A9%20%26%20t%C3%A9", BrowserInputResolver.resolve("café & té"))
        assertNull(BrowserInputResolver.resolve("   "))
    }

    @Test
    fun hostDetectionRejectsLookalikes() {
        assertFalse(BrowserInputResolver.looksLikeHost("hello"))
        assertFalse(BrowserInputResolver.looksLikeHost("a.b c"))
        assertFalse(BrowserInputResolver.looksLikeHost("example.com:abc"))
        assertFalse(BrowserInputResolver.looksLikeHost("-bad.com"))
        assertTrue(BrowserInputResolver.looksLikeHost("xn--bcher-kva.example"))
    }

    /** The bytes iOS's searchURL(for:) gives (urlQueryAllowed without &+=?#), checked with swiftc on macOS 27. */
    @Test
    fun searchUrlMatchesIos() {
        val base = "https://www.google.com/search?q="
        assertEquals(base + "senko%20browser", BrowserInputResolver.searchURL("senko browser"))
        assertEquals(base + "a%2Bb%26c%3Dd%3Fe%23f", BrowserInputResolver.searchURL("a+b&c=d?e#f"))
        assertEquals(base + "!\$'()*,;:@/~-._", BrowserInputResolver.searchURL("!\$'()*,;:@/~-._"))
        assertEquals(base + "caf%C3%A9%20%E6%BC%A2%20%F0%9F%98%80", BrowserInputResolver.searchURL("café 漢 😀"))
        assertEquals(
            base + "100%25%20%22x%22%20%3Cy%3E%20%5Bz%5D%20%7Bw%7D%20%7C%5C%5E%60",
            BrowserInputResolver.searchURL("100% \"x\" <y> [z] {w} |\\^`"),
        )
    }

    /** Foundation URL.host on the same inputs (swiftc, macOS 27): lenient, IPv6 without brackets, case kept. */
    @Test
    fun hostReadsLikeFoundation() {
        assertEquals("my_host.example.com", BrowserInputResolver.host("https://my_host.example.com/x"))
        assertEquals("example.com", BrowserInputResolver.host("https://example.com/a b"))
        assertEquals("example.com", BrowserInputResolver.host("https://example.com/a b?q=c d"))
        assertEquals("::1", BrowserInputResolver.host("https://[::1]:8080/x"))
        assertEquals("2001:db8::1", BrowserInputResolver.host("http://[2001:db8::1]/"))
        assertEquals("www.Example.COM", BrowserInputResolver.host("https://user:pw@www.Example.COM:8443/p"))
        assertEquals("example.com", BrowserInputResolver.host("https://example.com"))
        assertNull(BrowserInputResolver.host("about:blank"))
        assertNull(BrowserInputResolver.host("example.com"))
        assertNull(BrowserInputResolver.host("file:///tmp/x"))
        assertNull(BrowserInputResolver.host("data:text/html,hi"))
        assertNull(BrowserInputResolver.host("https://example.com:abc/"))
        assertNull(BrowserInputResolver.host("https://a b.com/"))
        assertEquals("ex_ample.com", BrowserInputResolver.displayHost("https://www.ex_ample.com/"))
    }

    @Test
    fun aboutPagesLoadAsIs() {
        assertEquals("about:blank", com.usesenko.app.browser.BrowserUseManager.loadTarget("about:blank"))
        assertEquals("https://example.com", com.usesenko.app.browser.BrowserUseManager.loadTarget("example.com"))
        assertEquals("http://x.test/", com.usesenko.app.browser.BrowserUseManager.loadTarget("http://x.test/"))
    }

    @Test
    fun displayHostDropsWww() {
        assertEquals("google.com", BrowserInputResolver.displayHost("https://www.google.com/search?q=x"))
        assertNull(BrowserInputResolver.displayHost("about:blank"))
    }

    @Test
    fun parsesSuggestions() {
        val body = """["go",["google","google maps"," google ","google classroom","google chrome","google docs","gmail"]]"""
        assertEquals(
            listOf("google", "google maps", "google classroom", "google chrome", "google docs"),
            BrowserSuggestions.parse(body),
        )
    }

    @Test
    fun malformedSuggestionsAreEmpty() {
        assertEquals(emptyList<String>(), BrowserSuggestions.parse("not json"))
        assertEquals(emptyList<String>(), BrowserSuggestions.parse("""["go"]"""))
    }

    @Test
    fun suggestionsComeFromBingWhileGoogleIsUnreachable() {
        BrowserSearchFallback.forget()
        try {
            assertEquals("https://suggestqueries.google.com/complete/search?client=firefox&q=a%20b%26c", BrowserSuggestions.requestUrl("a b&c"))
            BrowserSearchFallback.noteUnreachable("www.google.com")
            assertEquals("https://api.bing.com/osjson.aspx?query=a%20b%26c", BrowserSuggestions.requestUrl("a b&c"))
            // Bing's answer has the shape the parser already reads.
            assertEquals(listOf("shanghai", "shanghai disneyland"), BrowserSuggestions.parse("""["sh",["shanghai","shanghai disneyland"]]"""))
        } finally { BrowserSearchFallback.forget() }
    }
}
