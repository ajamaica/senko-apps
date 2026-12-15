package com.usesenko.app.ui.preview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Chromium will not delete a WebView profile it loaded in this process. A retired profile is emptied in place and
 * deleted at the next start, before anything can load it, and its name is never used again; record previews reuse a
 * small pool, emptied between uses. A fake store that refuses as Chromium does stands for `ProfileStore`.
 */
class ProfileBookTest {
    /** One process's view of the profiles on disk ([disk], shared by "processes"), refusing loaded ones as Chromium does. */
    private class FakeStore(val disk: MutableMap<String, MutableSet<String>>) : ProfileBook.Store {
        val loaded = mutableSetOf<String>()
        override fun names() = disk.keys.toList()
        override fun create(name: String) { disk.getOrPut(name) { mutableSetOf() }; loaded += name }
        override fun delete(name: String) {
            check(name !in loaded) { "loaded in this process" }
            disk.remove(name)
        }
        override fun clear(name: String) { disk[name]?.clear() }
    }

    private class Saved : ProfileBook.Pending {
        var names = emptySet<String>()
        override fun read() = names
        override fun write(names: Set<String>) { this.names = names }
    }

    private val disk = mutableMapOf<String, MutableSet<String>>()
    private val pending = Saved()

    @Test fun aLoadedProfileIsEmptiedNowAndDeletedAtTheNextStart() {
        val first = FakeStore(disk)
        val book = ProfileBook(first, pending)
        val name = book.use("senko-chat-a")!!
        disk.getValue(name) += "cookie made_up=1"
        book.retire(name)
        assertTrue("emptied in place", disk.getValue(name).isEmpty())
        assertEquals(setOf(name), pending.names)
        // Never handed out again, in this process or the next.
        assertNull(book.use(name))
        // The next process deletes it before anything else.
        val next = ProfileBook(FakeStore(disk), pending)
        next.prepare()
        assertFalse(name in disk)
        assertTrue(pending.names.isEmpty())
    }

    @Test fun aProfileNotLoadedInThisProcessIsDeletedAtOnce() {
        disk["senko-chat-b"] = mutableSetOf("cookie made_up=1")
        val book = ProfileBook(FakeStore(disk), pending)
        book.retire("senko-chat-b")
        assertFalse("senko-chat-b" in disk)
        assertTrue(pending.names.isEmpty())
    }

    @Test fun erasingEmptiesEveryOneOfOursAndLeavesThemUsable() {
        val book = ProfileBook(FakeStore(disk), pending)
        val chat = book.use("senko-chat-c")!!
        disk.getValue(chat) += "cookie made_up=1"
        disk["senko-pages"] = mutableSetOf("x")
        disk["Default"] = mutableSetOf("the user's")
        book.emptyAll(PageProfiles::isOurs)
        // A loaded profile is emptied in place and stays usable: its chat still exists.
        assertTrue(disk.getValue(chat).isEmpty())
        assertTrue(pending.names.isEmpty())
        assertEquals(chat, book.use(chat))
        // One not loaded here is deleted at once; the user's own profile is not touched.
        assertFalse("senko-pages" in disk)
        assertEquals(setOf("the user's"), disk["Default"])
    }

    @Test fun recordPagesNeverShareAProfileAndTheirNumberIsCapped() {
        disk["senko-record-6b1d"] = mutableSetOf("left by an older version")
        val book = ProfileBook(FakeStore(disk), pending, recordCap = 2)
        val a = book.acquire()!!
        assertFalse("old record profiles are deleted first", "senko-record-6b1d" in disk)
        disk.getValue(a) += "service worker made_up"
        book.release(a)
        // Not everything can be emptied in place (service workers, CacheStorage): a closed record profile is retired.
        assertTrue(disk.getValue(a).isEmpty() || a in pending.names)
        assertTrue(a in pending.names)
        val b = book.acquire()!!
        assertNotEquals("a fresh profile, never the last page's", a, b)
        assertEquals(0, book.recordRoom())
        book.release(b)
        assertNull("capped for the process: further records wait as chips", book.acquire())
        // The next process starts again, with every old record profile deleted.
        val next = ProfileBook(FakeStore(disk), pending, recordCap = 2)
        assertTrue(next.acquire() != null)
        assertFalse(a in disk || b in disk)
    }

    @Test fun theOverflowProfileIsOneEmptiedProfileOutsideTheCap() {
        val book = ProfileBook(FakeStore(disk), pending, recordCap = 1)
        book.acquire()
        assertEquals(0, book.recordRoom())
        val overflow = book.overflow()!!
        assertEquals(ProfileBook.OVERFLOW, overflow)
        disk.getValue(overflow) += "cookie made_up=1"
        book.release(overflow)
        assertTrue("emptied, not retired", disk.getValue(overflow).isEmpty() && overflow !in pending.names)
        disk.getValue(overflow) += "left by a page"
        assertEquals(overflow, book.overflow())
        assertTrue("emptied when taken", disk.getValue(overflow).isEmpty())
        assertEquals(0, book.recordRoom())
    }

    @Test fun profilesOfChatsAndAppsThatNoLongerExistAreSweptAway() {
        val store = FakeStore(disk)
        val book = ProfileBook(store, pending)
        disk["senko-chat-gone"] = mutableSetOf("x")
        disk["senko-chat-kept"] = mutableSetOf("x")
        disk["senko-app-gone"] = mutableSetOf("x")
        disk["senko-pages"] = mutableSetOf("x")
        book.use("senko-chat-new")
        book.sweepOrphans(existing = setOf("senko-chat-kept"))
        assertFalse("senko-chat-gone" in disk)
        assertFalse("senko-app-gone" in disk)
        assertTrue("senko-chat-kept" in disk)
        assertTrue("not a chat's or an app's", "senko-pages" in disk)
        assertTrue("in use here (a chat made since the list was read)", "senko-chat-new" in disk)
    }

    @Test fun theDeleteListIsWrittenBeforeReturning() {
        val source = java.io.File("src/main/java/com/usesenko/app/ui/preview/WebProfiles.kt").readText()
        assertTrue(source.contains(".commit()"))
        assertFalse(source.contains(".apply()"))
    }
}
