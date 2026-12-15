package com.usesenko.app.decks

import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.nio.file.Files

/**
 * Slides saves, creates, duplicates and deletes presentations in the Documents folder the guest can change
 * (`/var/senko/shared/Documents`), inside that folder as pinned, as Docs and Sheets do: a link left in place of the
 * folder is never written through, and a deck's id goes on the hidden file before it takes the name. Made-up
 * bytes in a temporary folder that stands for the app's storage.
 */
class DeckFilesTest {
    private val base: File = Files.createTempDirectory("deck-files").toFile()
    private val shared = File(base, "shared").apply { mkdirs() }
    private val documents = File(shared, "Documents").apply { mkdirs() }
    private val privateFolder = File(base, "app").apply { mkdirs() }
    private val secret = File(privateFolder, "Deck.deckcraft").apply { writeText("made-up private data") }
    private val stamped = mutableListOf<Triple<File, String, String>>()
    private val files = DeckFiles(documents) { folder, name, id ->
        // The hidden file is complete and still hidden: the id goes on before the name is taken.
        assertTrue(name.startsWith("."))
        assertEquals("made-up deck", File(folder.path, name).readText())
        stamped += Triple(folder.path.canonicalFile, name, id)
    }

    @After fun clean() { base.deleteRecursively() }

    private fun deck(name: String = "Deck.deckcraft") = File(documents, name).apply { writeText("made-up first version") }

    private fun swapDocumentsForALink() {
        Files.move(documents.toPath(), File(shared, "moved").toPath())
        Files.createSymbolicLink(documents.toPath(), privateFolder.toPath())
    }

    private fun assertFails(what: String, block: () -> Unit) {
        try { block(); fail(what) } catch (_: Exception) {}
    }

    @Test fun aSaveReplacesTheDeckInsideItsFolderWithItsIdOnFirst() {
        val file = deck()
        files.save(file, "made-up deck".toByteArray(), "made-up-id")
        assertArrayEquals("made-up deck".toByteArray(), file.readBytes())
        assertEquals(documents.canonicalFile, stamped.single().first)
        assertEquals("made-up-id", stamped.single().third)
        assertEquals(listOf("Deck.deckcraft"), documents.list()!!.toList())
    }

    @Test fun aSaveIntoADocumentsFolderSwappedForALinkFails() {
        val file = deck()
        swapDocumentsForALink()
        assertFails("saved through a linked Documents folder") { files.save(file, "made-up deck".toByteArray(), "made-up-id") }
        assertEquals("made-up private data", secret.readText())
        assertEquals(listOf("Deck.deckcraft"), privateFolder.list()!!.toList())
    }

    @Test fun aSaveReplacesALinkAtTheDeckItselfNotItsTarget() {
        val file = deck()
        Files.delete(file.toPath())
        Files.createSymbolicLink(file.toPath(), secret.toPath())
        files.save(file, "made-up deck".toByteArray(), null)
        assertEquals("made-up private data", secret.readText())
        assertFalse(Files.isSymbolicLink(file.toPath()))
    }

    @Test fun createDuplicateAndDeleteWorkInsideThePinnedFolder() {
        val made = files.create("Plan", "made-up deck".toByteArray(), "made-up-new")
        assertEquals(File(documents, "Plan.deckcraft"), made)
        val copy = files.duplicate(made, "made-up-copy")
        assertEquals("Plan copy.deckcraft", copy.name)
        assertEquals("made-up deck", copy.readText())
        assertEquals(listOf("made-up-new", "made-up-copy"), stamped.map { it.third })
        files.delete(made)
        assertEquals(listOf("Plan copy.deckcraft"), documents.list()!!.toList())
    }

    @Test fun aDeckIsReadInsideThePinnedFolderNeverThroughALink() {
        val file = deck()
        assertEquals("made-up first version", String(files.read(file)))
        swapDocumentsForALink()
        assertFails("read through a linked Documents folder") { files.read(file) }
    }

    @Test fun aDeckOverItsLimitIsRefusedBeforeItIsRead() {
        val small = DeckFiles(documents, maxBytes = 16)
        val file = File(documents, "Big.deckcraft").apply { writeText("made-up deck longer than sixteen bytes") }
        try { small.read(file); fail("read past the limit") } catch (_: com.usesenko.app.office.core.TooLargeException) {}
        // Duplicate stops at the same limit, so a copy Slides could not open is never made.
        try { small.duplicate(file, "made-up-id"); fail("copied past the limit") } catch (_: java.io.IOException) {}
        assertEquals(listOf("Big.deckcraft"), documents.list()!!.toList())
    }

    @Test fun createDuplicateAndDeleteRefuseALinkedDocumentsFolder() {
        val file = deck()
        swapDocumentsForALink()
        assertFails("created through a link") { files.create("Plan", "made-up deck".toByteArray(), "made-up-id") }
        assertFails("duplicated through a link") { files.duplicate(file, "made-up-id") }
        assertFails("deleted through a link") { files.delete(file) }
        assertEquals("made-up private data", secret.readText())
        assertEquals(listOf("Deck.deckcraft"), privateFolder.list()!!.toList())
    }
}
