package com.usesenko.app.office.sheets

import com.usesenko.app.R
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.agent.SheetsAgentFailure
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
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

/** The Document menu's commands on the open spreadsheet's file: the save state, Rename, Copy, Delete and Gridlines. */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsFileCommandsTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val folder = File(root, "Documents")
    private val store = DocumentStore(folder)
    private val fake = FakeSheetsSession()
    private val moves = mutableListOf<Pair<String, String>>()
    private val lost = mutableListOf<File>()
    private val notes = mutableListOf<Int>()

    @After fun tearDown() {
        Dispatchers.resetMain()
        root.deleteRecursively()
    }

    private suspend fun TestScope.opened(elsewhere: Boolean = false): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val model = SheetsModel(
            store.create("Budget", byteArrayOf(1), "xlsx"), store, backgroundScope, backgroundScope, openElsewhere = elsewhere,
            open = { _, _ -> fake }, localeJson = { "{}" }, onCloseFailed = { lost += it }, onNote = { notes += it },
            onFileMoved = { old, new -> moves += old.name to new.name },
        )
        model.load()
        settle()
        return model
    }

    /** Runs everything queued, the save debounce and the file work on Dispatchers.IO included. */
    private fun TestScope.settle() = repeat(6) {
        runCurrent()
        Thread.sleep(15)
        advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
        runCurrent()
    }

    private fun SheetsModel.type(text: String) {
        beginEdit(text)
        commit(SheetsModel.Move.DOWN)
    }

    private val files: Set<String> get() = folder.list().orEmpty().filter { !it.startsWith(".") }.toSet()

    @Test fun anEditIsUnsavedUntilItsSaveLands() = runTest {
        val model = opened()
        assertFalse(model.unsaved)
        model.type("5")
        runCurrent()
        assertTrue(model.unsaved)
        settle()
        assertFalse(model.unsaved)
        fake.failSave = true
        model.type("6")
        settle()
        assertTrue(model.unsaved)
        assertTrue(model.saveFailed)
    }

    @Test fun aRenameMovesTheFileAndLaterEditsSaveThere() = runTest {
        val model = opened()
        model.type("5")
        model.rename("Plan")
        settle()
        assertEquals("Plan.xlsx", model.file.name)
        assertEquals(listOf("Budget.xlsx" to "Plan.xlsx"), moves)
        val saves = fake.formats.size
        model.type("6")
        settle()
        assertTrue(fake.formats.size > saves)
        assertEquals("the save made no second file", setOf("Plan.xlsx"), files)
        assertEquals(0, model.renamesRefused)
    }

    /** A name the file already has, once cleaned, is refused, so the menu's field shows the document's own name again. */
    @Test fun aRenameThatChangesNothingIsCountedAsRefused() = runTest {
        val model = opened()
        model.rename("  Budget ")
        settle()
        assertEquals("Budget.xlsx", model.file.name)
        assertEquals(1, model.renamesRefused)
        assertTrue(moves.isEmpty())
        assertNull(model.alert)
    }

    @Test fun whileSenkoHoldsTheSheetItsFileStays() = runTest {
        val model = opened()
        assertTrue(model.holdForAsk(this))
        model.rename("Plan")
        assertEquals(R.string.office_ask_busy, model.toast)
        assertNull(model.duplicate())
        assertFalse(model.delete())
        settle()
        assertEquals(setOf("Budget.xlsx"), files)
        assertEquals(1, model.renamesRefused)
    }

    @Test fun aCopyHoldsTheDraftAndTheOriginalStaysOpen() = runTest {
        val model = opened()
        model.beginEdit("7")
        var copy: File? = null
        backgroundScope.launch { copy = model.duplicate() }
        settle()
        assertEquals("Budget copy.xlsx", copy?.name)
        assertEquals("Budget.xlsx", model.file.name)
        assertEquals("the draft was saved first", "7", fake.cells["A1"] ?: fake.cells.values.single())
        assertFalse(model.unsaved)
        assertEquals(SheetsModel.ToolNote(R.string.office_saved_copy, "Budget copy"), model.toolNote)
        assertTrue(folder.resolve("Budget copy.xlsx").readBytes().contentEquals(model.file.readBytes()))
    }

    @Test fun aCopyOfWhatCouldNotBeSavedIsNotMade() = runTest {
        val model = opened()
        fake.failSave = true
        model.type("5")
        var done = false
        backgroundScope.launch { assertNull(model.duplicate()); done = true }
        settle()
        assertTrue(done)
        assertEquals(setOf("Budget.xlsx"), files)
        assertNotNull(model.alert)
    }

    /** An edit still waiting for its save never brings a deleted file back, and closing reports nothing lost. */
    @Test fun aDeletedFileStaysDeleted() = runTest {
        val model = opened()
        model.type("5")
        var gone = false
        backgroundScope.launch { gone = model.delete() }
        settle()
        assertTrue(gone)
        assertTrue(model.deleted)
        model.close()
        settle()
        assertEquals(emptySet<String>(), files)
        assertTrue(lost.isEmpty())
        assertFalse(model.ownsFile)
        val refused = runCatching { model.agentEdit("{}", null) }.exceptionOrNull()
        assertTrue("$refused", refused is SheetsAgentFailure)
    }

    /** A second screen of the same file reads it only: renaming or deleting belongs to the first. */
    @Test fun aReadOnlyScreenDoesNotOwnTheFile() = runTest {
        val model = opened(elsewhere = true)
        assertFalse(model.ownsFile)
        model.rename("Plan")
        assertFalse(model.delete())
        settle()
        assertEquals(setOf("Budget.xlsx"), files)
    }

    @Test fun gridlinesAreOneCommand() = runTest {
        val model = opened()
        model.setGridlines(false)
        settle()
        assertEquals(listOf(false), fake.params.filter { it.first == "view.gridlines" }.map { it.second.getBoolean("on") })
    }
}
