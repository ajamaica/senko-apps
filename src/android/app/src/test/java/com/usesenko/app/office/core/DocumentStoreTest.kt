package com.usesenko.app.office.core

import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume
import org.junit.Before
import org.junit.Test
import java.io.File

/** Mirror of iOS DocumentStoreTests. */
class DocumentStoreTest {
    private lateinit var parent: File
    private lateinit var store: DocumentStore
    private lateinit var template: ByteArray

    @Before fun setUp() {
        parent = OfficeFixtures.temporaryDirectory()
        store = DocumentStore(File(parent, "Documents"))
        template = OfficeFixtures.template("blank").readBytes()
    }

    @After fun tearDown() {
        parent.deleteRecursively()
    }

    @Test fun listCreatesTheFolderAndShowsOnlyDocxNewestFirst() {
        assertEquals(emptyList<DocSummary>(), store.list())
        val a = store.create("Alpha", template)
        val b = store.create("Beta", template)
        File(store.root, "notes.txt").writeText("x")
        File(store.root, ".Alpha.docx.1234.tmp").writeText("x")
        a.setLastModified(2_000_000)
        b.setLastModified(1_000_000)
        assertEquals(listOf("Alpha", "Beta"), store.list().map { it.title })
        b.setLastModified(3_000_000)
        assertEquals(listOf("Beta", "Alpha"), store.list().map { it.title })
    }

    @Test fun createUsesTheTemplateAndPicksUniqueNames() {
        val first = store.create("Report", template)
        val second = store.create("report", template)
        val third = store.create("Report", template)
        assertEquals(listOf("Report.docx", "report 2.docx", "Report 3.docx"), listOf(first, second, third).map { it.name })
        assertArrayEquals(template, first.readBytes())
    }

    @Test fun titlesAreSanitized() {
        assertEquals("a-b-c-d-e", DocumentStore.sanitized("  a/b:c\\d\u0001e  "))
        assertEquals("hidden", DocumentStore.sanitized("..hidden"))
        assertEquals("Notes", DocumentStore.sanitized("Notes.docx"))
        assertEquals("Untitled", DocumentStore.sanitized("   "))
        assertEquals(120, DocumentStore.sanitized("x".repeat(300)).length)
        val emoji = DocumentStore.sanitized("\uD83D\uDE00".repeat(130))
        assertEquals(50, emoji.codePointCount(0, emoji.length))
    }

    /** The same table runs on iOS (DocumentStoreTests.testTitlesMatchTheSharedTable). */
    @Test fun titlesMatchTheSharedTable() {
        val cases = listOf(
            ".. .notes" to "notes",
            "\u00A0Report\u3000" to "Report",
            "\u0085x" to "-x",
            ".\u2028abc" to "-abc",
            "a\u2029b" to "a-b",
            "Notes.DOCX " to "Notes",
            "\t" to "-",
        )
        for ((input, expected) in cases) assertEquals(input, expected, DocumentStore.sanitized(input))
        val cjk = DocumentStore.sanitized("\u6771".repeat(120))
        assertEquals(66, cjk.codePointCount(0, cjk.length))
        assertEquals(198, cjk.toByteArray(Charsets.UTF_8).size)
    }

    @Test fun caseOnlyRenameKeepsTheName() {
        val file = store.create("report", template)
        val renamed = store.rename(file, "Report")
        assertEquals("Report.docx", renamed.name)
        assertEquals(listOf("Report"), store.list().map { it.title })
    }

    @Test fun copiesAndImportsAreDatedNowAndListedFirst() {
        val old = store.create("Old", template)
        old.setLastModified(1_000_000)
        val copy = store.duplicate(old)
        val imported = store.importCopy(OfficeFixtures.fixture("01-plain.docx"))
        val list = store.list()
        assertEquals(old.name, list.last().file.name)
        assertEquals(setOf(copy.name, imported.name), list.take(2).map { it.file.name }.toSet())
        assertTrue(list[0].modifiedMs > 100_000_000)
    }

    @Test fun foldersNamedLikeDocumentsAreNotListed() {
        store.list()
        File(store.root, "folder.docx").mkdirs()
        assertEquals(emptyList<DocSummary>(), store.list())
    }

    @Test fun failedCreateLeavesNothingBehind() {
        store.list()
        store.root.setWritable(false)
        try {
            // Root ignores permissions; skip rather than fail there.
            Assume.assumeFalse(runCatching { File(store.root, ".probe").createNewFile() }.getOrDefault(false))
            assertThrows(Exception::class.java) { store.create("Nope", template) }
        } finally {
            store.root.setWritable(true)
        }
        assertArrayEquals(emptyArray<String>(), store.root.list())
    }

    @Test fun renameDuplicateAndDelete() {
        val file = store.create("Draft", template)
        val renamed = store.rename(file, "Final")
        assertEquals("Final.docx", renamed.name)
        assertFalse(file.exists())
        assertEquals(renamed, store.rename(renamed, "Final"))
        val copy = store.duplicate(renamed)
        assertEquals("Final copy.docx", copy.name)
        assertArrayEquals(renamed.readBytes(), copy.readBytes())
        store.delete(renamed)
        assertEquals(listOf("Final copy"), store.list().map { it.title })
    }

    /** The caller opened the file in WordCraft first (OfficeDocumentsModel.importDocument); the store copies it in. */
    @Test fun importCopiesTheDocumentUnderAUniqueName() {
        val imported = store.importCopy(OfficeFixtures.fixture("03-paragraph-props.docx"))
        assertEquals("03-paragraph-props.docx", imported.name)
        assertEquals("03-paragraph-props 2.docx", store.importCopy(OfficeFixtures.fixture("03-paragraph-props.docx")).name)
        assertArrayEquals(OfficeFixtures.fixture("03-paragraph-props.docx").readBytes(), imported.readBytes())
        assertEquals(2, store.list().size)
    }

    @Test fun renameToATitleThatResolvesToItselfKeepsTheFile() {
        val store = DocumentStore(File(OfficeFixtures.temporaryDirectory(), "Documents"))
        val template = OfficeFixtures.template("blank").readBytes()
        store.create("Report", template)
        val second = store.create("Report", template)
        assertEquals("Report 2.docx", second.name)
        assertEquals(second, store.rename(second, "Report"))
        assertTrue(second.exists())
        assertEquals(listOf("Report", "Report 2"), store.list().map { it.title }.sorted())
    }

    // Spreadsheets (Senko Sheets R2) share the folder and the naming rules.

    @Test fun theSheetsListShowsOnlyXlsxXlsmAndCsvNewestFirst() {
        val a = store.create("Budget", byteArrayOf(1), "xlsx")
        val b = store.create("Macros", byteArrayOf(2), "xlsm")
        val c = store.create("Export", byteArrayOf(3), "csv")
        store.create("Letter", template)
        File(store.root, "old.doc").writeText("x")
        File(store.root, ".Budget.xlsx.tmp").writeText("x")
        File(store.root, "Folder.xlsx").mkdirs()
        a.setLastModified(3_000_000)
        b.setLastModified(2_000_000)
        c.setLastModified(1_000_000)
        assertEquals(listOf("Budget.xlsx", "Macros.xlsm", "Export.csv"), store.listSheets().map { it.file.name })
        assertEquals(listOf("Letter"), store.list().map { it.title })
    }

    @Test fun newSpreadsheetsAreNamedSpreadsheetThenNumbered() {
        assertEquals("Spreadsheet.xlsx", store.create("Spreadsheet", byteArrayOf(1), "xlsx").name)
        assertEquals("Spreadsheet 2.xlsx", store.create("Spreadsheet", byteArrayOf(1), "xlsx").name)
        // Case-insensitive, and a document of the same title doesn't take a spreadsheet's name.
        File(store.root, "spreadsheet 3.XLSX").writeText("x")
        store.create("Spreadsheet", template)
        assertEquals("Spreadsheet 4.xlsx", store.create("Spreadsheet", byteArrayOf(1), "xlsx").name)
        assertEquals("Notes", DocumentStore.sanitized("Notes.xlsx", "xlsx"))
        assertEquals("Notes.xlsx", DocumentStore.sanitized("Notes.xlsx"))
    }

    @Test fun renameAndDuplicateKeepASpreadsheetsExtension() {
        val csv = store.create("Data", byteArrayOf(9), "csv")
        val renamed = store.rename(csv, "Q3 Data")
        assertEquals("Q3 Data.csv", renamed.name)
        assertEquals("Q3 Data copy.csv", store.duplicate(renamed).name)
        val xlsm = store.create("Macros", byteArrayOf(1), "xlsm")
        assertEquals("Tools.xlsm", store.rename(xlsm, "Tools.xlsm").name)
    }

    @Test fun overwriteReplacesTheBytesAndLeavesNoTemporaryFile() {
        val file = store.create("Budget", byteArrayOf(1, 2), "xlsx")
        store.overwrite(file, byteArrayOf(3, 4, 5))
        assertArrayEquals(byteArrayOf(3, 4, 5), file.readBytes())
        assertEquals(listOf("Budget.xlsx"), store.root.list()!!.toList())
    }

    @Test fun importCheckedCopiesUnderAUniqueName() {
        store.create("Budget", byteArrayOf(1), "xlsx")
        val source = File(parent, "Budget.xlsx").apply { writeBytes(byteArrayOf(7)) }
        val imported = store.importChecked(source, "xlsx")
        assertEquals("Budget 2.xlsx", imported.name)
        assertArrayEquals(byteArrayOf(7), imported.readBytes())
    }
}
