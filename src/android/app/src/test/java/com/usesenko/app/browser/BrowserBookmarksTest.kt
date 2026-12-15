package com.usesenko.app.browser

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BrowserBookmarksTest {
    @Test
    fun addPutsNewestFirstAndDeduplicates() {
        var list = BrowserBookmarks.add(emptyList(), "https://a.com", "A", now = 1)
        list = BrowserBookmarks.add(list, "https://b.com", "B", now = 2)
        list = BrowserBookmarks.add(list, "https://a.com", "A again", now = 3)
        assertEquals(listOf("https://a.com", "https://b.com"), list.map { it.url })
        assertEquals("A again", list.first().title)
    }

    @Test
    fun blankTitleKeepsPreviousOrFallsBackToUrl() {
        var list = BrowserBookmarks.add(emptyList(), "https://a.com", "", now = 1)
        assertEquals("https://a.com", list.single().title)
        list = BrowserBookmarks.add(BrowserBookmarks.add(emptyList(), "https://a.com", "A"), "https://a.com", " ")
        assertEquals("A", list.single().title)
    }

    @Test
    fun ignoresBlankUrls() {
        assertTrue(BrowserBookmarks.add(emptyList(), " ", "x").isEmpty())
        assertFalse(BrowserBookmarks.contains(emptyList(), ""))
    }

    @Test
    fun removeAndContains() {
        val list = BrowserBookmarks.add(emptyList(), "https://a.com", "A")
        assertTrue(BrowserBookmarks.contains(list, "https://a.com"))
        assertFalse(BrowserBookmarks.contains(BrowserBookmarks.remove(list, "https://a.com"), "https://a.com"))
    }

    @Test
    fun jsonRoundTripSkipsBrokenEntries() {
        val list = BrowserBookmarks.add(BrowserBookmarks.add(emptyList(), "https://a.com", "A", 1), "https://b.com", "B", 2)
        assertEquals(list, BrowserBookmarks.fromJson(BrowserBookmarks.toJson(list)))
        assertEquals(1, BrowserBookmarks.fromJson("""[{"url":"https://c.com"},{"title":"no url"}]""").size)
        assertTrue(BrowserBookmarks.fromJson("garbage").isEmpty())
    }
}
