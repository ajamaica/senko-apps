package com.usesenko.app.office.docs.ask

import com.usesenko.app.office.core.OfficeDocumentId
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Docs in the chat list (phase 5 Task 6; iOS twin DocsAskPanelTests' catalog row): a "docs" row opens its document by id,
 * renamed or not, with the panel; a deleted document returns false so the row opens as a plain chat; a copy never answers
 * for the original; the stub tool is Docs' own. Review Focus 5. Runs on real extended attributes (DocsDocumentIdTest's
 * NIO seam).
 */
class DocsEditorDocumentsTest {
    private val folder = kotlin.io.path.createTempDirectory("docs-catalog").toFile()

    @Before fun setUp() {
        OfficeDocumentId.attributes = DocsDocumentIdTest.NioAttributes
    }

    @After fun cleanUp() {
        OfficeDocumentId.attributes = OfficeDocumentId.OsAttributes
        folder.deleteRecursively()
        EditorDocumentCatalog.reset()
    }

    private fun document(name: String): File = File(folder, "$name.docx").apply { writeText("document") }

    @Test fun aRowOpensItsDocumentWithThePanel() {
        val file = document("Agenda")
        val id = DocsDocumentId.id(file)
        val opened = mutableListOf<File>()
        assertTrue(DocsEditorDocuments.open(DocumentRef("docs", id, "Agenda"), folder) { opened += it })
        assertEquals("OfficeEditorActivity gets the file (and the ask extra)", listOf(file), opened)
    }

    @Test fun aRenamedDocumentStillOpens() {
        val id = DocsDocumentId.id(document("Agenda"))
        val renamed = File(folder, "Agenda for Monday.docx")
        assertTrue(File(folder, "Agenda.docx").renameTo(renamed))
        val opened = mutableListOf<File>()
        assertTrue("the row's old name doesn't matter", DocsEditorDocuments.open(DocumentRef("docs", id, "Agenda"), folder) { opened += it })
        assertEquals(listOf(renamed), opened)
    }

    @Test fun aDeletedDocumentReturnsFalse() {
        val file = document("Gone")
        val id = DocsDocumentId.id(file)
        file.delete()
        val opened = mutableListOf<File>()
        assertFalse(DocsEditorDocuments.open(DocumentRef("docs", id, "Gone"), folder) { opened += it })
        assertTrue("nothing opens", opened.isEmpty())
    }

    /** R7 fix 2: the document is already open in an editor, so the row starts no second one (two editors on one file). */
    @Test fun anOpenDocumentStartsNoSecondEditor() {
        val file = document("Open")
        val id = DocsDocumentId.id(file)
        val asked = mutableListOf<File>()
        assertTrue("the row counts as handled", DocsEditorDocuments.open(DocumentRef("docs", id, "Open"), folder,
            alreadyOpen = { asked += it; true }) { error("a second editor started") })
        assertEquals(listOf(file), asked)
    }

    @Test fun anotherKindIsntDocs() {
        val id = DocsDocumentId.id(document("Notes"))
        assertFalse(DocsEditorDocuments.open(DocumentRef("sheets", id, "Notes"), folder) { error("never") })
    }

    @Test fun theCatalogListsDocsToolWhileTheFileIsClosed() {
        EditorDocumentCatalog.reset()
        EditorDocumentCatalog.register(DocsEditorDocuments.KIND, listOf(DocsAsk.TOOL)) { _, _ -> false }
        assertEquals(listOf(DocsAsk.TOOL_NAME), EditorDocumentCatalog.stubTools("docs").map { it.name })
    }
}
