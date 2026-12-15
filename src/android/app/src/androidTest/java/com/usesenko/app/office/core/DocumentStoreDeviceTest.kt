package com.usesenko.app.office.core

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

/** On a real kernel: Documents is pinned by descriptor, and a link in its place is never written through or read. */
class DocumentStoreDeviceTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val base by lazy { File(context.cacheDir, "store-device").apply { deleteRecursively(); mkdirs() } }
    private val documents by lazy { File(base, "Documents").apply { mkdirs() } }
    private val elsewhere by lazy { File(base, "private").apply { mkdirs() } }

    @After fun clean() { base.deleteRecursively() }

    @Test fun aSaveWorksInThePinnedFolder() {
        val file = File(documents, "doc.docx").apply { writeText("made-up first") }
        DocumentStore(documents).overwrite(file, "made-up edit".toByteArray())
        assertEquals("made-up edit", file.readText())
        assertEquals(listOf("doc.docx"), documents.list()!!.toList())
    }

    @Test fun aSaveIntoALinkedDocumentsFolderFails() {
        val file = File(documents, "doc.docx").apply { writeText("made-up first") }
        File(elsewhere, "doc.docx").writeText("made-up private")
        Files.move(documents.toPath(), File(base, "moved").toPath())
        Files.createSymbolicLink(documents.toPath(), elsewhere.toPath())
        try {
            DocumentStore(documents).overwrite(file, "made-up edit".toByteArray())
            fail("the save must fail")
        } catch (expected: IOException) {
        }
        assertEquals("made-up private", File(elsewhere, "doc.docx").readText())
    }

    @Test fun anOpenReadsThroughThePinnedFolderAndNeverThroughALink() {
        val file = File(documents, "doc.docx").apply { writeText("made-up first") }
        assertEquals("made-up first", String(DocumentStore.readInPlace(file)))
        // A link at the file's own name is not read.
        val secret = File(elsewhere, "doc.docx").apply { writeText("made-up private") }
        val link = File(documents, "alias.docx")
        Files.createSymbolicLink(link.toPath(), secret.toPath())
        try { DocumentStore.readInPlace(link); fail("read through a link at the name") } catch (expected: IOException) {}
        // A Documents folder swapped for a link is not read either.
        Files.move(documents.toPath(), File(base, "moved").toPath())
        Files.createSymbolicLink(documents.toPath(), elsewhere.toPath())
        try { DocumentStore.readInPlace(file); fail("read through a linked Documents folder") } catch (expected: IOException) {}
    }

    @Test fun aDocumentIdIsNeverWrittenThroughALinkedFolder() {
        val file = File(documents, "doc.docx").apply { writeText("made-up first") }
        assertTrue("an id goes on a plain file", OfficeDocumentId.OsAttributes.write(file, "user.senko.test.id", "made-up-id"))
        assertEquals("made-up-id", OfficeDocumentId.OsAttributes.read(file, "user.senko.test.id"))
        val target = File(elsewhere, "doc.docx").apply { writeText("made-up private") }
        Files.move(documents.toPath(), File(base, "moved").toPath())
        Files.createSymbolicLink(documents.toPath(), elsewhere.toPath())
        assertFalse(OfficeDocumentId.OsAttributes.write(file, "user.senko.test.id", "made-up-other"))
        val onTarget = runCatching { android.system.Os.getxattr(target.path, "user.senko.test.id") }.getOrNull()
        assertNull("the link's target gets no attribute", onTarget)
    }

    @Test fun aLinkSwappedInForDocumentsAfterThePinIsNeverUsed() {
        val file = File(documents, "doc.docx").apply { writeText("made-up first") }
        val secret = File(elsewhere, "doc.docx").apply { writeText("made-up private") }
        val moved = File(base, "moved")
        // Test seam: the store's pin is the device's own, and the guest swaps the folder right after it.
        val store = DocumentStore(documents) { folder ->
            com.usesenko.app.sandbox.offload.FdFolder.open(folder)?.also {
                Files.move(documents.toPath(), moved.toPath())
                Files.createSymbolicLink(documents.toPath(), elsewhere.toPath())
            }
        }
        store.overwrite(file, "made-up edit".toByteArray())
        assertEquals("the save lands in the real folder", "made-up edit", File(moved, "doc.docx").readText())
        assertEquals("the link's target is untouched", "made-up private", secret.readText())
        assertEquals(listOf("doc.docx"), elsewhere.list()!!.toList())
    }

    @Test fun aNameIsClaimedByAnExclusiveCreateAndNeverReplaced() {
        val folder = com.usesenko.app.sandbox.offload.FdFolder.open(documents.canonicalFile)!!
        folder.use {
            it.create("a.tmp", "made-up a".toByteArray())
            it.create("b.docx", "made-up b".toByteArray())
            try {
                it.claimThenMove("a.tmp", "b.docx")
                fail("b.docx is taken")
            } catch (expected: java.nio.file.FileAlreadyExistsException) {
            }
            it.claimThenMove("a.tmp", "c.docx")
        }
        assertEquals("made-up b", File(documents, "b.docx").readText())
        assertEquals("made-up a", File(documents, "c.docx").readText())
        assertEquals(setOf("b.docx", "c.docx"), documents.list()!!.toSet())
    }
}
