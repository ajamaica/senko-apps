package com.usesenko.app.office.core

import com.usesenko.app.office.docs.ask.DocsDocumentId
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

/**
 * Docs and Sheets save files the guest can also change (`/var/senko/shared/Documents`). A link the guest leaves there
 * after a file was opened is never written through: not at the file's name, not at a save's hidden file, not in place
 * of the Documents folder. Made-up bytes in a temporary folder that stands for the app's storage.
 */
class OfficeSavesThroughLinksTest {
    private val base: File = Files.createTempDirectory("office-links").toFile()
    private val shared = File(base, "shared").apply { mkdirs() }
    private val documents = File(shared, "Documents").apply { mkdirs() }
    private val privateFolder = File(base, "app").apply { mkdirs() }
    private val secret = File(privateFolder, "doc.docx").apply { writeText("made-up private data") }
    private val store = DocumentStore(documents)

    @After fun clean() { base.deleteRecursively() }

    private fun opened(name: String) = File(documents, name).apply { writeText("made-up first version") }

    private fun link(at: File, to: File) {
        Files.deleteIfExists(at.toPath())
        Files.createSymbolicLink(at.toPath(), to.toPath())
    }

    /** The guest moves the Documents folder away and leaves a link to app storage in its place. */
    private fun swapDocumentsForALink() {
        Files.move(documents.toPath(), File(shared, "moved").toPath())
        link(documents, privateFolder)
    }

    private fun session(file: File) = DocumentSession(file, { _, _ -> DocScheduledWork {} }, store::overwrite)

    @Test fun anOpenReadsTheFileInsideThePinnedFolder() {
        val file = opened("doc.docx")
        assertArrayEquals("made-up first version".toByteArray(), DocumentStore.readInPlace(file))
        assertArrayEquals("made-up first version".toByteArray(), store.read(file))
    }

    @Test fun anOpenOfADocumentsFolderSwappedForALinkFails() {
        val file = opened("doc.docx")
        swapDocumentsForALink()
        try { DocumentStore.readInPlace(file); fail("read through a linked Documents folder") } catch (_: IOException) {}
        try { store.read(file); fail("read through a linked Documents folder") } catch (_: IOException) {}
    }

    @Test fun anOpenOfALinkAtTheFileFails() {
        val file = opened("doc.docx")
        link(file, secret)
        try { DocumentStore.readInPlace(file); fail("read through a link at the file") } catch (_: IOException) {}
    }

    @Test fun aDocsSaveDoesNotWriteThroughALinkLeftAtItsHiddenSaveFile() {
        val file = opened("doc.docx")
        val session = session(file)
        link(File(documents, ".doc.docx.saving"), secret)
        session.externalEdit("made-up edit".toByteArray())
        session.save()
        assertEquals("made-up private data", secret.readText())
    }

    @Test fun aDocsSaveIntoADocumentsFolderSwappedForALinkFails() {
        val file = opened("doc.docx")
        val session = session(file)
        swapDocumentsForALink()
        session.externalEdit("made-up edit".toByteArray())
        assertFalse(session.save())
        // Through the link the file can look changed outside (another file's date): then keeping our version is tried.
        if (session.state == DocumentSession.SaveState.Conflict) assertFalse(session.keepMine())
        assertEquals(DocumentSession.SaveState.Failed(DocumentSession.SAVE_FAILED_MESSAGE), session.state)
        assertEquals("made-up private data", secret.readText())
    }

    @Test fun aDocsSaveReplacesALinkAtTheFileItself() {
        val file = opened("doc.docx")
        val session = session(file)
        link(file, secret)
        session.externalEdit("made-up edit".toByteArray())
        if (!session.save()) assertTrue(session.keepMine())
        assertEquals("made-up private data", secret.readText())
        assertFalse(Files.isSymbolicLink(file.toPath()))
        assertArrayEquals("made-up edit".toByteArray(), file.readBytes())
    }

    @Test fun aSheetsSaveIntoADocumentsFolderSwappedForALinkFails() {
        val file = opened("doc.docx")
        swapDocumentsForALink()
        try {
            store.overwrite(file, "made-up sheet".toByteArray())
            fail("the save must fail")
        } catch (expected: IOException) {
        }
        assertEquals("made-up private data", secret.readText())
    }

    @Test fun aSaveOfAFileOutsideTheStoresFolderFails() {
        // A path resolved through a linked Documents folder when the file was opened names the link's target.
        try {
            store.overwrite(secret, "made-up sheet".toByteArray())
            fail("the save must fail")
        } catch (expected: IOException) {
        }
        assertEquals("made-up private data", secret.readText())
    }

    @Test fun theAgentsDocsWriteIntoADocumentsFolderSwappedForALinkFails() {
        val file = opened("doc.docx")
        swapDocumentsForALink()
        try {
            DocsDocumentId.write("made-up agent edit".toByteArray(), file)
            fail("the write must fail")
        } catch (expected: IOException) {
        }
        assertEquals("made-up private data", secret.readText())
    }

    // I1: the save works inside the folder it pinned, so a swap after the pin cannot move it.

    private val moved get() = File(shared, "moved")

    /** A pin that holds the real Documents folder (as a descriptor does) while the guest swaps a link in at its path. */
    private fun pinningStore() = DocumentStore(documents) { swapDocumentsForALink(); PathFolder(moved) }

    @Test fun anOverwriteWritesIntoThePinnedFolderNotThroughALinkSwappedInAfterThePin() {
        val file = opened("doc.docx")
        pinningStore().overwrite(file, "made-up edit".toByteArray())
        assertEquals("made-up edit", File(moved, "doc.docx").readText())
        assertEquals("made-up private data", secret.readText())
        assertEquals(listOf("doc.docx"), privateFolder.list()!!.toList())
    }

    @Test fun anOverwriteFailsWhenTheFolderCannotBePinned() {
        val file = opened("doc.docx")
        try {
            DocumentStore(documents) { null }.overwrite(file, "made-up edit".toByteArray())
            fail("the save must fail")
        } catch (expected: IOException) {
        }
        assertEquals("made-up first version", file.readText())
    }

    // I2: a new file (the first save of an .xls, New, Import, Duplicate) goes through the pinned folder too.

    @Test fun aNewFileInADocumentsFolderSwappedForALinkFails() {
        swapDocumentsForALink()
        try {
            DocumentStore(documents).create("Book", "made-up workbook".toByteArray(), "xlsx")
            fail("the create must fail")
        } catch (expected: IOException) {
        }
        assertEquals(listOf("doc.docx"), privateFolder.list()!!.toList())
    }

    @Test fun aNewFileLandsInThePinnedFolder() {
        val created = pinningStore().create("Book", "made-up workbook".toByteArray(), "xlsx")
        assertEquals("Book.xlsx", created.name)
        assertEquals("made-up workbook", File(moved, "Book.xlsx").readText())
        assertEquals(listOf("doc.docx"), privateFolder.list()!!.toList())
    }

    // M3: rename, delete and listing refuse a linked Documents folder.

    @Test fun renameDeleteAndDuplicateRefuseALinkedDocumentsFolder() {
        val file = opened("doc.docx")
        swapDocumentsForALink()
        val linked = DocumentStore(documents)
        for ((what, action) in listOf<Pair<String, () -> Unit>>(
            "rename" to { linked.rename(file, "renamed") },
            "delete" to { linked.delete(file) },
            "duplicate" to { linked.duplicate(file) },
        )) {
            try {
                action()
                fail("$what must fail")
            } catch (expected: IOException) {
            }
        }
        assertEquals(listOf("doc.docx"), privateFolder.list()!!.toList())
        assertEquals("made-up private data", secret.readText())
        assertTrue("a linked folder lists nothing", linked.list().isEmpty())
    }

    @Test fun renameAndDeleteWorkInsideThePinnedFolder() {
        val file = opened("doc.docx")
        val renamed = pinningStore().rename(file, "renamed")
        assertEquals("renamed.docx", renamed.name)
        assertTrue(File(moved, "renamed.docx").isFile)
        assertEquals(listOf("doc.docx"), privateFolder.list()!!.toList())
    }

    // N3: Duplicate and Import stream into the new file; a document is never held whole in memory.

    /** The real folder, recording how files are made in it. */
    private class Recording(private val inner: DocsFolder) : DocsFolder by inner {
        val made = mutableListOf<String>()
        override fun create(name: String, bytes: ByteArray) { made += "bytes"; inner.create(name, bytes) }
        override fun create(name: String, source: java.io.InputStream, limit: Long) { made += "stream"; inner.create(name, source, limit) }
        override fun input(name: String): java.io.InputStream { made += "input"; return inner.input(name) }
    }

    @Test fun duplicateAndImportStreamIntoTheNewFile() {
        val file = opened("doc.docx")
        val picked = File(base, "picked.docx").apply { writeText("made-up picked") }
        var folder: Recording? = null
        val store = DocumentStore(documents) { f -> Recording(PathFolder(f)).also { folder = it } }
        val copy = store.duplicate(file)
        assertEquals(listOf("input", "stream"), folder!!.made)
        assertEquals("made-up first version", copy.readText())
        val imported = store.importCopy(picked)
        assertEquals(listOf("stream"), folder!!.made)
        assertEquals("made-up picked", imported.readText())
    }

    @Test fun aStreamedCopyStopsAtItsLimit() {
        val folder = PathFolder(documents)
        try {
            folder.create("big.docx", java.io.ByteArrayInputStream(ByteArray(11)), limit = 10)
            fail("past the limit")
        } catch (expected: IOException) {
        }
        assertFalse("nothing is left behind", File(documents, "big.docx").exists())
    }

    // N2: a new name is taken only when it is free, in one step: a guest entry made at it meanwhile is never replaced.

    /** The real folder, where the guest makes [planted] the moment a temp file is written, and [kind] never sees it. */
    private class Planting(private val inner: DocsFolder, private val planted: String) : DocsFolder by inner {
        override fun create(name: String, bytes: ByteArray) { inner.create(name, bytes); plant() }
        override fun create(name: String, source: java.io.InputStream, limit: Long) { inner.create(name, source, limit); plant() }
        override fun kind(name: String): DocsFolder.Kind? = if (name == planted) null else inner.kind(name)
        private fun plant() { if (inner.kind(planted) == null) File(inner.path, planted).writeText("made-up guest file") }
    }

    @Test fun aNewFileNeverReplacesAnEntryMadeAtItsNameMeanwhile() {
        val store = DocumentStore(documents) { f -> Planting(PathFolder(f), "Book.xlsx") }
        try {
            store.create("Book", "made-up workbook".toByteArray(), "xlsx")
            fail("the name was taken")
        } catch (expected: IOException) {
        }
        assertEquals("made-up guest file", File(documents, "Book.xlsx").readText())
        assertEquals("no hidden file is left", listOf("Book.xlsx"), documents.list()!!.filter { it != "doc.docx" }.sorted())
    }

    @Test fun aRenameNeverReplacesAnEntryMadeAtTheNewNameMeanwhile() {
        val file = opened("doc.docx")
        val store = DocumentStore(documents) { f -> File(f, "renamed.docx").writeText("made-up guest file"); PathFolder(f) }
        try {
            store.rename(file, "renamed")
            fail("the name was taken")
        } catch (expected: IOException) {
        }
        assertEquals("made-up guest file", File(documents, "renamed.docx").readText())
        assertEquals("made-up first version", file.readText())
    }

    // N7: the Documents list is read from the pinned folder, entry kinds without following a link.

    @Test fun theListComesFromThePinnedFolderAndSkipsLinks() {
        opened("doc.docx")
        link(File(documents, "linked.docx"), secret)
        var listed = 0
        val store = DocumentStore(documents) { f -> object : DocsFolder by PathFolder(f) {
            override fun list(): List<String> { listed++; return PathFolder(f).list() }
        } }
        assertEquals(listOf("doc.docx"), store.list().map { it.file.name })
        assertEquals("listed through the pin", 1, listed)
    }

    @Test fun anExistingNameIsNeverReplaced() {
        val folder = PathFolder(documents)
        folder.create(".first.tmp", "made-up first".toByteArray())
        folder.create(".second.tmp", "made-up second".toByteArray())
        folder.claimThenMove(".first.tmp", "Book.xlsx")
        try {
            folder.claimThenMove(".second.tmp", "Book.xlsx")
            fail("Book.xlsx is taken")
        } catch (expected: java.nio.file.FileAlreadyExistsException) {
        }
        assertEquals("made-up first", File(documents, "Book.xlsx").readText())
        assertEquals("the second stays where it was", "made-up second", File(documents, ".second.tmp").readText())
    }
}
