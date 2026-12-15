package com.usesenko.app.office.sheets

import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.core.SheetWarning
import kotlinx.coroutines.CompletableDeferred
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
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The Sheets model's engine lane (review R2c I1, I2) against a fake workbook that checks revisions the way
 * GridCraft does (`stale` for any command at an old revision) and can hold a `cell.set` in flight.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsModelTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val store = DocumentStore(File(root, "Documents"))

    @After fun tearDown() {
        Dispatchers.resetMain()
        root.deleteRecursively()
    }

    private fun TestScope.opened(
        fake: FakeSheetsSession,
        name: String = "Budget.xlsx",
        onNote: (Int) -> Unit = {},
        onCloseFailed: (File) -> Unit = {},
        clipboard: SheetClipboardAccess = SheetClipboardAccess.memory(),
    ): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create(name.substringBeforeLast('.'), byteArrayOf(1), name.substringAfterLast('.'))
        return SheetsModel(
            file, store, backgroundScope, backgroundScope,
            open = { _, _ -> fake }, localeJson = { "{}" }, onCloseFailed = onCloseFailed, onNote = onNote, clipboard = clipboard,
        )
    }

    /**
     * Runs everything queued, the 1 s save debounce included. advanceUntilIdle() won't do: the model's
     * coroutines are in backgroundScope, which it doesn't wait for.
     */
    private fun TestScope.settle() {
        repeat(3) {
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
    }

    private fun SheetsModel.type(text: String, move: SheetsModel.Move) {
        beginEdit(text)
        commit(move)
    }

    /** Commit, select and undo back to back, while the commit is still in the engine: all three land, in order. */
    @Test fun aCommitASelectionAndAnUndoQueuedTogetherAllLand() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        runCurrent()
        fake.hold = CompletableDeferred()

        model.type("=1+2", SheetsModel.Move.DOWN)
        assertEquals("Return moves at once, from the committed cell", 1 to 0, model.row to model.col)
        model.select(4, 2)
        model.undo()
        runCurrent()
        assertNull("the cell.set is still in flight", fake.cells["A1"])
        assertEquals(4 to 2, model.row to model.col)

        fake.hold!!.complete(Unit)
        settle()

        assertEquals("no command went out at an old revision", 0, fake.stale)
        assertNull("no alert", model.alert)
        assertEquals("the selection didn't move after the commit landed", 4 to 2, model.row to model.col)
        val changes = fake.log.filter { it.startsWith("cell.set") || it.startsWith("edit.undo") }
        assertEquals("log ${fake.log}", listOf("cell.set@1 A1", "edit.undo@2"), changes)
        assertNull("the undo undid the commit", fake.cells["A1"])
        assertTrue("C5 was read at the revision after the commit", fake.log.any { it == "cell.get@2 C5" })
        assertEquals("", model.content)
        assertFalse(model.canUndo)
        assertTrue(model.canRedo)
    }

    /** Typing 5⏎6⏎ faster than the engine answers: both values are set, neither is refused as stale. */
    @Test fun fastTypingSetsEveryValue() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        runCurrent()
        fake.hold = CompletableDeferred()
        model.type("5", SheetsModel.Move.DOWN)
        model.type("6", SheetsModel.Move.DOWN)
        model.type("=A1+A2", SheetsModel.Move.DOWN)
        assertEquals(3 to 0, model.row to model.col)
        fake.hold!!.complete(Unit)
        settle()
        assertEquals(0, fake.stale)
        assertEquals("log ${fake.log} alert ${model.alert} phase ${model.phase}", mapOf("A1" to "5", "A2" to "6", "A3" to "=A1+A2"), fake.cells.toMap())
        assertNull(model.alert)
    }

    /** I1: Back right after a commit, while the engine is still applying it: the file gets the edit, then the session closes. */
    @Test fun closingRightAfterACommitSavesTheEditBeforeClosing() = runTest {
        val fake = FakeSheetsSession()
        var lost: File? = null
        val model = opened(fake, onCloseFailed = { lost = it })
        model.load()
        runCurrent()
        fake.hold = CompletableDeferred()
        model.type("=1+2", SheetsModel.Move.DOWN)
        model.close()
        runCurrent()
        assertFalse("the session stays open while the edit is in flight", fake.closed)
        fake.hold!!.complete(Unit)
        settle()
        SheetsSaves.await(model.file)
        settle()
        assertEquals("{A1==1+2}", model.file.readText())
        assertEquals(listOf("save", "close"), fake.log.filter { it == "save" || it == "close" })
        assertNull(lost)
    }

    /** A draft still in the formula bar at Back is committed and saved. */
    @Test fun closingWithADraftCommitsAndSavesIt() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        runCurrent()
        model.beginEdit("Rent")
        model.close()
        settle()
        SheetsSaves.await(model.file)
        settle()
        assertEquals("{A1=Rent}", model.file.readText())
        assertTrue(fake.closed)
    }

    /** A final save that fails is reported, since no screen is left to show it. */
    @Test fun aFailedFinalSaveIsReported() = runTest {
        val fake = FakeSheetsSession()
        var lost: File? = null
        val model = opened(fake, onCloseFailed = { lost = it })
        model.load()
        runCurrent()
        fake.failSave = true
        model.type("7", SheetsModel.Move.NONE)
        model.close()
        settle()
        SheetsSaves.await(model.file)
        settle()
        assertEquals(model.file, lost)
        assertTrue(fake.closed)
    }

    /** Share waits for the save and reports a failed one, so a stale file is never shared. */
    @Test fun flushReportsWhetherTheFileHoldsEveryEdit() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        runCurrent()
        model.type("1", SheetsModel.Move.NONE)
        assertTrue(model.flush())
        assertEquals("{A1=1}", model.file.readText())
        fake.failSave = true
        model.type("2", SheetsModel.Move.NONE)
        assertFalse(model.flush())
        assertTrue(model.saveFailed)
    }

    /**
     * Final review M2: a formula typed into a CSV says once, at the commit, that CSV keeps values only: on the
     * screen's own toast (iOS's: 4 s, no icon), not after the save; and through the app's toast when the commit
     * comes from Back, since the screen is going.
     */
    @Test fun aFormulaInACsvIsExplainedOnceAtTheCommit() = runTest {
        val fake = FakeSheetsSession()
        val notes = mutableListOf<Int>()
        val model = opened(fake, "Data.csv", onNote = { notes += it })
        model.load()
        runCurrent()
        model.type("Plain", SheetsModel.Move.NONE)
        assertNull(model.toast)
        model.type("=1+2", SheetsModel.Move.NONE)
        assertEquals("at the commit, before any save", com.usesenko.app.R.string.sheets_csv_formula_note, model.toast)
        assertEquals("on screen, not the app's toast", emptyList<Int>(), notes)
        assertTrue(model.flush())
        assertNull("no alert after the save", model.alert)
        model.toast = null
        model.type("=2+3", SheetsModel.Move.NONE)
        assertTrue(model.flush())
        assertNull("only once", model.toast)

        // Back with the formula still in the bar: the close commits it, and the note outlives the screen.
        val backNotes = mutableListOf<Int>()
        val other = opened(FakeSheetsSession(), "Other.csv", onNote = { backNotes += it })
        other.load()
        runCurrent()
        other.beginEdit("=A1*2")
        other.close()
        assertEquals(listOf(com.usesenko.app.R.string.sheets_csv_formula_note), backNotes)
        settle()
    }

    /**
     * Final review M1: a draft typed while a sheet switch waits for the lane (an edit holds it) is committed to
     * the cell it was typed in, on the old sheet, before the switch lands; Return afterwards writes nothing more.
     */
    @Test fun aDraftTypedDuringASheetSwitchStaysOnItsSheet() = runTest {
        val fake = FakeSheetsSession().apply { sheetNames = listOf("Q1", "Q2") }
        val model = opened(fake)
        model.load()
        runCurrent()
        fake.hold = CompletableDeferred()
        model.type("1", SheetsModel.Move.NONE)
        runCurrent()
        model.selectSheet(1)
        // Still looking at Q1: C7, typed into.
        model.select(6, 2)
        model.beginEdit("500")
        runCurrent()
        assertEquals("the switch waits for the edit", 0, model.sheet)
        fake.hold!!.complete(Unit)
        settle()
        assertEquals(1, model.sheet)
        assertFalse("the draft was committed before the sheet changed", model.editing)
        model.commit(SheetsModel.Move.DOWN)
        settle()
        assertEquals(listOf("0!A1=1", "0!C7=500"), fake.sets)
        assertEquals(0, fake.stale)
    }

    /**
     * Make a Copy keeps the file's own format, so an `.xlsm`'s copy keeps its macros; a macro workbook named
     * `.xlsx` is copied as `.xlsm` (R2 carry-over), so the copy keeps what the original's save would drop.
     */
    @Test fun aCopyKeepsTheFormatAndAMacroXlsxBecomesXlsm() = runTest {
        val kept = listOf(SheetWarning("macros_kept", "macros (VBA project) were kept but not executed", SheetWarning.Effect.KEPT, summary = "Macros"))
        val fake = FakeSheetsSession().apply { openWarnings = kept }
        val model = opened(fake, "Macros.xlsm")
        model.load()
        runCurrent()
        assertNull("macros kept in an .xlsm: editable", model.readOnly)
        assertTrue("an .xlsm loses nothing: no prompt", model.dropped.isEmpty())
        assertEquals("Macros copy.xlsm", model.saveCopy()?.name)
        assertEquals(listOf("xlsm"), fake.formats)

        val named = FakeSheetsSession().apply { openWarnings = kept }
        val xlsx = opened(named, "Orders.xlsx")
        xlsx.load()
        runCurrent()
        assertNull(xlsx.readOnly)
        assertEquals(listOf("macros_left_out"), xlsx.dropped.map { it.code })
        assertEquals("Orders copy.xlsm", xlsx.saveCopy()?.name)
        assertEquals(listOf("xlsm"), named.formats)
    }

    /** N2: Undo with nothing to undo is silent; a real engine failure on Undo shows the commit's alert. */
    @Test fun undoIsQuietOnlyWithNothingToUndo() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        runCurrent()
        model.undo()
        model.redo()
        settle()
        assertNull("nothing to undo or redo: no alert", model.alert)
        assertTrue("the empty history was checked, not run", fake.log.none { it.startsWith("edit.undo") || it.startsWith("edit.redo") })

        model.type("1", SheetsModel.Move.NONE)
        settle()
        fake.undoError = "limit"
        model.undo()
        settle()
        assertEquals(com.usesenko.app.R.string.sheets_error_limit, model.alert?.title)
        assertEquals("The undo is too large", model.alert?.detail)
        assertEquals("1", fake.cells["A1"])
    }
}
