package com.usesenko.app.office.sheets

import com.usesenko.app.R
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.core.SheetInfo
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

/** R3 Part 1 in the Sheets model, against [FakeSheetsSession]: U-3, the menu's commands, the clipboard, sheet tabs. */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsEditingModelTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val store = DocumentStore(File(root, "Documents"))
    private val clipboard = SheetClipboardAccess.memory()

    @After fun tearDown() {
        Dispatchers.resetMain()
        root.deleteRecursively()
    }

    private fun TestScope.opened(fake: FakeSheetsSession, name: String = "Budget.xlsx"): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create(name.substringBeforeLast('.'), byteArrayOf(1), name.substringAfterLast('.'))
        return SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" }, clipboard = clipboard)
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

    private val dateFilters = SheetWarning("date_filters", "date filters in AutoFilters are not supported", SheetWarning.Effect.DROPPED, summary = "Date filters")
    private val charts = SheetWarning("charts", "chart formatting is not fully supported", SheetWarning.Effect.DROPPED, summary = "Chart formatting")

    // U-3

    /** The first content-changing action asks; Cancel applies nothing, and the next action asks again. */
    @Test fun aFileThatDropsContentAsksBeforeItsFirstEdit() = runTest {
        val fake = FakeSheetsSession().apply { openWarnings = listOf(dateFilters, charts) }
        val model = opened(fake, "Report.xlsx")
        load(model)
        assertEquals(listOf("date_filters", "charts"), model.dropped.map { it.code })
        assertNull("not read-only any more", model.readOnly)
        assertTrue(model.editable)

        model.beginEdit()
        assertTrue(model.prompting)
        assertFalse("nothing happens before the answer", model.editing)
        model.cancelPrompt()
        assertFalse(model.prompting)
        assertFalse(model.editing)

        model.perform(SheetAction.CLEAR)
        assertTrue("asked again after Cancel", model.prompting)
        model.cancelPrompt()
        settle()
        assertTrue("nothing reached the engine", fake.sent("edit.clearContents").isEmpty())
        assertTrue("and nothing was saved", fake.formats.isEmpty())
    }

    /** Keep Editing applies the action that asked, and this open never asks again; saves work as usual. */
    @Test fun keepEditingAsksOnce() = runTest {
        val fake = FakeSheetsSession().apply { openWarnings = listOf(dateFilters) }
        val model = opened(fake, "Report.xlsx")
        load(model)
        model.beginEdit("42")
        assertTrue(model.prompting)
        model.keepEditing()
        assertFalse(model.prompting)
        assertTrue("the edit the user started goes ahead", model.editing)
        assertEquals("42", model.draft.text)
        model.commit(SheetsModel.Move.DOWN)
        settle()
        assertEquals(listOf("0!A1=42"), fake.sets)
        assertEquals("autosave as usual", listOf("xlsx"), fake.formats)

        model.perform(SheetAction.CLEAR)
        model.addSheet()
        settle()
        assertFalse("never again in this open", model.prompting)
        assertEquals(1, fake.sent("edit.clearContents").size)
        assertEquals(1, fake.sent("home.insertSheet").size)
    }

    /**
     * Edit a Copy: a copy beside the original in its format, for the screen to open instead; the action that
     * asked is not applied and the original is never written.
     */
    @Test fun editACopyLeavesTheOriginalAlone() = runTest {
        val fake = FakeSheetsSession().apply { openWarnings = listOf(charts) }
        val model = opened(fake, "Report.xlsx")
        load(model)
        val original = model.file.readBytes()
        model.select(2, 2)
        settle()
        model.perform(SheetAction.PASTE)
        assertTrue(model.prompting)
        val copy = model.editCopy()
        settle()
        assertEquals("Report copy.xlsx", copy?.name)
        assertTrue(copy!!.exists())
        assertFalse(model.prompting)
        assertTrue("the paste was not applied", fake.sent("edit.paste").isEmpty())
        assertEquals("one save: the copy's", listOf("xlsx"), fake.formats)
        assertTrue("the original's bytes are as they were", original.contentEquals(model.file.readBytes()))

        // A second copy takes the next free name.
        model.perform(SheetAction.CLEAR)
        assertEquals("Report copy 2.xlsx", model.editCopy()?.name)
    }

    /** A macro workbook named .xlsx: its save drops the macros, so it asks, and its copy is an .xlsm. */
    @Test fun aMacroXlsxAsksAndItsCopyKeepsTheMacros() = runTest {
        val kept = SheetWarning("macros_kept", "macros (VBA project) were kept but not executed", SheetWarning.Effect.KEPT, summary = "Macros")
        val fake = FakeSheetsSession().apply { openWarnings = listOf(kept) }
        val model = opened(fake, "Orders.xlsx")
        load(model)
        assertEquals(listOf("macros_left_out"), model.dropped.map { it.code })
        model.beginEdit()
        assertTrue(model.prompting)
        assertEquals("Orders copy.xlsm", model.editCopy()?.name)
        assertEquals(listOf("xlsm"), fake.formats)

        val xlsm = FakeSheetsSession().apply { openWarnings = listOf(kept) }
        val macros = opened(xlsm, "Orders.xlsm")
        load(macros)
        macros.beginEdit()
        assertFalse("an .xlsm keeps its macros: no prompt", macros.prompting)
        assertTrue(macros.editing)
        assertEquals("the note still says they're kept, by code", listOf("macros_kept"), macros.warnings.kept.map { it.code })
    }

    @Test fun aFileWithoutWarningsNeverAsks() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        assertTrue(model.dropped.isEmpty())
        assertTrue(model.warnings.isEmpty)
        model.beginEdit()
        assertFalse(model.prompting)
        assertTrue(model.editing)
    }

    /** A file open in another window is read-only: nothing asks and nothing changes. */
    @Test fun aReadOnlyFileNeverAsks() = runTest {
        val fake = FakeSheetsSession().apply { openWarnings = listOf(charts) }
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Shared", byteArrayOf(1), "xlsx")
        val model = SheetsModel(file, store, backgroundScope, backgroundScope, openElsewhere = true, open = { _, _ -> fake }, localeJson = { "{}" }, clipboard = clipboard)
        load(model)
        assertEquals(SheetFiles.ReadOnly.OPEN_ELSEWHERE, model.readOnly)
        model.beginEdit()
        model.perform(SheetAction.PASTE)
        assertFalse(model.prompting)
        assertFalse(model.editing)
        // Copy still works on a read-only file.
        model.perform(SheetAction.COPY)
        settle()
        assertEquals(1, fake.sent("edit.copy").size)
    }

    // The clipboard

    /** Copy puts text and HTML on the clipboard; Paste sends both at the active cell and selects what it filled. */
    @Test fun copyAndPasteGoThroughTheSystemClipboard() = runTest {
        val fake = FakeSheetsSession().apply { cells = hashMapOf("A1" to "Tea", "B1" to "3", "A2" to "Rice", "B2" to "1.5") }
        val model = opened(fake)
        load(model)
        model.drag(SheetSelection.between(0, 0, 1, 1))
        model.settle()
        model.perform(SheetAction.COPY)
        settle()
        val copy = fake.sent("edit.copy").single()
        assertEquals("A1:B2", copy.getString("range"))
        assertTrue(copy.getBoolean("html"))
        assertEquals(SheetClipboard.Clip("Tea\t3\nRice\t1.5\n", "<table>Tea\t3\nRice\t1.5\n</table>"), clipboard.read())
        assertEquals("the marching ants", SheetRange(0, 0, 2, 2), model.copied)
        assertTrue("Paste Values shows while GridCraft holds a copy", model.menuItems.any { it.action == SheetAction.PASTE_VALUES })

        model.select(0, 3)
        model.perform(SheetAction.PASTE)
        settle()
        val paste = fake.sent("edit.paste").single()
        assertEquals("D1", paste.getString("at"))
        assertEquals("Tea\t3\nRice\t1.5\n", paste.getString("text"))
        assertTrue(paste.has("html"))
        assertEquals("Rice", fake.cells["D2"])
        assertEquals("the pasted range is selected", SheetRange(0, 3, 2, 2), model.selection.range)
        assertNull("the paste ends the marker", model.copied)
        assertEquals("D1:E2", fake.sent("selection.set").last().getString("range"))
    }

    /** A new edit ends the copy marker, and GridCraft's copy with it. */
    @Test fun aNewEditEndsTheCopyMarker() = runTest {
        val fake = FakeSheetsSession().apply { cells = hashMapOf("A1" to "x") }
        val model = opened(fake)
        load(model)
        model.perform(SheetAction.COPY)
        settle()
        assertNotNull(model.copied)
        model.select(3, 3)
        model.beginEdit("y")
        model.commit(SheetsModel.Move.NONE)
        settle()
        assertNull(model.copied)
        assertEquals(1, fake.sent("edit.clearClipboard").size)
        assertFalse(model.commands.enabled("edit.pasteSpecial"))
    }

    // The menu's commands

    @Test fun menuCommandsSendTheTablesParams() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.drag(SheetSelection.between(1, 1, 3, 2))
        model.settle()
        model.perform(SheetAction.FILL_DOWN)
        model.perform(SheetAction.FILL_RIGHT)
        model.perform(SheetAction.CLEAR)
        model.perform(SheetAction.INSERT_ROWS)
        model.perform(SheetAction.INSERT_COLUMNS)
        model.perform(SheetAction.SORT_ASCENDING)
        model.perform(SheetAction.FILTER)
        settle()
        assertEquals("B2:C4", fake.sent("edit.fillDown").single().getString("range"))
        assertEquals("B2:C4", fake.sent("edit.fillRight").single().getString("range"))
        assertEquals("B2:C4", fake.sent("edit.clearContents").single().getString("range"))
        assertEquals("2:4", fake.sent("home.insertRows").single().getString("rows"))
        assertEquals("B:C", fake.sent("home.insertColumns").single().getString("cols"))
        assertEquals("B2:C4", fake.sent("data.sortAscending").single().getString("range"))
        assertEquals("B", fake.sent("data.sortAscending").single().getString("column"))
        assertEquals("B2:C4", fake.sent("data.filter").single().getString("range"))
        // Each change activated the sheet shown first (Sort and Filter act on GridCraft's active sheet).
        val ids = fake.params.map { it.first }
        for (id in listOf("edit.fillDown", "data.sortAscending", "data.filter")) assertEquals("sheet.activate", ids[ids.indexOf(id) - 1])

        model.perform(SheetAction.DELETE_ROWS)
        settle()
        assertEquals("2:4", fake.sent("home.deleteRows").single().getString("rows"))
        assertEquals("the nearest cell left", SheetSelection.cell(1, 1), model.selection)
    }

    /**
     * I1: sort on one cell sets that cell as GridCraft's selection in the same lane hold, right before the sort,
     * so a later tap (whose mirror runs after) or a cancelled mirror can never change the region it sorts.
     */
    @Test fun sortOnOneCellSetsItsCellInTheSameHold() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        fake.hold = kotlinx.coroutines.CompletableDeferred()
        model.beginEdit("x")
        model.commit(SheetsModel.Move.NONE) // holds the lane
        runCurrent()
        model.select(4, 2)
        model.perform(SheetAction.SORT_DESCENDING)
        model.select(9, 9) // the user moves on before the lane frees
        fake.hold!!.complete(Unit)
        settle()
        val ids = fake.params.map { it.first }
        val at = ids.indexOf("data.sortDescending")
        val sort = fake.params[at].second
        assertFalse(sort.has("range"))
        assertEquals("C", sort.getString("column"))
        assertEquals("selection.set comes right before the sort", "selection.set", ids[at - 1])
        assertEquals("C5", fake.params[at - 1].second.getString("range"))
        assertEquals("C5", fake.params[at - 1].second.getString("active"))
        assertEquals("the shown sheet is activated first", "sheet.activate", ids[at - 2])
        assertEquals("the later tap is mirrored after", "J10", fake.sent("selection.set").last().getString("active"))
        // A range sorts that range, with no selection step.
        model.drag(SheetSelection.between(1, 1, 3, 2))
        model.settle()
        settle()
        model.perform(SheetAction.SORT_ASCENDING)
        settle()
        val ids2 = fake.params.map { it.first }
        val at2 = ids2.indexOf("data.sortAscending")
        assertEquals("B2:C4", fake.params[at2].second.getString("range"))
        assertEquals("sheet.activate", ids2[at2 - 1])
    }

    /** I1: if the cell can't be set as GridCraft's selection, nothing is sorted and the failure shows. */
    @Test fun aFailedSelectionStepCancelsTheSort() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.select(4, 2)
        settle()
        fake.failSelection = true
        model.perform(SheetAction.SORT_ASCENDING)
        settle()
        assertTrue(fake.sent("data.sortAscending").isEmpty())
        assertEquals(R.string.sheets_error_action, model.alert?.title)
        assertEquals("selection check", model.alert?.detail)
    }

    /** M2: a sheet that can't be activated, or `SS_COMMANDS` that can't be read, is said; the mirror only logs. */
    @Test fun activationAndCommandFailuresAreShown() = runTest {
        val fake = FakeSheetsSession().apply { sheetNames = listOf("Q1", "Q2") }
        val model = opened(fake)
        load(model)
        fake.failSelection = true
        model.select(3, 3)
        settle()
        assertNull("a failed selection mirror is only logged", model.alert)
        fake.failActivate = true
        model.selectSheet(1)
        settle()
        assertEquals(R.string.sheets_error_activate, model.alert?.title)
        assertEquals("the sheet still shows", 1, model.sheet)
        model.alert = null
        fake.failActivate = false
        fake.failSelection = false
        fake.failCommands = true
        model.perform(SheetAction.CLEAR)
        settle()
        assertEquals(R.string.sheets_error_commands, model.alert?.title)
        assertEquals("the change itself went through", 1, fake.sent("edit.clearContents").size)
    }

    /** M3: a rename on a closed session reports a failure; a failed re-read after a rename is a refresh error. */
    @Test fun renameFailuresAreNotRefusals() = runTest {
        val fake = FakeSheetsSession().apply { sheetNames = listOf("Q1") }
        val model = opened(fake)
        load(model)
        fake.failSheets = true
        var answer: SheetsModel.NameRefusal? = SheetsModel.NameRefusal("x", "x")
        model.renameSheet(0, "Data") { answer = it }
        settle()
        assertNull("the rename went through: the dialog closes", answer)
        assertEquals(R.string.sheets_error_refresh, model.alert?.title)
        assertEquals("Data", fake.sheetNames[0])
        fake.failSheets = false

        val closing = FakeSheetsSession().apply { sheetNames = listOf("Q1") }
        val other = opened(closing, "Other.xlsx")
        load(other)
        other.close()
        settle()
        var failed: SheetsModel.NameRefusal? = null
        other.renameSheet(0, "Data") { failed = it }
        settle()
        assertEquals("the session is closed: a failure, not a refusal or a success", true, failed?.failed)
        assertEquals("Q1", closing.sheetNames[0])
    }

    /** M4: a note still on the screen's toast when the screen closes goes to the app's toast, not cut short. */
    @Test fun aNoteOnScreenAtCloseGoesToTheAppsToast() = runTest {
        val notes = mutableListOf<Int>()
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Data", byteArrayOf(1), "csv")
        val model = SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> FakeSheetsSession() }, localeJson = { "{}" }, onNote = { notes += it })
        load(model)
        model.beginEdit("=1+2")
        model.commit(SheetsModel.Move.NONE)
        assertEquals(R.string.sheets_csv_formula_note, model.toast)
        model.close()
        assertEquals(listOf(R.string.sheets_csv_formula_note), notes)
        assertNull(model.toast)
        settle()
    }

    /** I2: copy column C and paste into column E: the data lands in the same rows, from E1. */
    @Test fun aCopiedColumnPastesIntoTheSameRows() = runTest {
        val fake = FakeSheetsSession().apply {
            used = SheetRange(2, 0, 3, 4)
            cells = hashMapOf("C3" to "a", "C4" to "b", "C5" to "c")
        }
        val model = opened(fake)
        load(model)
        model.select(6, 1)
        model.selectColumns(2, 2)
        assertEquals("row 1 of the column is active", 0 to 2, model.row to model.col)
        model.perform(SheetAction.COPY)
        settle()
        assertEquals("C1:C5", fake.sent("edit.copy").single().getString("range"))
        model.selectColumns(4, 4)
        model.perform(SheetAction.PASTE)
        settle()
        assertEquals("E1", fake.sent("edit.paste").single().getString("at"))
        assertEquals(listOf("a", "b", "c"), listOf("E3", "E4", "E5").map { fake.cells[it] })
        assertNull(fake.cells["E1"])
    }

    /** I2: copy row 4 and paste into row 8: the data lands in the same columns, from A8. */
    @Test fun aCopiedRowPastesIntoTheSameColumns() = runTest {
        val fake = FakeSheetsSession().apply {
            used = SheetRange(0, 1, 5, 3)
            cells = hashMapOf("B4" to "x", "D4" to "z")
        }
        val model = opened(fake)
        load(model)
        model.select(0, 3)
        model.selectRows(3, 3)
        assertEquals(3 to 0, model.row to model.col)
        model.perform(SheetAction.COPY)
        settle()
        assertEquals("A4:D4", fake.sent("edit.copy").single().getString("range"))
        model.selectRows(7, 7)
        model.perform(SheetAction.PASTE)
        settle()
        assertEquals("A8", fake.sent("edit.paste").single().getString("at"))
        assertEquals("x", fake.cells["B8"])
        assertEquals("z", fake.cells["D8"])
    }

    /** I2: Fill Down on whole columns starts from row 1, not the first used row. */
    @Test fun fillDownOnColumnsStartsAtRowOne() = runTest {
        val fake = FakeSheetsSession().apply { used = SheetRange(3, 0, 6, 3) }
        val model = opened(fake)
        load(model)
        model.selectColumns(1, 2)
        model.perform(SheetAction.FILL_DOWN)
        settle()
        assertEquals("B1:C9", fake.sent("edit.fillDown").single().getString("range"))
    }

    /** Whole columns are sent as column specs, and cut to the used range where a range is needed. */
    @Test fun wholeColumnsUseTheirSpec() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.selectColumns(1, 2)
        model.perform(SheetAction.DELETE_COLUMNS)
        settle()
        assertEquals("B:C", fake.sent("home.deleteColumns").single().getString("cols"))
        assertEquals("B1:C1048576", fake.sent("selection.set").first { it.getString("range").startsWith("B1") }.getString("range"))
    }

    /** The fill handle: `edit.autoFill` from the selection to the target as a series; fill mode ends after one fill. */
    @Test fun fillModeFillsOnce() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.drag(SheetSelection.between(0, 7, 1, 7))
        model.settle()
        model.perform(SheetAction.FILL)
        assertTrue(model.filling)
        model.fill(SheetRange(0, 7, 5, 1))
        settle()
        val fill = fake.sent("edit.autoFill").single()
        assertEquals("H1:H2", fill.getString("source"))
        assertEquals("H1:H5", fill.getString("target"))
        assertEquals("series", fill.getString("mode"))
        assertFalse(model.filling)
        assertEquals(SheetRange(0, 7, 5, 1), model.selection.range)
    }

    /** Undo and Redo follow `SS_COMMANDS`. */
    @Test fun undoAndRedoTrackSsCommands() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        assertFalse(model.canUndo)
        model.perform(SheetAction.INSERT_CHOICE) // a choice opens in the menu; nothing is sent
        model.perform(SheetAction.INSERT_ROWS)
        settle()
        assertTrue(model.canUndo)
        assertFalse(model.canRedo)
        model.undo()
        settle()
        assertFalse(model.canUndo)
        assertTrue(model.canRedo)
        fake.missing = setOf("edit.redo")
        model.perform(SheetAction.CLEAR)
        settle()
        assertFalse("missing from SS_COMMANDS: disabled", model.canRedo)
    }

    /** An engine failure is shown and changes nothing. */
    @Test fun aRefusedCommandShowsTheEnginesWords() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.perform(SheetAction.PASTE_VALUES)
        settle()
        assertEquals(R.string.sheets_error_action, model.alert?.title)
        assertEquals("Nothing to paste.", model.alert?.detail)
        assertFalse(model.canUndo)
    }

    // Sheet tabs

    @Test fun addRenameDuplicateMoveHideAndDeleteSheets() = runTest {
        val fake = FakeSheetsSession().apply { sheetNames = listOf("Q1", "Q2") }
        val model = opened(fake)
        load(model)
        model.addSheet()
        settle()
        assertEquals(listOf("Q1", "Sheet1", "Q2"), model.sheets.map { it.name })
        assertEquals("the new sheet shows", 1, model.sheet)
        assertEquals(1, fake.sent("home.insertSheet").single().getInt("before"))

        var refusal: SheetsModel.NameRefusal? = SheetsModel.NameRefusal("x", "x")
        model.renameSheet(1, "a/b") { refusal = it }
        settle()
        assertEquals("invalid_char", refusal?.reason)
        assertEquals(R.string.sheets_name_invalid_char, SheetNames.message(refusal?.reason))
        assertEquals("Sheet1", model.sheets[1].name)
        model.renameSheet(1, "") { refusal = it }
        assertEquals("an empty field is refused here", "empty", refusal?.reason)
        model.renameSheet(1, "Data") { refusal = it }
        settle()
        assertNull(refusal)
        assertEquals(listOf("Q1", "Data", "Q2"), model.sheets.map { it.name })

        model.duplicateSheet(1)
        settle()
        assertEquals(listOf("Q1", "Data", "Data (2)", "Q2"), model.sheets.map { it.name })
        assertEquals(2, model.sheet)

        model.moveSheet(2, -1)
        settle()
        assertEquals(listOf("Q1", "Data (2)", "Data", "Q2"), model.sheets.map { it.name })
        assertEquals("the moved sheet still shows", "Data (2)", model.sheets[model.sheet].name)

        model.hideSheet(1)
        settle()
        assertEquals(SheetInfo.Visibility.HIDDEN, model.sheets[1].visibility)
        assertEquals("a neighbour shows", "Data", model.sheets[model.sheet].name)
        assertEquals(listOf(1), model.hiddenSheets)
        model.unhideSheet(1)
        settle()
        assertEquals(SheetInfo.Visibility.VISIBLE, model.sheets[1].visibility)
        assertEquals(1, model.sheet)

        model.deleteSheet(1)
        settle()
        assertEquals(listOf("Q1", "Data", "Q2"), model.sheets.map { it.name })
        assertEquals("Data", model.sheets[model.sheet].name)

        // Undo brings the deleted sheet back into the tabs.
        model.undo()
        settle()
        assertEquals(listOf("Q1", "Data (2)", "Data", "Q2"), model.sheets.map { it.name })
        assertEquals("the sheet shown stays shown", "Data", model.sheets[model.sheet].name)
    }

    @Test fun theLastVisibleSheetIsNeverDeletedOrHidden() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        load(model)
        model.deleteSheet(0)
        model.hideSheet(0)
        settle()
        assertTrue(fake.sent("home.deleteSheet").isEmpty())
        assertTrue(fake.sent("sheet.hide").isEmpty())
    }

    @Test fun aCsvNeverGetsASecondSheet() = runTest {
        val fake = FakeSheetsSession().apply { sheetNames = listOf("Data") }
        val model = opened(fake, "Data.csv")
        load(model)
        assertTrue(model.csv)
        model.addSheet()
        model.duplicateSheet(0)
        settle()
        assertTrue(fake.sent("home.insertSheet").isEmpty())
        assertTrue(fake.sent("sheet.move").isEmpty())
        model.renameSheet(0, "Rows") {}
        settle()
        assertEquals("Rename stays", "Rows", model.sheets[0].name)
    }

    /** Carry-over: switching sheets leaves the previous sheet's range, fill mode and formula bar behind. */
    @Test fun aSheetSwitchClearsThePreviousSheetsSelection() = runTest {
        val fake = FakeSheetsSession().apply { sheetNames = listOf("Q1", "Q2"); cells = hashMapOf("B2" to "q1 value") }
        val model = opened(fake)
        load(model)
        model.drag(SheetSelection.between(1, 1, 4, 3))
        model.settle()
        model.perform(SheetAction.FILL)
        settle()
        assertEquals("q1 value", model.content)
        model.selectSheet(1)
        settle()
        assertEquals(1, model.sheet)
        assertEquals(SheetSelection.cell(0, 0), model.selection)
        assertFalse(model.filling)
        assertEquals("Q2's own A1, not Q1's B2", "", model.content)
        assertEquals("Q2 is GridCraft's active sheet", 1, fake.active)
        model.selectSheet(0)
        settle()
        assertEquals("Q1's range comes back", SheetRange(1, 1, 4, 3), model.selection.range)
    }

    /** Activating a sheet is view state: a switch on a file that would drop content saves nothing. */
    @Test fun switchingSheetsSavesNothing() = runTest {
        val fake = FakeSheetsSession().apply { sheetNames = listOf("Q1", "Q2"); openWarnings = listOf(charts) }
        val model = opened(fake, "Report.xlsx")
        load(model)
        model.selectSheet(1)
        settle()
        model.selectSheet(0)
        settle()
        assertTrue(fake.formats.isEmpty())
        model.close()
        settle()
        assertTrue("closing saves nothing either", fake.formats.isEmpty())
        assertTrue(fake.closed)
    }
}
