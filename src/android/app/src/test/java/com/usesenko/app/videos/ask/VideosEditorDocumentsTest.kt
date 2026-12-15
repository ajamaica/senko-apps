package com.usesenko.app.videos.ask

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
 * Videos in the chat list (phase 4 Task 9, Review Focus 5; iOS twin VideosAskPanelTests' catalog cases): a "videos" row
 * opens its project by id (the project folder's name), renamed or not, with the panel; a deleted project, a bad id or
 * another kind returns false so the row opens as a plain chat; the stub tool is senko_videos.
 */
class VideosEditorDocumentsTest {
    private val library = kotlin.io.path.createTempDirectory("videos-docs").toFile()

    @After fun cleanUp() {
        library.deleteRecursively()
        EditorDocumentCatalog.reset()
    }

    /** A project as the Videos library keeps it: `<id>/project.fcproj` (its name lives inside). */
    private fun project(id: UUID = UUID.randomUUID()): UUID {
        File(library, id.toString()).mkdirs()
        File(File(library, id.toString()), "project.fcproj").writeText("{\"name\":\"Trip\"}")
        return id
    }

    @Test fun aRowOpensItsProjectWithThePanel() {
        val id = project()
        val opened = mutableListOf<UUID>()
        assertTrue(VideosEditorDocuments.open(DocumentRef("videos", id.toString(), "Trip"), library) { opened += it })
        assertEquals("VideosActivity gets the project's id (and the ask extra)", listOf(id), opened)
    }

    @Test fun aRenamedProjectStillOpens() {
        val id = project()
        File(File(library, id.toString()), "project.fcproj").writeText("{\"name\":\"Sunset\"}")
        val opened = mutableListOf<UUID>()
        assertTrue("the row's old name doesn't matter", VideosEditorDocuments.open(DocumentRef("videos", id.toString(), "Trip"), library) { opened += it })
        assertEquals(listOf(id), opened)
        assertEquals(File(library, id.toString()), VideosEditorDocuments.find(library, id))
    }

    @Test fun anUppercaseIdStillOpens() {
        val id = project()
        val opened = mutableListOf<UUID>()
        assertTrue(VideosEditorDocuments.open(DocumentRef("videos", id.toString().uppercase(), "Trip"), library) { opened += it })
        assertEquals(listOf(id), opened)
    }

    @Test fun aDeletedProjectReturnsFalse() {
        val id = project()
        File(library, id.toString()).deleteRecursively()
        val opened = mutableListOf<UUID>()
        assertFalse(VideosEditorDocuments.open(DocumentRef("videos", id.toString(), "Trip"), library) { opened += it })
        assertTrue("nothing opens", opened.isEmpty())
        assertNull(VideosEditorDocuments.find(library, id))
    }

    @Test fun aBadIdAnotherKindOrAFolderWithNoProjectReturnsFalse() {
        val id = project()
        assertFalse(VideosEditorDocuments.open(DocumentRef("videos", "not-a-uuid", "Trip"), library) { error("never") })
        assertFalse(VideosEditorDocuments.open(DocumentRef("photos", id.toString(), "Trip"), library) { error("never") })
        val empty = UUID.randomUUID().also { File(library, it.toString()).mkdirs() }
        assertFalse("a folder with no project file", VideosEditorDocuments.open(DocumentRef("videos", empty.toString(), "Trip"), library) { error("never") })
    }

    @Test fun theCatalogListsSenkoVideosWhileTheProjectIsClosed() {
        EditorDocumentCatalog.reset()
        EditorDocumentCatalog.register(VideosEditorDocuments.KIND, listOf(VideosAsk.TOOL)) { _, _ -> false }
        assertEquals(listOf(VideosAsk.TOOL_NAME), EditorDocumentCatalog.stubTools("videos").map { it.name })
    }
}
