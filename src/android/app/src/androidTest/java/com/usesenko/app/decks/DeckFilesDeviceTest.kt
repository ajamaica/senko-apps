package com.usesenko.app.decks

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

/**
 * On a real kernel: Slides saves a presentation inside the Documents folder pinned by descriptor, puts the deck's id
 * on it there, and never writes through a link left in place of the folder. Made-up bytes in the app's cache.
 */
class DeckFilesDeviceTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val base by lazy { File(context.cacheDir, "deck-files-device").apply { deleteRecursively(); mkdirs() } }
    private val documents by lazy { File(base, "Documents").apply { mkdirs() } }
    private val elsewhere by lazy { File(base, "private").apply { mkdirs() } }

    @After fun clean() { base.deleteRecursively() }

    @Test fun aSaveKeepsTheDeckIdAndLandsInThePinnedFolder() {
        val file = File(documents, "Deck.deckcraft").apply { writeText("made-up first") }
        DeckFiles(documents).save(file, "made-up deck".toByteArray(), "00000000-0000-4000-8000-000000000001")
        assertEquals("made-up deck", file.readText())
        assertEquals("00000000-0000-4000-8000-000000000001", DeckModel.projectID(file))
        val made = DeckFiles(documents).create("Plan", "made-up new".toByteArray(), "00000000-0000-4000-8000-000000000002")
        assertEquals("00000000-0000-4000-8000-000000000002", DeckModel.projectID(made))
        assertEquals(listOf("Deck.deckcraft", "Plan.deckcraft"), documents.list()!!.sorted())
    }

    @Test fun aDeckOverItsLimitIsRefusedFromItsSize() {
        val file = File(documents, "Big.deckcraft").apply { writeText("made-up deck longer than sixteen bytes") }
        try {
            DeckFiles(documents, maxBytes = 16).read(file)
            fail("read past the limit")
        } catch (expected: com.usesenko.app.office.core.TooLargeException) {
        }
    }

    @Test fun aSaveIntoALinkedDocumentsFolderFailsAndLeavesItsTargetAlone() {
        val file = File(documents, "Deck.deckcraft").apply { writeText("made-up first") }
        val secret = File(elsewhere, "Deck.deckcraft").apply { writeText("made-up private") }
        Files.move(documents.toPath(), File(base, "moved").toPath())
        Files.createSymbolicLink(documents.toPath(), elsewhere.toPath())
        try {
            DeckFiles(documents).save(file, "made-up deck".toByteArray(), "00000000-0000-4000-8000-000000000003")
            fail("the save must fail")
        } catch (expected: IOException) {
        }
        assertEquals("made-up private", secret.readText())
        assertNull(DeckModel.projectID(secret))
        try { DeckFiles(documents).read(file); fail("the read must fail") } catch (expected: IOException) {}
    }
}
