package com.usesenko.app.ui.preview

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A local page in the chat preview is served from a virtual origin that maps only its own folder
 * tree: a file below the page's folder, reached without a symbolic link. Made-up files in a
 * temporary folder.
 */
class ChatPageOriginTest {
    private val home: File = Files.createTempDirectory("chat-page-origin").toFile()
    private val folder = File(home, "senko-sessions/made-up/workspace/site").apply { mkdirs() }
    private val page = File(folder, "index.html").apply { writeText("<html></html>") }
    private val outside = File(home, "databases/made-up.db").apply { parentFile.mkdirs(); writeText("private") }
    private val origin = ChatPageOrigin.forPage("file://" + page.absolutePath)!!

    @After fun clean() { home.deleteRecursively() }

    private fun file(relative: String) = File(folder, relative).apply { parentFile.mkdirs(); writeText("made up") }

    @Test fun thePageAndItsFolderTreeAreServed() {
        assertEquals(page.absoluteFile, origin.resolve("/index.html"))
        val css = file("css/site.css")
        assertEquals(css.absoluteFile, origin.resolve("/css/site.css"))
        val spaced = file("a b + #.png")
        assertEquals(spaced.absoluteFile, origin.resolve("/a b + #.png"))
        assertEquals("https://${origin.host}/index.html", origin.address(page))
        assertEquals("https://${origin.host}/a%20b%20%2B%20%23.png", origin.address(spaced))
    }

    @Test fun nothingOutsideTheFolderIsServed() {
        for (path in listOf("/../index.html", "/../../../databases/made-up.db", "/css/../../x", "/./index.html", "/css",
            "/a\\b", "/a\u0000b", outside.absolutePath, "//" + outside.absolutePath)) {
            assertNull(path, origin.resolve(path))
        }
        assertNull(origin.address(outside))
    }

    @Test fun aLinkInTheFolderTreeIsNotFollowed() {
        Files.createSymbolicLink(File(folder, "db.txt").toPath(), outside.toPath())
        Files.createSymbolicLink(File(folder, "out").toPath(), outside.parentFile.toPath())
        assertNull(origin.resolve("/db.txt"))
        assertNull(origin.resolve("/out/made-up.db"))
    }

    @Test fun onlyAFilePageHasAnOriginAndEachFolderHasItsOwn() {
        assertNull(ChatPageOrigin.forPage("https://example.com/a.html"))
        assertNull(ChatPageOrigin.forPage("about:blank"))
        assertNull(ChatPageOrigin.forPage("content://made.up/a.html"))
        val other = File(home, "senko-sessions/other/workspace/index.html").apply { parentFile.mkdirs(); writeText("x") }
        assertNotEquals(origin.host, ChatPageOrigin.forPage("file://" + other.absolutePath)!!.host)
        assertTrue(origin.host.endsWith(".senko.invalid"))
    }

    @Test fun localSchemesAreBlocked() {
        for (scheme in listOf("file", "FILE", "content", "Content")) assertTrue(scheme, ChatPageOrigin.isBlockedScheme(scheme))
        for (scheme in listOf("https", "http", "senko", "data", "blob", "about", null)) assertFalse("$scheme", ChatPageOrigin.isBlockedScheme(scheme))
    }

    @Test fun anAddressOnTheOriginMapsBackToItsFile() {
        assertEquals("file://" + page.absolutePath, origin.fileUrl("https://${origin.host}/index.html"))
        assertNull(origin.fileUrl("https://example.com/index.html"))
    }

    /** The address a page reports is a file address only for a file the origin would serve. */
    @Test fun anAddressThatLeavesTheFolderMapsToNoFile() {
        val other = File(home, "senko-sessions/other-chat/workspace/notes.md").apply { parentFile.mkdirs(); writeText("other chat") }
        assertTrue(other.isFile)
        // The site folder is senko-sessions/made-up/workspace/site: four levels up is senko-sessions.
        val climb = "https://${origin.host}/..%2F..%2F..%2Fother-chat%2Fworkspace%2Fnotes.md"
        assertNull(origin.fileUrl(climb))
        assertNull(origin.fileUrl("https://${origin.host}/../../../other-chat/workspace/notes.md"))
        assertNull(origin.fileUrl("https://${origin.host}/missing.html"))
        Files.createSymbolicLink(File(folder, "alias.md").toPath(), other.toPath())
        assertNull(origin.fileUrl("https://${origin.host}/alias.md"))
        // Checked when asked, not when first seen: a page that becomes a link maps to nothing.
        val page2 = file("two.html")
        val address = "https://${origin.host}/two.html"
        assertEquals("file://" + page2.absolutePath, origin.fileUrl(address))
        page2.delete()
        Files.createSymbolicLink(page2.toPath(), other.toPath())
        assertNull(origin.fileUrl(address))
    }

    /** After the page navigated away to a remote site, that site cannot read the folder through the origin. */
    @Test fun theFolderIsServedOnlyWhileItsPageIsOnTop() {
        assertTrue(ChatPageOrigin.serves(mainFrame = true, topIsLocal = false))
        assertTrue(ChatPageOrigin.serves(mainFrame = false, topIsLocal = true))
        assertFalse(ChatPageOrigin.serves(mainFrame = false, topIsLocal = false))
    }

    @Test fun aFolderAddressServesItsIndexPage() {
        assertEquals(page.absoluteFile, origin.resolve(""))
        assertEquals(page.absoluteFile, origin.resolve("/"))
        val nested = file("docs/index.html")
        assertEquals(nested.absoluteFile, origin.resolve("/docs/"))
        assertEquals(nested.absoluteFile, origin.resolve("/docs"))
        file("empty/readme.txt")
        assertNull(origin.resolve("/empty/"))
        File(folder, "linked").also { Files.createSymbolicLink(it.toPath(), File(folder, "docs").toPath()) }
        assertNull(origin.resolve("/linked/"))
    }

    @Test fun contentTypesComeFromAFixedTable() {
        val expected = mapOf("a.html" to "text/html", "a.htm" to "text/html", "a.js" to "text/javascript", "a.mjs" to "text/javascript",
            "a.css" to "text/css", "a.json" to "application/json", "a.wasm" to "application/wasm", "a.svg" to "image/svg+xml",
            "a.webmanifest" to "application/manifest+json", "a.png" to "image/png", "a.JPG" to "image/jpeg", "a.webp" to "image/webp",
            "a.woff2" to "font/woff2", "a.ttf" to "font/ttf", "a.mp3" to "audio/mpeg", "a.wav" to "audio/wav", "a.mp4" to "video/mp4",
            "a.webm" to "video/webm", "a.pdf" to "application/pdf")
        for ((name, type) in expected) assertEquals(name, type, ChatPageOrigin.contentType(name))
        assertNull(ChatPageOrigin.contentType("a.made-up-extension"))
        for (type in listOf("text/html", "text/css", "text/javascript", "application/json", "image/svg+xml", "application/manifest+json")) {
            assertEquals(type, "UTF-8", ChatPageOrigin.encoding(type))
        }
        for (type in listOf("image/png", "audio/mpeg", "video/mp4", "font/woff2", "application/wasm", "application/pdf")) {
            assertNull(type, ChatPageOrigin.encoding(type))
        }
    }

    @Test fun rangesAreReadAsHttpReadsThem() {
        assertEquals(0L..99L, ChatPageOrigin.range("bytes=0-99", 1000))
        assertEquals(500L..999L, ChatPageOrigin.range("bytes=500-", 1000))
        assertEquals(900L..999L, ChatPageOrigin.range("bytes=-100", 1000))
        assertEquals(990L..999L, ChatPageOrigin.range("bytes=990-5000", 1000))
        assertEquals(LongRange.EMPTY, ChatPageOrigin.range("bytes=1000-", 1000))
        assertEquals(LongRange.EMPTY, ChatPageOrigin.range("bytes=5-2", 1000))
        assertNull(ChatPageOrigin.range(null, 1000))
        assertNull(ChatPageOrigin.range("items=0-1", 1000))
        assertNull(ChatPageOrigin.range("bytes=0-1,5-6", 1000))
    }

    @Test fun aFolderHasOneOriginHoweverItsPathIsSpelled() {
        val alias = File(home, "alias").also { Files.createSymbolicLink(it.toPath(), folder.toPath()) }
        assertEquals(origin.host, ChatPageOrigin(alias).host)
        assertEquals(origin.host, ChatPageOrigin(File(folder, "../site")).host)
        // A folder that is itself a link serves nothing: a page is served only from a real folder.
        assertNull(ChatPageOrigin(alias).resolve("/index.html"))
    }

    /** The size served is the opened file's, not whatever the name points to after the no-follow open. */
    @Test fun theSizeComesFromTheOpenedFile() {
        val served = file("clip.bin").apply { writeBytes(ByteArray(10)) }
        // The name is swapped for a bigger file right after the open, before the size is taken.
        val opened = origin.open(served) {
            served.delete()
            File(folder, "clip.bin").writeBytes(ByteArray(5000))
        }!!
        try {
            assertEquals(10L, opened.length)
            assertEquals(10, opened.input.readBytes().size)
        } finally { opened.input.close() }
        Files.createSymbolicLink(File(folder, "linked.bin").toPath(), outside.toPath())
        assertNull(origin.open(File(folder, "linked.bin")))
    }
}
