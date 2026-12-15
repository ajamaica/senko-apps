package com.usesenko.app.images.ask

import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.UUID

/**
 * Photos in the chat list (phase 4 Task 7, Review Focus 5; iOS twin ImagesAskPanelTests' catalog cases): a "photos" row
 * opens its image by project id (the `.pcraft` file name), renamed or not, with the panel; a deleted image, a bad id or
 * another kind returns false so the row opens as a plain chat; the stub tools are Photos' own.
 */
class ImagesEditorDocumentsTest {
    private val folder = kotlin.io.path.createTempDirectory("images-docs").toFile()

    @After fun cleanUp() {
        folder.deleteRecursively()
        EditorDocumentCatalog.reset()
    }

    /** An image as ImagesStore keeps it: `<id>.pcraft` and its title beside it. */
    private fun image(title: String, id: UUID = UUID.randomUUID()): UUID {
        File(folder, "$id.pcraft").writeText("pcraft")
        File(folder, "$id.title").writeText(title)
        return id
    }

    @Test fun aRowOpensItsImageWithThePanel() {
        val id = image("Beach")
        val opened = mutableListOf<UUID>()
        assertTrue(ImagesEditorDocuments.open(DocumentRef("photos", id.toString(), "Beach"), folder) { opened += it })
        assertEquals("ImagesActivity gets the image's id (and the ask extra)", listOf(id), opened)
    }

    @Test fun aRenamedImageStillOpens() {
        val id = image("Beach")
        File(folder, "$id.title").writeText("Sunset")
        val opened = mutableListOf<UUID>()
        assertTrue("the row's old name doesn't matter", ImagesEditorDocuments.open(DocumentRef("photos", id.toString(), "Beach"), folder) { opened += it })
        assertEquals(listOf(id), opened)
        assertEquals(File(folder, "$id.pcraft"), ImagesEditorDocuments.find(folder, id))
    }

    @Test fun anUppercaseIdStillOpens() {
        val id = image("Beach")
        val opened = mutableListOf<UUID>()
        assertTrue(ImagesEditorDocuments.open(DocumentRef("photos", id.toString().uppercase(), "Beach"), folder) { opened += it })
        assertEquals(listOf(id), opened)
    }

    @Test fun aDeletedImageReturnsFalse() {
        val id = image("Gone")
        File(folder, "$id.pcraft").delete()
        val opened = mutableListOf<UUID>()
        assertFalse(ImagesEditorDocuments.open(DocumentRef("photos", id.toString(), "Gone"), folder) { opened += it })
        assertTrue("nothing opens", opened.isEmpty())
        assertNull(ImagesEditorDocuments.find(folder, id))
    }

    @Test fun aBadIdOrAnotherKindReturnsFalse() {
        val id = image("Beach")
        assertFalse(ImagesEditorDocuments.open(DocumentRef("photos", "not-a-uuid", "Beach"), folder) { error("never") })
        assertFalse(ImagesEditorDocuments.open(DocumentRef("slides", id.toString(), "Beach"), folder) { error("never") })
        File(folder, "${UUID.randomUUID()}.pcraft").mkdir()
        assertNull("a folder isn't an image", folder.listFiles()!!.filter { it.isDirectory }.firstNotNullOfOrNull {
            ImagesEditorDocuments.find(folder, UUID.fromString(it.name.removeSuffix(".pcraft")))
        })
    }

    @Test fun theCatalogListsPhotosToolsWhileTheImageIsClosed() {
        EditorDocumentCatalog.reset()
        EditorDocumentCatalog.register(ImagesEditorDocuments.KIND, listOf(ImagesAsk.TOOL, ImagesAsk.PICTURE_TOOL)) { _, _ -> false }
        assertEquals(listOf(ImagesAsk.TOOL_NAME, ImagesAsk.PICTURE_TOOL_NAME), EditorDocumentCatalog.stubTools("photos").map { it.name })
    }
}
