package com.usesenko.app.sandbox.offload

import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.sandbox.GuestFolderFiles
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/**
 * On a real device the descriptor folders are what production uses, and their exact-path check (the `/proc` link
 * of an open folder must equal the folder's resolved path) accepts the app's real storage paths, spelled as the app
 * spells them (`filesDir`, not resolved) and as resolved.
 */
class FdFolderDeviceTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val made = mutableListOf<File>()

    @After fun clean() { made.forEach { it.deleteRecursively() } }

    private fun folder(parent: File, name: String) = File(parent, name).apply { deleteRecursively(); mkdirs() }.also { made += it }

    @Test fun descriptorsAreAvailableOnTheDevice() {
        assertTrue(FdFolder.available)
    }

    @Test fun aFolderUnderTheFilesDirPinsAndServesItsFiles() {
        val root = folder(context.filesDir, "fd-pin-files")
        val file = File(root, "notes.md").apply { writeText("made up") }
        FdFolder.open(root.canonicalFile).also { assertNotNull("pinned by its resolved path", it) }!!.close()
        val read = GuestFolderFiles.read(root, file)
        assertTrue("read through descriptors from the app's spelling of filesDir: $read", read is GuestFolderFiles.Read.Bytes)
        assertArrayEquals("made up".toByteArray(), (read as GuestFolderFiles.Read.Bytes).bytes)
    }

    @Test fun aDocumentsFolderUnderTheFilesDirSavesThroughThePin() {
        val documents = File(folder(context.filesDir, "fd-pin-shared"), "Documents").apply { mkdirs() }
        val store = DocumentStore(documents)
        val created = store.create("Report", "made-up first".toByteArray())
        store.overwrite(created, "made-up edit".toByteArray())
        assertEquals("made-up edit", created.readText())
        assertEquals(listOf("Report.docx"), store.list().map { it.file.name })
    }

    @Test fun aFolderUnderExternalAppStoragePinsAndServesItsFiles() {
        val external = context.getExternalFilesDir(null)
        assumeTrue("no external app storage on this device", external != null)
        val root = folder(external!!, "fd-pin-external")
        val file = File(root, "notes.md").apply { writeText("made up") }
        FdFolder.open(root.canonicalFile).also { assertNotNull("pinned by its resolved path", it) }!!.close()
        assertTrue(GuestFolderFiles.read(root, file) is GuestFolderFiles.Read.Bytes)
        GuestFolderFiles.openInput(root, file)!!.use { assertEquals("made up", it.readBytes().toString(Charsets.UTF_8)) }
    }
}
