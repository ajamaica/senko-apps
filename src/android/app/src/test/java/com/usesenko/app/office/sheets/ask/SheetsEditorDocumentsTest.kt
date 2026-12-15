package com.usesenko.app.office.sheets.ask

import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Sheets in the chat list (phase 3 Task 10; iOS twin SheetsAskPanelTests' catalog cases): a "sheets" row opens its
 * spreadsheet by id, renamed or not, with the panel; a deleted spreadsheet returns false so the row opens as a plain chat;
 * the stub tool is Sheets' own. Runs on the host's real extended attributes (SheetsEditorHostTest's NIO seam), with the
 * name-derived id where the storage has none.
 */
class SheetsEditorDocumentsTest {
    private val folder = kotlin.io.path.createTempDirectory("sheets-docs").toFile()

    @Before fun setUp() {
        SheetsDocumentId.attributes = SheetsEditorHostTest.NioAttributes
    }

    @After fun cleanUp() {
        SheetsDocumentId.attributes = SheetsDocumentId.OsAttributes
        folder.deleteRecursively()
        EditorDocumentCatalog.reset()
    }

    private fun sheet(name: String): File = File(folder, "$name.xlsx").apply { writeText("sheet") }

    @Test fun aRowOpensItsSpreadsheetWithThePanel() {
        val file = sheet("Budget")
        val id = SheetsDocumentId.id(file)
        val opened = mutableListOf<File>()
        assertTrue(SheetsEditorDocuments.open(DocumentRef("sheets", id, "Budget"), folder) { opened += it })
        assertEquals("SheetsActivity gets the file (and the ask extra)", listOf(file), opened)
    }

    @Test fun theSpreadsheetIsFoundByItsIdNotItsName() {
        val id = SheetsDocumentId.id(sheet("Budget"))
        val renamed = File(folder, "Budget 2027.xlsx")
        assertTrue(File(folder, "Budget.xlsx").renameTo(renamed))
        val opened = mutableListOf<File>()
        assertTrue("the row's old name doesn't matter", SheetsEditorDocuments.open(DocumentRef("sheets", id, "Budget"), folder) { opened += it })
        assertEquals(listOf(renamed), opened)
    }

    @Test fun aDeletedSpreadsheetReturnsFalse() {
        val file = sheet("Gone")
        val id = SheetsDocumentId.id(file)
        file.delete()
        val opened = mutableListOf<File>()
        assertFalse(SheetsEditorDocuments.open(DocumentRef("sheets", id, "Gone"), folder) { opened += it })
        assertTrue("nothing opens", opened.isEmpty())
    }

    @Test fun anotherKindIsntSheets() {
        val id = SheetsDocumentId.id(sheet("Book"))
        assertFalse(SheetsEditorDocuments.open(DocumentRef("slides", id, "Book"), folder) { error("never") })
    }

    @Test fun storageWithoutAttributesFindsTheFileByItsName() {
        SheetsDocumentId.attributes = SheetsEditorHostTest.NoAttributes
        val file = sheet("Plain")
        val id = SheetsDocumentId.id(file)
        assertEquals(SheetsDocumentId.nameId(file), id)
        val opened = mutableListOf<File>()
        assertTrue(SheetsEditorDocuments.open(DocumentRef("sheets", id, "Plain"), folder) { opened += it })
        assertEquals(listOf(file), opened)
    }

    @Test fun theCatalogListsSheetsToolWhileTheFileIsClosed() {
        EditorDocumentCatalog.reset()
        EditorDocumentCatalog.register(SheetsEditorDocuments.KIND, listOf(SheetsAsk.TOOL)) { _, _ -> false }
        assertEquals(listOf(SheetsAsk.TOOL_NAME), EditorDocumentCatalog.stubTools("sheets").map { it.name })
    }

    /** Moved from the old SheetsAskModelTest: the tool call's `senko-sheets` arguments are iOS's. */
    @Test fun argumentsAreIosOnes() {
        assertEquals(listOf("outline", "B.xlsx"), SheetsAsk.arguments(JSONObject().put("action", "outline"), "B.xlsx"))
        assertEquals(listOf("read", "B.xlsx", "--sheet", "Q3"), SheetsAsk.arguments(JSONObject().put("action", "read").put("sheet", "Q3").put("range", ""), "B.xlsx"))
        assertEquals(listOf("edit", "B.xlsx", "--commands", "[]"), SheetsAsk.arguments(JSONObject().put("action", "edit").put("commands", JSONArray()), "B.xlsx"))
        assertEquals(listOf("edit", "B.xlsx"), SheetsAsk.arguments(JSONObject().put("action", "edit"), "B.xlsx"))
        assertNull(SheetsAsk.arguments(JSONObject().put("action", "delete"), "B.xlsx"))
    }
}
