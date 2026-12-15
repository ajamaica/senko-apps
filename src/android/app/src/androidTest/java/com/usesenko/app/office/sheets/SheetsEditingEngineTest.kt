package com.usesenko.app.office.sheets

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.sheets.core.SheetInfo
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * R3 Part 1 against the real engine: the Sheets model over the Kotlin wrapper (EngineSession), sending every
 * command Part 1 sends, and the viewport of the saved file read back by a fresh engine after each. Runs on
 * emulator-5584 only.
 */
@RunWith(AndroidJUnit4::class)
class SheetsEditingEngineTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val folder = File(instrumentation.targetContext.cacheDir, "sheets-editing-${System.nanoTime()}").apply { mkdirs() }
    private val store = DocumentStore(folder)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val clipboard = SheetClipboardAccess.memory()
    private lateinit var model: SheetsModel

    @After fun tearDown() {
        if (::model.isInitialized) {
            onMain { model.close() }
            runBlocking { SheetsSaves.await(model.file) }
        }
        scope.cancel()
        folder.deleteRecursively()
    }

    private fun <T> onMain(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    /** Runs [block] in the model's scope on the main thread and waits for it. */
    private fun <T> await(block: suspend () -> T): T {
        val done = CompletableDeferred<T>()
        onMain { scope.launch { runCatching { block() }.fold(done::complete, done::completeExceptionally) } }
        return runBlocking { withTimeout(30_000) { done.await() } }
    }

    /** Lets every queued change land (a sheet change queues its tab reload after it), and saves. */
    private fun settle() {
        repeat(3) {
            await { model.flush() }
            instrumentation.waitForIdleSync()
            Thread.sleep(150)
        }
        assertNull("no engine failure: ${onMain { model.alert }}", onMain { model.alert })
    }

    private fun act(block: SheetsModel.() -> Unit) {
        onMain { model.block() }
        settle()
    }

    private fun open(file: File) {
        model = onMain { SheetsModel(file, store, scope, scope, clipboard = clipboard) }
        await { model.load() }
        settle()
        assertEquals(SheetsModel.Phase.Ready, onMain { model.phase })
    }

    private fun blank(): File {
        val bytes = runBlocking { SheetsEngine.create().use { it.save("xlsx").bytes } }
        return store.create("Editing", bytes, "xlsx")
    }

    private fun type(row: Int, col: Int, text: String) = act {
        select(row, col)
        beginEdit(text)
        commit(SheetsModel.Move.NONE)
    }

    /** The saved file's cells on [sheet], by A1, as a fresh engine shows them. */
    private fun stored(sheet: Int = 0): Map<String, String> = runBlocking {
        SheetsEngine.open(model.file.name, model.file.readBytes()).use { engine ->
            engine.viewport(SheetViewport.Request(sheet, 0, 0, 30, 20)).cells.filter { it.text.isNotEmpty() }.associate { cellName(it.row, it.col) to it.text }
        }
    }

    private fun storedSheets(): List<SheetInfo> = runBlocking {
        SheetsEngine.open(model.file.name, model.file.readBytes()).use { it.sheets().sheets }
    }

    @Test fun clipboardFillAndStructureCommandsChangeTheSheet() {
        open(blank())
        type(0, 0, "Tea"); type(0, 1, "3"); type(1, 0, "Rice"); type(1, 1, "1.5")
        assertEquals(mapOf("A1" to "Tea", "B1" to "3", "A2" to "Rice", "B2" to "1.5"), stored())

        // Copy: text and HTML on the clipboard as one item; Paste at D1 selects what it filled.
        act { drag(SheetSelection.between(0, 0, 1, 1)); settle(); perform(SheetAction.COPY) }
        assertEquals("Tea\t3\nRice\t1.5\n", clipboard.read()?.text)
        assertNotNull("GridCraft's styled table", clipboard.read()?.html)
        assertEquals(SheetRange(0, 0, 2, 2), onMain { model.copied })
        assertTrue("Paste Values is offered after a copy", onMain { model.commands.enabled("edit.pasteSpecial") })
        act { select(0, 3); perform(SheetAction.PASTE) }
        assertEquals("Tea", stored()["D1"])
        assertEquals("1.5", stored()["E2"])
        assertEquals(SheetRange(0, 3, 2, 2), onMain { model.selection.range })
        assertNull(onMain { model.copied })

        // Paste Values from GridCraft's copy.
        act { select(4, 0); perform(SheetAction.PASTE_VALUES) }
        assertEquals("Tea", stored()["A5"])
        assertEquals("1.5", stored()["B6"])

        // Cut moves at the paste.
        act { drag(SheetSelection.between(1, 0, 1, 1)); settle(); perform(SheetAction.CUT) }
        act { select(6, 0); perform(SheetAction.PASTE) }
        assertEquals("Rice", stored()["A7"])
        assertNull("the cut cells are empty", stored()["A2"])

        // The fill handle continues a series; Fill Down and Fill Right copy.
        type(0, 7, "1"); type(1, 7, "2")
        act { drag(SheetSelection.between(0, 7, 1, 7)); settle(); perform(SheetAction.FILL) }
        assertTrue(onMain { model.filling })
        act { fill(SheetRange(0, 7, 5, 1)) }
        assertEquals("5", stored()["H5"])
        assertFalse(onMain { model.filling })
        type(0, 8, "x")
        act { drag(SheetSelection.between(0, 8, 2, 8)); settle(); perform(SheetAction.FILL_DOWN) }
        assertEquals("x", stored()["I3"])
        type(0, 9, "y")
        act { drag(SheetSelection.between(0, 9, 0, 11)); settle(); perform(SheetAction.FILL_RIGHT) }
        assertEquals("y", stored()["L1"])

        // Clear Contents.
        act { drag(SheetSelection.between(0, 8, 2, 8)); settle(); perform(SheetAction.CLEAR) }
        assertNull(stored()["I1"])
        assertNull(stored()["I3"])

        // Insert and delete rows and columns.
        act { select(0, 0); perform(SheetAction.INSERT_ROWS) }
        assertEquals("Tea", stored()["A2"])
        assertNull(stored()["A1"])
        act { selectRows(0, 0); perform(SheetAction.DELETE_ROWS) }
        assertEquals("Tea", stored()["A1"])
        assertEquals(SheetSelection.cell(0, 0), onMain { model.selection })
        act { select(0, 0); perform(SheetAction.INSERT_COLUMNS) }
        assertEquals("Tea", stored()["B1"])
        act { selectColumns(0, 0); perform(SheetAction.DELETE_COLUMNS) }
        assertEquals("Tea", stored()["A1"])

        // Sort and filter.
        type(0, 13, "3"); type(1, 13, "1"); type(2, 13, "2")
        act { drag(SheetSelection.between(0, 13, 2, 13)); settle(); perform(SheetAction.SORT_ASCENDING) }
        assertEquals(listOf("1", "2", "3"), listOf("N1", "N2", "N3").map { stored()[it] })
        act { perform(SheetAction.SORT_DESCENDING) }
        assertEquals(listOf("3", "2", "1"), listOf("N1", "N2", "N3").map { stored()[it] })
        act { select(0, 13); perform(SheetAction.FILTER) }

        // Undo and Redo follow SS_COMMANDS.
        assertTrue(onMain { model.canUndo })
        act { undo() }
        act { undo() }
        assertEquals("the descending sort undone", listOf("1", "2", "3"), listOf("N1", "N2", "N3").map { stored()[it] })
        assertTrue(onMain { model.canRedo })
        act { redo() }
        assertEquals(listOf("3", "2", "1"), listOf("N1", "N2", "N3").map { stored()[it] })

        // One cell: Sort sorts the cell's region (GridCraft's rule), its cell set as the selection in the same hold.
        act { select(1, 13); perform(SheetAction.SORT_ASCENDING) }
        assertEquals(listOf("1", "2", "3"), listOf("N1", "N2", "N3").map { stored()[it] })

        // Whole columns keep their rows: column P copied into column R lands in the same rows.
        type(3, 15, "p4"); type(4, 15, "p5")
        act { selectColumns(15, 15); perform(SheetAction.COPY) }
        act { selectColumns(17, 17); perform(SheetAction.PASTE) }
        assertEquals("p4", stored()["R4"])
        assertEquals("p5", stored()["R5"])
        assertNull(stored()["R1"])
        // Whole rows too: row 4 copied into row 12 keeps its columns.
        act { selectRows(3, 3); perform(SheetAction.COPY) }
        act { selectRows(11, 11); perform(SheetAction.PASTE) }
        assertEquals("p4", stored()["P12"])
        // Fill Down on whole columns starts from row 1.
        type(0, 18, "top")
        act { selectColumns(18, 18); perform(SheetAction.FILL_DOWN) }
        assertEquals("top", stored()["S5"])
    }

    @Test fun sheetTabCommandsChangeTheWorkbook() {
        open(blank())
        act { addSheet() }
        assertEquals(listOf("Sheet1", "Sheet2"), storedSheets().map { it.name })
        assertEquals(1, onMain { model.sheet })
        // Typing on the sheet shown lands there (GridCraft's active sheet follows the tabs).
        type(0, 0, "on two")
        assertEquals("on two", stored(1)["A1"])
        assertNull(stored(0)["A1"])

        var refusal: SheetsModel.NameRefusal? = null
        var answered = false
        act { renameSheet(1, "a/b") { refusal = it; answered = true } }
        assertTrue(answered)
        assertEquals("invalid_char", refusal?.reason)
        assertTrue("the engine's words come too", refusal?.message.orEmpty().isNotBlank())
        answered = false
        act { renameSheet(1, "sheet1") { refusal = it; answered = true } }
        assertEquals("duplicate", refusal?.reason)
        act { renameSheet(1, "Data") { refusal = it } }
        assertNull(refusal)
        assertEquals(listOf("Sheet1", "Data"), storedSheets().map { it.name })

        act { duplicateSheet(1) }
        assertEquals(listOf("Sheet1", "Data", "Data (2)"), storedSheets().map { it.name })
        assertEquals("on two", stored(2)["A1"])
        act { moveSheet(2, -1) }
        assertEquals(listOf("Sheet1", "Data (2)", "Data"), storedSheets().map { it.name })
        act { hideSheet(0) }
        assertEquals(SheetInfo.Visibility.HIDDEN, storedSheets()[0].visibility)
        act { unhideSheet(0) }
        assertEquals(SheetInfo.Visibility.VISIBLE, storedSheets()[0].visibility)
        act { deleteSheet(1) }
        assertEquals(listOf("Sheet1", "Data"), storedSheets().map { it.name })
        act { undo() }
        assertEquals(listOf("Sheet1", "Data (2)", "Data"), onMain { model.sheets.map { it.name } })
    }

    /** U-3 with the real engine: a viewer file with a dropped warning asks, and Edit a Copy writes a copy. */
    @Test fun editACopyOfAFileThatDropsContent() {
        val bytes = instrumentation.context.assets.open("sheets/viewer/v01-date-filter.xlsx").use { it.readBytes() }
        val file = File(folder, "Filters.xlsx").apply { writeBytes(bytes) }
        open(file)
        assertEquals(listOf("date_filters"), onMain { model.dropped.map { it.code } })
        onMain { model.beginEdit("1") }
        assertTrue(onMain { model.prompting })
        val copy = await { model.editCopy() }
        assertEquals("Filters copy.xlsx", copy?.name)
        assertTrue("the original is untouched", bytes.contentEquals(file.readBytes()))
        val reopened = runBlocking { SheetsEngine.open(copy!!.name, copy.readBytes()).use { it.sheets().sheets.size } }
        assertTrue(reopened >= 1)
        // Keep Editing on the original then edits it, and asks no more.
        onMain { model.beginEdit("1") }
        onMain { model.keepEditing() }
        act { commit(SheetsModel.Move.NONE) }
        assertFalse(bytes.contentEquals(file.readBytes()))
        onMain { model.beginEdit("2") }
        assertFalse(onMain { model.prompting })
    }
}
