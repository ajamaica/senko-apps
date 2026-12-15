package com.usesenko.app.ui.preview

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What a preview hands an outside app is a private copy of the file it checked and opened, so a
 * link swapped in at the name afterwards (the outside app reads later, by path) reaches nothing
 * else. Made-up files in a temporary folder.
 */
class PreviewShareCopiesTest {
    private val home: File = Files.createTempDirectory("preview-share").toFile()
    private val cache = File(home, "cache").apply { mkdirs() }
    private val folder = File(home, "senko-sessions/made-up/workspace").apply { mkdirs() }
    private val other = File(home, "senko-sessions/other/workspace/notes.md").apply { parentFile.mkdirs(); writeText("other chat") }

    @After fun clean() { home.deleteRecursively() }

    @Test fun theCopyIsTheOpenedFileNotWhatTheNameLaterNames() {
        val page = File(folder, "my page.html").apply { writeText("<p>page</p>") }
        val origin = ChatPageOrigin(folder)
        val opened = origin.open(page)!!
        val copy = PreviewShareCopies.copy(cache, opened.input, page.name)
        // Swapped for a link to another chat's file after the check: the copy is not affected.
        page.delete()
        Files.createSymbolicLink(page.toPath(), other.toPath())
        assertEquals("<p>page</p>", copy.readText())
        assertEquals("my page.html", copy.name)
        assertTrue(copy.canonicalPath, copy.canonicalPath.startsWith(File(cache, PreviewShareCopies.FOLDER).canonicalPath + File.separator))
        assertFalse(Files.isSymbolicLink(copy.toPath()))
    }

    @Test fun oldCopiesAreRemovedAndAllGoAtStart() {
        val first = PreviewShareCopies.copy(cache, "a".byteInputStream(), "a.html", now = 0)
        first.parentFile.setLastModified(0)
        val second = PreviewShareCopies.copy(cache, "b".byteInputStream(), "b.html", now = PreviewShareCopies.KEEP_MS + 1)
        assertFalse("an old copy is removed", first.exists())
        assertArrayEquals("b".toByteArray(), second.readBytes())
        PreviewShareCopies.clear(cache)
        assertFalse(File(cache, PreviewShareCopies.FOLDER).exists())
    }

    @Test fun aNameCannotLeaveTheShareFolder() {
        for (name in listOf("../escape.html", "a/b.html", "..", "", ".")) {
            val copy = PreviewShareCopies.copy(cache, "x".byteInputStream(), name)
            assertTrue("$name -> ${copy.path}", copy.canonicalPath.startsWith(File(cache, PreviewShareCopies.FOLDER).canonicalPath + File.separator))
        }
    }
}
