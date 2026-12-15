package com.usesenko.app.office.ui

import com.usesenko.app.office.core.DocSummary
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.docs.core.DocsEngine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Test
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** The Documents screen's actions against a temporary folder, with the native WordCraft engine faked.
 *
 * The fake reads a shared fixture as its pinned Markdown (wordcraft/ai/export) and refuses the legacy file as
 * wordcraft/cases.json says. iOS mirror: OfficeDocumentsModelTests.swift.
 */
class OfficeDocumentsModelTest {
    private val root = OfficeFixtures.temporaryDirectory()

    private val wordcraftMarkdown: (File) -> String = { file ->
        file.readBytes()
        if (file.name == "19-legacy-word.docx") throw DocsEngine.BridgeException(1, "unsupported", "format")
        OfficeFixtures.url("wordcraft/ai/export/${file.nameWithoutExtension}.md").takeIf { it.isFile }?.readText() ?: ""
    }

    private val model = OfficeDocumentsModel(
        DocumentStore(File(root, "Documents")),
        { name -> OfficeFixtures.template(name).readBytes() },
        File(root, "exports"),
        readMarkdown = wordcraftMarkdown,
    )

    private fun template(id: String) = OfficeDocumentsModel.TEMPLATES.first { it.id == id }

    @Test fun createNamesBlankDocumentsUntitledAndListsThem() {
        val blank = model.create(template("blank"))
        val letter = model.create(template("letter"))
        assertEquals("Untitled.docx", blank?.name)
        assertEquals("Letter.docx", letter?.name)
        assertEquals(setOf("Untitled", "Letter"), model.documents.map { it.title }.toSet())
    }

    @Test fun renameDuplicateAndDeleteUpdateTheList() {
        val file = model.create(template("report")) ?: error("no file")
        model.rename(file, "Q3 Report")
        assertEquals(listOf("Q3 Report"), model.documents.map { it.title })
        model.duplicate(model.documents.single())
        assertEquals(setOf("Q3 Report", "Q3 Report copy"), model.documents.map { it.title }.toSet())
        model.documents.forEach(model::delete)
        assertEquals(emptyList<String>(), model.documents.map { it.title })
        assertNull(model.errorMessage)
    }

    @Test fun aLegacyWordFileIsRejectedWithAPlainMessage() {
        assertNull(model.importDocument(OfficeFixtures.edge("19-legacy-word.docx")))
        assertEquals(OfficeDocumentsModel.UNSUPPORTED_MESSAGE, model.errorMessage)
        assertEquals(emptyList<String>(), model.documents.map { it.title })
    }

    @Test fun importCopiesAWordDocument() {
        val file = model.importDocument(OfficeFixtures.fixture("03-paragraph-props.docx"))
        assertEquals("03-paragraph-props.docx", file?.name)
        assertEquals(listOf("03-paragraph-props"), model.documents.map { it.title })
    }

    @Test fun markdownExportIsWordCraftsMarkdownInItsOwnFolder() {
        val file = model.importDocument(OfficeFixtures.fixture("06-table.docx")) ?: error("no file")
        val export = model.markdownExport(model.documents.single { it.file == file }) ?: error("no export")
        assertEquals("06-table.md", export.name)
        assertEquals(OfficeFixtures.url("wordcraft/ai/export/06-table.md").readText(), export.readText())
        assertEquals("exports", export.parentFile?.parentFile?.name)
    }

    @Test fun anUnexpectedFailureBecomesAGenericMessage() {
        // Renaming a file that isn't there throws NoSuchFileException, whose message is the path.
        model.rename(File(root, "nowhere.docx"), "Something")
        assertEquals(OfficeDocumentsModel.GENERIC_MESSAGE, model.errorMessage)
    }

    @Test fun aMissingImportSaysItIsNotAWordDocument() {
        assertNull(model.importDocument(File(root, "nowhere.docx")))
        assertEquals(OfficeDocumentsModel.NOT_WORD_MESSAGE, model.errorMessage)
    }

    @Test fun runningOutOfMemoryBecomesTheUnsupportedMessage() {
        val greedy = OfficeDocumentsModel(
            DocumentStore(File(root, "Documents")),
            { throw OutOfMemoryError() },
            File(root, "exports"),
        )
        assertNull(greedy.create(template("letter")))
        assertEquals(OfficeDocumentsModel.UNSUPPORTED_MESSAGE, greedy.errorMessage)
    }

    @Test fun aSlowRefreshCannotBringBackADeletedDocument() = runBlocking {
        // A listing that, once armed, reads the folder and then stalls until released,
        // like a slow refresh that already holds the old list.
        val store = DocumentStore(File(root, "Documents"))
        val stall = AtomicBoolean(false)
        val listed = CountDownLatch(1)
        val release = CountDownLatch(1)
        val slowModel = OfficeDocumentsModel(
            store,
            { name -> OfficeFixtures.template(name).readBytes() },
            File(root, "exports"),
            listDocuments = {
                val documents = store.list()
                if (stall.getAndSet(false)) {
                    listed.countDown()
                    release.await(5, TimeUnit.SECONDS)
                }
                documents
            },
        )
        slowModel.create(template("letter")) ?: error("no file")
        val document: DocSummary = slowModel.documents.single()

        stall.set(true)
        val refresh = launch(Dispatchers.Default) { slowModel.serial { refresh() } }
        assertTrue(listed.await(5, TimeUnit.SECONDS))
        val delete = launch(Dispatchers.Default) { slowModel.serial { delete(document) } }
        delay(200) // Without the lane, the delete finishes here, before the stale refresh lands.
        release.countDown()
        refresh.join()
        delete.join()

        assertEquals(emptyList<String>(), slowModel.documents.map { it.title })
        assertNull(slowModel.errorMessage)
    }

    /** New Spreadsheet (Senko Sheets R2): a blank workbook named "Spreadsheet", in the Sheets list only. */
    @Test fun newSpreadsheetsListUnderSheetsWithUniqueNames() {
        val sheets = OfficeDocumentsModel(
            DocumentStore(File(root, "Sheets")),
            { name -> OfficeFixtures.template(name).readBytes() },
            File(root, "exports"),
            newWorkbook = { byteArrayOf(0x50, 0x4B, 3, 4) },
        )
        val first = sheets.createSheet()
        val second = sheets.createSheet()
        assertEquals("Spreadsheet.xlsx", first?.name)
        assertEquals("Spreadsheet 2.xlsx", second?.name)
        assertEquals(setOf("Spreadsheet", "Spreadsheet 2"), sheets.sheets.map { it.title }.toSet())
        assertEquals(emptyList<DocSummary>(), sheets.documents)
        sheets.rename(first!!, "Budget")
        assertEquals(setOf("Budget", "Spreadsheet 2"), sheets.sheets.map { it.title }.toSet())
        sheets.sheets.forEach(sheets::delete)
        assertEquals(emptyList<DocSummary>(), sheets.sheets)
        assertNull(sheets.errorMessage)
    }

    @Test fun aFailingNewWorkbookShowsAnErrorAndAddsNothing() {
        val sheets = OfficeDocumentsModel(
            DocumentStore(File(root, "Broken")),
            { name -> OfficeFixtures.template(name).readBytes() },
            File(root, "exports"),
            newWorkbook = { throw IllegalStateException("no engine") },
        )
        assertNull(sheets.createSheet())
        assertEquals(OfficeDocumentsModel.GENERIC_MESSAGE, sheets.errorMessage)
        assertEquals(emptyList<DocSummary>(), sheets.sheets)
    }
}
