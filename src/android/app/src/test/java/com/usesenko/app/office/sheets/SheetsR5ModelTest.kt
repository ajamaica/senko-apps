package com.usesenko.app.office.sheets

import com.usesenko.app.R
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.core.OfficeShortcuts.SheetCommand
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetWarning
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * R5 wave 1 in the Sheets model, against [FakeSheetsSession]: Fill › Series… (U-3, the command, the grown range), the
 * PDF for Export and Print, the ribbon's on state, CSV and TSV files, and which held keys repeat.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsR5ModelTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val store = DocumentStore(File(root, "Documents"))

    @After fun tearDown() {
        Dispatchers.resetMain()
        root.deleteRecursively()
    }

    private fun TestScope.opened(fake: FakeSheetsSession, name: String = "Budget.xlsx"): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create(name.substringBeforeLast('.'), byteArrayOf(1), name.substringAfterLast('.'))
        return SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" })
    }

    private fun TestScope.settle() {
        repeat(3) {
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
    }

    private val charts = SheetWarning("charts", "chart formatting is not fully supported", SheetWarning.Effect.DROPPED, summary = "Chart formatting")

    // Fill › Series…

    /** The context menu offers Series… on an editable file, enabled by `edit.fillSeries`; the Data tab has it too. */
    @Test fun seriesIsInTheMenuAndTheDataTab() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        val item = model.menuItems.single { it.action == SheetAction.FILL_SERIES }
        assertTrue(item.enabled)
        assertTrue(SheetRibbon.Tool.FILL_SERIES in SheetRibbon.TABS.getValue(SheetRibbon.Tab.DATA).toMap().getValue(SheetRibbon.Group.FILL))
        fake.missing = setOf("edit.fillSeries")
        model.perform(SheetAction.CLEAR) // any change reads SS_COMMANDS again
        settle()
        assertFalse(model.menuItems.single { it.action == SheetAction.FILL_SERIES }.enabled)
    }

    /** A range fills as one `edit.fillSeries` (one undo step) with the dialog's choices; the selection stays. */
    @Test fun aRangeFillsAsASeries() = runTest {
        val fake = FakeSheetsSession().apply { cells["A1"] = "1" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(0, 0)
        model.extendTo(3, 0)
        settle()
        model.perform(SheetAction.FILL_SERIES)
        assertTrue(model.seriesOpen)
        assertNull(model.fillSeries(SheetFillSeries.Options(SheetFillSeries.Direction.COLUMNS, step = 2.0)))
        settle()
        val sent = fake.sent("edit.fillSeries").single()
        assertEquals("A1:A4", sent.getString("range"))
        assertEquals("columns", sent.getString("direction"))
        assertEquals("linear", sent.getString("type"))
        assertEquals(2.0, sent.getDouble("step"), 0.0)
        assertEquals(SheetRange(0, 0, 4, 1), model.selection.range)
        assertTrue(model.canUndo)
    }

    /** One cell grows to the stop value (Excel's rule), and the filled range is selected; without a stop it says so. */
    @Test fun oneCellFillsToTheStop() = runTest {
        val fake = FakeSheetsSession().apply { cells["B2"] = "5" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(1, 1)
        settle()
        assertEquals(5.0, model.cellValue)
        assertEquals(SheetFillSeries.Problem.NEEDS_STOP, model.fillSeries(SheetFillSeries.Options(SheetFillSeries.Direction.COLUMNS)))
        settle()
        assertTrue("nothing sent", fake.sent("edit.fillSeries").isEmpty())

        assertNull(model.fillSeries(SheetFillSeries.Options(SheetFillSeries.Direction.COLUMNS, step = 5.0, stop = 25.0)))
        settle()
        val sent = fake.sent("edit.fillSeries").single()
        assertEquals("5, 10, 15, 20, 25", "B2:B6", sent.getString("range"))
        assertEquals(25.0, sent.getDouble("stop"), 0.0)
        assertEquals(SheetRange(1, 1, 5, 1), model.selection.range)
    }

    /**
     * R5c review M5 and I3: one row filled down reads each column's own first value (`sheet.read`), grows to the longest
     * column's series, and selects exactly that.
     */
    @Test fun oneRowFillsDownFromEachColumnsStart() = runTest {
        val fake = FakeSheetsSession().apply { cells["A1"] = "8"; cells["B1"] = "1" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(0, 0)
        model.extendTo(0, 1)
        settle()
        assertNull(model.fillSeries(SheetFillSeries.Options(SheetFillSeries.Direction.COLUMNS, stop = 10.0)))
        settle()
        assertEquals("A1:B1", fake.sent("sheet.read").single().getString("range"))
        assertEquals("B's 1 to 10 sets the length", "A1:B10", fake.sent("edit.fillSeries").single().getString("range"))
        assertEquals(SheetRange(0, 0, 10, 2), model.selection.range)
    }

    /** U-3: Series… on a file whose save drops content asks first; Cancel opens nothing, Keep Editing opens the dialog. */
    @Test fun seriesAsksU3BeforeTheDialog() = runTest {
        val fake = FakeSheetsSession().apply { openWarnings = listOf(charts) }
        val model = opened(fake, "Report.xlsx")
        model.load()
        settle()
        model.perform(SheetAction.FILL_SERIES)
        assertTrue(model.prompting)
        assertFalse(model.seriesOpen)
        model.cancelPrompt()
        assertFalse(model.seriesOpen)
        model.perform(SheetAction.FILL_SERIES)
        model.keepEditing()
        assertTrue(model.seriesOpen)
    }

    // Export as PDF and Print

    /** The PDF is `SS_SAVE_AS pdf` of the whole workbook, after the draft is committed. */
    @Test fun thePdfIsTheEnginesWholeWorkbook() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        model.beginEdit("42")
        val bytes = model.pdf()
        assertNotNull(bytes)
        assertTrue(SheetsExport.isPdf(bytes!!))
        assertEquals("the draft went in first", "42", fake.cells["A1"])
        assertEquals("pdf", fake.formats.last())
        assertFalse(model.exporting)
    }

    @Test fun aFailedPdfSaysSo() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        fake.failSave = true
        assertNull(model.pdf())
        assertEquals(R.string.sheets_export_failed, model.alert?.title)
        assertFalse(model.exporting)
    }

    @Test fun pdfFilesAreNamedAfterTheSpreadsheet() {
        assertTrue(SheetsExport.isPdf("%PDF-1.7".toByteArray()))
        assertFalse(SheetsExport.isPdf("PK\u0003\u0004".toByteArray()))
        assertFalse(SheetsExport.isPdf(ByteArray(0)))
        assertEquals("Budget.pdf", SheetsExport.pdfName(File("/x/Budget.xlsx")))
        assertEquals("Q3 - plan.pdf", SheetsExport.pdfName(File("/x/Q3 - plan.csv")))
        val written = SheetsExport.write(File(root, "share"), "Budget.pdf", "%PDF-1.7".toByteArray())
        assertEquals("Budget.pdf", written.name)
        val again = SheetsExport.write(File(root, "share"), "Budget.pdf", "%PDF-1.7".toByteArray())
        assertTrue("each export has its own folder", written.parentFile != again.parentFile && written.exists())
    }

    // The ribbon's on state

    @Test fun underlineAndAlignShowWhenOneOfTheirTogglesIsOn() {
        assertFalse(SheetRibbon.underlineOn(SheetCellFormat()))
        assertTrue(SheetRibbon.underlineOn(SheetCellFormat(underline = true)))
        assertTrue("strikethrough lives in the same menu", SheetRibbon.underlineOn(SheetCellFormat(strike = true)))
        assertFalse(SheetRibbon.alignOn(SheetCellFormat(horizontal = SheetCellFormat.Horizontal.CENTER)))
        assertTrue(SheetRibbon.alignOn(SheetCellFormat(wrap = true)))
    }

    // CSV and TSV

    @Test fun tsvFilesOpenAndSaveAsTsv() {
        assertEquals("tsv", SheetFiles.extension("Data.TSV"))
        assertTrue(SheetFiles.isSheet("Data.tsv"))
        assertEquals("tsv", SheetFiles.saveFormat(File("Data.tsv")))
        assertEquals(SheetFiles.TSV_MIME, SheetFiles.mime(File("Data.tsv")))
        assertEquals("tsv", SheetFiles.extensionForMime("text/tab-separated-values"))
        assertEquals("tsv", SheetFiles.extensionForMime("text/tsv"))
        assertTrue("a TSV holds one sheet, as a CSV", SheetFiles.isCsv(File("Data.tsv")))
        assertTrue(SheetFiles.isText("Data.csv"))
        assertTrue(SheetFiles.isText("Data.tsv"))
        assertFalse(SheetFiles.isText("Data.xlsx"))
        assertTrue(SheetFiles.TSV_MIME in SheetFiles.IMPORT_MIMES)
        assertTrue("tsv" in DocumentStore.SHEET_EXTENSIONS)
    }

    @Test fun theSheetsListShowsTsvFiles() {
        store.create("Data", byteArrayOf(1), "tsv")
        assertEquals(listOf("Data.tsv"), store.listSheets().map { it.file.name })
    }

    // Held keys

    /** A held format key toggles once; held moves, extends, Undo and Redo repeat. */
    @Test fun onlyMovesAndHistoryRepeatWhileHeld() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        for (command in listOf(SheetCommand.BOLD, SheetCommand.ITALIC, SheetCommand.UNDERLINE)) {
            SheetKeys.perform(model, command, rtl = false, arrow = false, repeat = false)
            repeat(3) { assertTrue("the held key is taken", SheetKeys.perform(model, command, rtl = false, arrow = false, repeat = true)) }
        }
        settle()
        assertEquals(1, fake.sent("home.bold").size)
        assertEquals(1, fake.sent("home.italic").size)
        assertEquals(1, fake.sent("home.underline").size)

        repeat(3) { SheetKeys.perform(model, SheetCommand.MOVE_DOWN, rtl = false, arrow = true, repeat = it > 0) }
        assertEquals(3, model.row)
        repeat(2) { SheetKeys.perform(model, SheetCommand.UNDO, rtl = false, arrow = false, repeat = it > 0) }
        settle()
        assertEquals("Undo repeats", 2, fake.log.count { it.startsWith("edit.undo") })
    }
}
