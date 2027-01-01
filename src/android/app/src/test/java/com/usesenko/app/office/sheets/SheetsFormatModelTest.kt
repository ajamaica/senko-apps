package com.usesenko.app.office.sheets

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
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Locale

/** R3 Part 2 in the Sheets model, against [FakeSheetsSession]: formats, merge, sizes, number formats, keys and the pointer. */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsFormatModelTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val store = DocumentStore(File(root, "Documents"))
    private val formatted = mutableListOf<JSONObject>()

    @After fun tearDown() {
        Dispatchers.resetMain()
        root.deleteRecursively()
    }

    private fun TestScope.opened(fake: FakeSheetsSession, name: String = "Budget.xlsx", locale: Locale = Locale.US): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create(name.substringBeforeLast('.'), byteArrayOf(1), name.substringAfterLast('.'))
        return SheetsModel(
            file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" },
            formatter = { request ->
                val o = JSONObject(request)
                formatted += o
                JSONObject().put("text", "${o.get("value")}|${o.getString("code")}").toString()
            },
            locale = { locale },
        )
    }

    private fun TestScope.settle() {
        repeat(3) {
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
    }

    private suspend fun TestScope.load(model: SheetsModel) {
        model.load()
        settle()
    }

    private fun TestScope.select(model: SheetsModel, sel: SheetSelection) {
        model.drag(sel)
        model.settle()
        settle()
    }

    /** Bold follows the active cell: on, then off; each is one command for the whole selection, after the sheet's activation. */
    @Test fun boldTogglesFromTheActiveCell() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        select(model, SheetSelection.between(1, 1, 2, 2))
        assertFalse(model.format.bold)
        model.toggle(SheetFormats.Toggle.BOLD)
        settle()
        assertEquals("B2:C3", fake.sent("home.bold").single().getString("range"))
        assertTrue(fake.sent("home.bold").single().getBoolean("on"))
        assertTrue("cell.get read the new state", model.format.bold)
        val ids = fake.params.map { it.first }
        assertEquals("sheet.activate", ids[ids.indexOf("home.bold") - 1])
        model.toggle(SheetFormats.Toggle.BOLD)
        settle()
        assertFalse(fake.sent("home.bold").last().getBoolean("on"))
        assertFalse(model.format.bold)
        assertTrue("one undo step each", model.canUndo)
        assertEquals(2, fake.undo.size)
    }

    /** Every format goes through U-3: on a file that drops content, the first one asks, and Cancel sends nothing. */
    @Test fun formatsAskFirstOnAFileThatDropsContent() = runTest {
        val fake = FakeSheetsSession().apply {
            openWarnings = listOf(SheetWarning("charts", "chart formatting is not fully supported", SheetWarning.Effect.DROPPED, summary = "Chart formatting"))
        }
        val model = opened(fake, "Report.xlsx")
        load(model)
        model.toggle(SheetFormats.Toggle.BOLD)
        assertTrue(model.prompting)
        model.cancelPrompt()
        model.setFill("FFFF00")
        assertTrue(model.prompting)
        model.cancelPrompt()
        model.setNumberFormat(SheetNumberFormats.Category.CURRENCY)
        assertTrue(model.prompting)
        model.cancelPrompt()
        model.setRowHeight(30.0)
        assertTrue(model.prompting)
        model.cancelPrompt()
        settle()
        assertTrue("nothing reached the engine", fake.params.none { it.first in FakeSheetsSession.FORMAT_COMMANDS })
        model.setFill("FFFF00")
        model.keepEditing()
        settle()
        assertEquals("#FFFF00", fake.sent("home.fillColor").single().getString("color"))
        model.toggle(SheetFormats.Toggle.ITALIC)
        assertFalse("asked once", model.prompting)
    }

    @Test fun formatCommandsSendTheTablesParams() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        select(model, SheetSelection.between(0, 0, 1, 1))
        model.setFont("Georgia")
        model.setFont(null)
        model.setFontSize(14.0)
        model.setFontSize(null)
        model.setFontColor("C00000")
        model.setFontColor(null)
        model.setFill(null)
        model.setBorders(SheetFormats.Border.OUTSIDE)
        for (a in SheetFormats.Align.entries) model.align(a)
        model.toggle(SheetFormats.Toggle.WRAP)
        model.toggle(SheetFormats.Toggle.UNDERLINE)
        model.toggle(SheetFormats.Toggle.STRIKE)
        model.unmerge()
        model.clearFormats()
        model.clearAll()
        settle()
        assertEquals(listOf("Georgia", "Calibri"), fake.sent("home.fontName").map { it.getString("name") })
        assertEquals(listOf(14.0, 11.0), fake.sent("home.fontSize").map { it.getDouble("size") })
        assertEquals(listOf("#C00000", "auto"), fake.sent("home.fontColor").map { it.getString("color") })
        assertEquals("none", fake.sent("home.fillColor").single().getString("color"))
        assertEquals("outside", fake.sent("home.borders").single().getString("preset"))
        for (a in SheetFormats.Align.entries) assertEquals("A1:B2", fake.sent(a.command).single().getString("range"))
        assertTrue(fake.sent("home.wrapText").single().getBoolean("on"))
        assertTrue(fake.sent("home.underline").single().getBoolean("on"))
        assertTrue(fake.sent("home.strikethrough").single().getBoolean("on"))
        assertEquals("A1:B2", fake.sent("home.unmergeCells").single().getString("range"))
        assertEquals("A1:B2", fake.sent("edit.clearFormats").single().getString("range"))
        assertEquals("A1:B2", fake.sent("edit.clearAll").single().getString("range"))
        // Whole columns are line formats: the range is sent whole.
        select(model, SheetSelection.columns(2, 2))
        model.toggle(SheetFormats.Toggle.BOLD)
        settle()
        assertEquals("C1:C1048576", fake.sent("home.bold").single().getString("range"))
    }

    /** Merging warns when a cell other than the upper-left one holds a value: Merge goes on, Cancel does nothing. */
    @Test fun mergeAsksBeforeDroppingValues() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        fake.cells["A1"] = "1"
        fake.cells["A2"] = "2"
        fake.used = SheetRange(0, 0, 2, 1)
        model.select(5, 5) // a change reads the layout again
        model.perform(SheetAction.CLEAR)
        settle()
        select(model, SheetSelection.between(0, 0, 1, 0))
        assertTrue(model.canMerge)
        model.merge()
        settle()
        assertTrue("asks first", model.merging)
        assertTrue(fake.sent("home.mergeCells").isEmpty())
        model.cancelMerge()
        settle()
        assertFalse(model.merging)
        assertTrue("Cancel merges nothing", fake.sent("home.mergeCells").isEmpty())
        model.merge()
        settle()
        model.confirmMerge()
        settle()
        assertEquals("A1:A2", fake.sent("home.mergeCells").single().getString("range"))
        assertNull("the other value is gone", fake.cells["A2"])
        // Only the upper-left value: merges without asking.
        select(model, SheetSelection.between(0, 3, 2, 4))
        model.merge()
        settle()
        assertFalse(model.merging)
        assertEquals("D1:E3", fake.sent("home.mergeCells").last().getString("range"))
        // One cell, or whole columns: no merge.
        select(model, SheetSelection.cell(4, 4))
        assertFalse(model.canMerge)
        select(model, SheetSelection.columns(1, 2))
        assertFalse(model.canMerge)
    }

    /** Row heights and column widths go out as points × 4/3, on the selection's rows or columns. */
    @Test fun sizesGoOutInGridCraftsUnit() = runTest {
        val fake = FakeSheetsSession().apply { used = SheetRange(0, 0, 10, 4) }
        val model = opened(fake)
        load(model)
        select(model, SheetSelection.between(2, 1, 3, 2))
        model.setRowHeight(18.0)
        model.setColumnWidth(75.0)
        model.autofitRows()
        model.autofitColumns()
        settle()
        assertEquals("3:4", fake.sent("home.rowHeight").single().getString("rows"))
        assertEquals(24.0, fake.sent("home.rowHeight").single().getDouble("height"), 0.0)
        assertEquals("B:C", fake.sent("home.columnWidth").single().getString("cols"))
        assertEquals(100.0, fake.sent("home.columnWidth").single().getDouble("width"), 0.0)
        assertEquals("3:4", fake.sent("home.autofitRowHeight").single().getString("rows"))
        assertEquals("B:C", fake.sent("home.autofitColumnWidth").single().getString("cols"))
        // Whole columns: their rows are cut to the used range (never a million row heights).
        select(model, SheetSelection.columns(1, 1))
        model.setRowHeight(30.0)
        model.setColumnWidth(30.0)
        settle()
        assertEquals("1:10", fake.sent("home.rowHeight").last().getString("rows"))
        assertEquals("B:B", fake.sent("home.columnWidth").last().getString("cols"))
        // A dragged border: that column, or every selected column when it is one of them.
        select(model, SheetSelection.columns(1, 3))
        model.resizeColumn(2, 60.0)
        model.resizeColumn(7, 60.0)
        model.resizeRow(4, 12.0)
        settle()
        assertEquals(listOf("B:D", "H:H"), fake.sent("home.columnWidth").takeLast(2).map { it.getString("cols") })
        assertEquals(80.0, fake.sent("home.columnWidth").last().getDouble("width"), 0.0)
        assertEquals("5:5", fake.sent("home.rowHeight").last().getString("rows"))
        assertEquals(16.0, fake.sent("home.rowHeight").last().getDouble("height"), 0.0)
    }

    /** Currency and Accounting use the device locale's code; Custom's refusal shows under the field, not as an alert. */
    @Test fun numberFormatsFollowTheLocale() = runTest {
        val fake = FakeSheetsSession().apply { refusedCode = "0.0.0" }
        val model = opened(fake, locale = Locale.GERMANY)
        load(model)
        model.select(1, 1)
        model.setNumberFormat(SheetNumberFormats.Category.CURRENCY)
        model.setNumberFormat(SheetNumberFormats.Category.ACCOUNTING)
        model.setNumberFormat(SheetNumberFormats.Category.DATE)
        settle()
        val sent = fake.sent("home.numberFormat")
        assertEquals("#,##0.00 \"€\"", sent[0].getString("code"))
        assertEquals("B2", sent[0].getString("range"))
        assertEquals("_-* #,##0.00 \"€\"_-;-* #,##0.00 \"€\"_-;_-* \"-\"?? \"€\"_-;_-@_-", sent[1].getString("code"))
        assertEquals("Short Date", sent[2].getString("format"))
        assertEquals(SheetNumberFormats.Category.DATE, SheetNumberFormats.category(model.format.numberCode, model.money))
        model.customField(shown = true)
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.0.0")
        settle()
        assertEquals("Invalid number format.", model.customError)
        assertNull("no alert for a refused code", model.alert)
        model.clearCustomError()
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.000")
        settle()
        assertNull(model.customError)
        assertEquals("0.000", fake.sent("home.numberFormat").last().getString("code"))
        // An empty Custom code sends nothing.
        val count = fake.sent("home.numberFormat").size
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, " ")
        settle()
        assertEquals(count, fake.sent("home.numberFormat").size)
    }

    /**
     * I1: the Custom… dialog's answer is the command's own result. With the engine slow to answer, nothing is decided
     * until it does: a refusal then shows under the field and nothing is counted as taken; a code taken counts once.
     */
    @Test fun customWaitsForTheEnginesAnswer() = runTest {
        val fake = FakeSheetsSession().apply { refusedCode = "0.0.0" }
        val model = opened(fake)
        load(model)
        model.customField(shown = true)
        fake.formatHold = kotlinx.coroutines.CompletableDeferred()
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.0.0")
        settle()
        assertNull("no answer yet", model.customError)
        assertEquals(0, model.customApplied)
        fake.formatHold!!.complete(Unit)
        settle()
        assertEquals("Invalid number format.", model.customError)
        assertEquals("a refusal is never counted as taken", 0, model.customApplied)
        assertNull(model.alert)
        // A busy lane: a cell edit holds it; the code is taken only once the lane frees.
        fake.formatHold = null
        fake.hold = kotlinx.coroutines.CompletableDeferred()
        model.beginEdit("x")
        model.commit(SheetsModel.Move.NONE)
        runCurrent()
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.000")
        settle()
        assertEquals(0, model.customApplied)
        fake.hold!!.complete(Unit)
        settle()
        assertEquals(1, model.customApplied)
        assertNull(model.customError)
    }

    /** I1: on a file that drops content, Custom waits for the U-3 answer: Cancel takes nothing, Keep Editing takes it. */
    @Test fun customWaitsForTheU3Prompt() = runTest {
        val fake = FakeSheetsSession().apply {
            openWarnings = listOf(SheetWarning("charts", "chart formatting is not fully supported", SheetWarning.Effect.DROPPED, summary = "Chart formatting"))
        }
        val model = opened(fake, "Report.xlsx")
        load(model)
        model.customField(shown = true)
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.000")
        settle()
        assertTrue(model.prompting)
        assertEquals(0, model.customApplied)
        model.cancelPrompt()
        settle()
        assertEquals("Cancel takes nothing", 0, model.customApplied)
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.000")
        model.keepEditing()
        settle()
        assertEquals(1, model.customApplied)
        assertEquals("0.000", fake.sent("home.numberFormat").single().getString("code"))
    }

    /**
     * R3e2: the ribbon's Custom… dialog keeps its in-flight Apply in the model, so a configuration change (the dialog
     * composed again) still closes it when GridCraft takes the code; and nothing awaited from before can close the
     * next dialog at once (it starts afresh, and a narrow window drops what the ribbon awaited).
     */
    @Test fun customAwaitSurvivesAConfigurationChangeAndNeverGoesStale() = runTest {
        val fake = FakeSheetsSession().apply { refusedCode = "0.0.0" }
        val model = opened(fake)
        load(model)
        // The dialog opens, Apply; the engine is slow.
        model.resetCustom()
        model.customField(shown = true)
        fake.formatHold = kotlinx.coroutines.CompletableDeferred()
        model.customAwaiting = model.customApplied
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.000")
        settle()
        // A configuration change: the dialog and its field are composed again; the model keeps the wait.
        model.customField(shown = false)
        model.customField(shown = true)
        assertFalse(model.customDone)
        fake.formatHold!!.complete(Unit)
        settle()
        assertTrue("the dialog closes on the code taken", model.customDone)
        model.customAwaiting = null
        fake.formatHold = null

        // A refused Apply leaves the dialog waiting; then the window narrows (the ribbon goes) and the phone sheet's
        // Custom field takes a code. The next dialog must not close at once.
        model.customAwaiting = model.customApplied
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.0.0")
        settle()
        assertFalse(model.customDone)
        model.resetCustom() // SheetsScreen: LaunchedEffect(wide) on a narrow window
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.00")
        settle()
        assertFalse("nothing awaited any more", model.customDone)
        // Even without the narrow window: opening the dialog starts afresh.
        model.customAwaiting = 0
        assertTrue("a stale wait would close it", model.customDone)
        model.resetCustom() // the ribbon's Custom… opens the dialog
        assertFalse(model.customDone)
        assertNull(model.customError)
    }

    /** I1: a refusal that comes after its field has gone (the dialog closed) is shown as an alert, never dropped. */
    @Test fun aRefusalWithNoFieldOnScreenIsAnAlert() = runTest {
        val fake = FakeSheetsSession().apply { refusedCode = "0.0.0" }
        val model = opened(fake)
        load(model)
        model.customField(shown = true)
        fake.formatHold = kotlinx.coroutines.CompletableDeferred()
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0.0.0")
        settle()
        model.customField(shown = false)
        fake.formatHold!!.complete(Unit)
        settle()
        assertNull(model.customError)
        assertEquals(com.usesenko.app.R.string.sheets_number_refused, model.alert?.title)
        assertEquals("Invalid number format.", model.alert?.detail)
    }

    /** Each category's example is the active cell's value through SS_FORMAT, in the lane; text only where it shows. */
    @Test fun examplesComeFromTheActiveCell() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        fake.cells["A1"] = "1234.5"
        model.select(1, 0)
        model.select(0, 0)
        settle()
        assertEquals(1234.5, model.cellValue)
        model.loadExamples()
        settle()
        assertEquals(SheetNumberFormats.Category.entries.toSet(), model.numberExamples.keys)
        assertEquals("1234.5|0.00", model.numberExamples[SheetNumberFormats.Category.NUMBER])
        assertEquals("1234.5|\"$\"#,##0.00", model.numberExamples[SheetNumberFormats.Category.CURRENCY])
        fake.cells["B1"] = "abc"
        model.select(0, 1)
        settle()
        model.loadExamples()
        settle()
        assertEquals(setOf(SheetNumberFormats.Category.GENERAL, SheetNumberFormats.Category.TEXT, SheetNumberFormats.Category.CUSTOM), model.numberExamples.keys)
        model.select(5, 5)
        settle()
        model.loadExamples()
        settle()
        assertTrue("an empty cell has no examples", model.numberExamples.isEmpty())
    }

    /** R3c re-review: Sort and Filter on whole columns start at the first used row; Copy keeps row 1. */
    @Test fun sortAndFilterOnWholeColumnsStartAtTheData() = runTest {
        val fake = FakeSheetsSession().apply { used = SheetRange(2, 2, 8, 4) }
        val model = opened(fake)
        load(model)
        model.selectColumns(3, 3)
        settle()
        model.perform(SheetAction.FILTER)
        model.perform(SheetAction.SORT_ASCENDING)
        model.perform(SheetAction.COPY)
        settle()
        assertEquals("D3:D10", fake.sent("data.filter").single().getString("range"))
        assertEquals("D3:D10", fake.sent("data.sortAscending").single().getString("range"))
        assertEquals("D1:D10", fake.sent("edit.copy").single().getString("range"))
    }

    /** The keys: Esc ends the copy marker, Shift+arrows extend, Ctrl+D fills from above, B formats, Ctrl+A selects all. */
    @Test fun shortcutsRunTheirCommands() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.select(2, 2)
        SheetKeys.perform(model, SheetCommand.EXTEND_DOWN, rtl = false, arrow = true, repeat = false)
        SheetKeys.perform(model, SheetCommand.EXTEND_RIGHT, rtl = false, arrow = true, repeat = true)
        assertEquals(SheetRange(2, 2, 2, 2), model.selection.range)
        assertEquals(2 to 2, model.row to model.col)
        SheetKeys.perform(model, SheetCommand.EXTEND_UP, rtl = false, arrow = true, repeat = false)
        SheetKeys.perform(model, SheetCommand.EXTEND_UP, rtl = false, arrow = true, repeat = false)
        assertEquals("flips past the active cell", SheetRange(1, 2, 2, 2), model.selection.range)
        settle()

        SheetKeys.perform(model, SheetCommand.COPY, rtl = false, arrow = false, repeat = false)
        settle()
        assertTrue(model.copied != null)
        assertTrue("Esc is taken", SheetKeys.perform(model, SheetCommand.CANCEL, rtl = false, arrow = false, repeat = false))
        settle()
        assertNull(model.copied)
        assertEquals(1, fake.sent("edit.clearClipboard").size)
        assertFalse("nothing left to cancel", SheetKeys.perform(model, SheetCommand.CANCEL, rtl = false, arrow = false, repeat = false))

        model.select(4, 1)
        SheetKeys.perform(model, SheetCommand.FILL_DOWN, rtl = false, arrow = false, repeat = false)
        SheetKeys.perform(model, SheetCommand.FILL_RIGHT, rtl = false, arrow = false, repeat = false)
        SheetKeys.perform(model, SheetCommand.BOLD, rtl = false, arrow = false, repeat = false)
        SheetKeys.perform(model, SheetCommand.BOLD, rtl = false, arrow = false, repeat = true) // a held B does nothing more
        settle()
        assertEquals("from the row above", "B4:B5", fake.sent("edit.fillDown").single().getString("range"))
        assertEquals("from the column to the left", "A5:B5", fake.sent("edit.fillRight").single().getString("range"))
        assertEquals(1, fake.sent("home.bold").size)
        model.select(0, 0)
        SheetKeys.perform(model, SheetCommand.FILL_DOWN, rtl = false, arrow = false, repeat = false)
        settle()
        assertEquals("nothing above row 1", 1, fake.sent("edit.fillDown").size)

        SheetKeys.perform(model, SheetCommand.PASTE_VALUES, rtl = false, arrow = false, repeat = false)
        settle()
        assertTrue("Paste Values with nothing copied does nothing", fake.sent("edit.pasteSpecial").isEmpty())
        assertNull(model.alert)

        SheetKeys.perform(model, SheetCommand.SELECT_ALL, rtl = false, arrow = false, repeat = false)
        assertEquals(SheetSelection.Kind.ALL, model.selection.kind)
        // A right-to-left sheet mirrors the arrows, not Tab.
        model.select(3, 3)
        SheetKeys.perform(model, SheetCommand.MOVE_RIGHT, rtl = true, arrow = true, repeat = false)
        assertEquals(2, model.col)
        SheetKeys.perform(model, SheetCommand.MOVE_RIGHT, rtl = true, arrow = false, repeat = false)
        assertEquals(3, model.col)
        SheetKeys.perform(model, SheetCommand.EDIT_CELL, rtl = false, arrow = false, repeat = false)
        assertTrue(model.editing)
        assertTrue(model.escape())
        assertFalse(model.editing)
    }

    /**
     * iOS parity: Filter on one cell sets the cell as GridCraft's selection in the same lane hold, right before a
     * filter without `range` (as a one-cell sort); a failed selection.set sends no filter and shows. A range filters it.
     */
    @Test fun aOneCellFilterUsesItsRegion() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.select(4, 2)
        settle()
        model.perform(SheetAction.FILTER)
        settle()
        val ids = fake.params.map { it.first }
        val at = ids.lastIndexOf("data.filter")
        assertFalse(fake.params[at].second.has("range"))
        assertEquals("selection.set", ids[at - 1])
        assertEquals("C5", fake.params[at - 1].second.getString("range"))
        assertEquals("sheet.activate", ids[at - 2])
        fake.failSelection = true
        model.perform(SheetAction.FILTER)
        settle()
        assertEquals("no filter after a failed selection.set", 1, fake.sent("data.filter").size)
        assertTrue(model.alert != null)
        model.alert = null
        fake.failSelection = false
        select(model, SheetSelection.between(1, 1, 3, 2))
        model.perform(SheetAction.FILTER)
        settle()
        assertEquals("B2:C4", fake.sent("data.filter").last().getString("range"))
    }

    /** iOS parity: Paste is offered only while the system clipboard holds text, checked again when the menu opens. */
    @Test fun pasteFollowsTheSystemClipboard() = runTest {
        val fake = FakeSheetsSession()
        val held = SheetClipboardAccess.memory()
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Clip", byteArrayOf(1), "xlsx")
        val model = SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" }, clipboard = held)
        load(model)
        fun pasteEnabled() = model.menuItems.single { it.action == SheetAction.PASTE }.enabled
        model.menuOpen = true
        assertFalse("an empty clipboard", pasteEnabled())
        model.menuOpen = false
        held.put(SheetClipboard.Clip("pasted", null)) // another app copies
        assertFalse("not until it is checked", pasteEnabled())
        model.menuOpen = true
        assertTrue("checked when the menu opens", pasteEnabled())
        model.menuOpen = false
        // Ctrl+V with nothing on the clipboard sends nothing.
        val empty = SheetClipboardAccess.memory()
        val other = SheetsModel(store.create("Clip2", byteArrayOf(1), "xlsx"), store, backgroundScope, backgroundScope,
            open = { _, _ -> FakeSheetsSession() }, localeJson = { "{}" }, clipboard = empty)
        load(other)
        SheetKeys.perform(other, SheetCommand.PASTE, rtl = false, arrow = false, repeat = false)
        settle()
        assertTrue(other.alert == null)
        assertFalse(other.prompting)
        // With text, Ctrl+V pastes.
        SheetKeys.perform(model, SheetCommand.PASTE, rtl = false, arrow = false, repeat = false)
        settle()
        assertEquals("pasted", fake.sent("edit.paste").single().getString("text"))
    }

    /** The pointer: Shift-click extends from the active cell; the square handle fills, as a copy with Ctrl or Alt. */
    @Test fun pointerExtendsAndFills() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.select(1, 1)
        model.extendTo(4, 3)
        assertEquals(SheetRange(1, 1, 4, 3), model.selection.range)
        assertEquals(1 to 1, model.row to model.col)
        model.fill(SheetRange(1, 1, 8, 3), "copy")
        settle()
        val fill = fake.sent("edit.autoFill").single()
        assertEquals("B2:D5", fill.getString("source"))
        assertEquals("B2:D9", fill.getString("target"))
        assertEquals("copy", fill.getString("mode"))
    }

    /** Format… opens the sheet on phones only; the ribbon's Undo and the sheet's follow SS_COMMANDS. */
    @Test fun formatOpensTheSheetOnPhones() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        assertFalse(model.menuItems.any { it.action == SheetAction.FORMAT })
        model.formatInMenu = true
        assertEquals(SheetAction.FORMAT, model.menuItems.last().action)
        model.menuOpen = true
        model.perform(SheetAction.FORMAT)
        assertEquals(SHEETS_FORMAT_GROUP, model.toolGroup)
        assertFalse(model.menuOpen)
        assertTrue("nothing was sent", fake.params.none { it.first in FakeSheetsSession.FORMAT_COMMANDS })
    }
}
