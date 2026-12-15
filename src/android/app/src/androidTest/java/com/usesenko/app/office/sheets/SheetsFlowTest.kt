package com.usesenko.app.office.sheets

import android.accessibilityservice.AccessibilityService
import android.app.Activity
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.ui.OfficeDocumentsScreen
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The Sheets screens end to end on the emulator (emulator-5584 only): Office → Sheets → + → New
 * Spreadsheet → `=1+2` in A1 → A1 shows 3 → back → the file is listed → reopening shows 3; U-3's prompt on a
 * file whose save would drop content (Keep Editing, Edit a Copy, Cancel); and R3 Part 1's editing: handles,
 * Copy and Paste, Insert a row, Rename a sheet. Driven through accessibility (UiAutomation), so
 * the grid's per-cell nodes are checked as TalkBack reads them. iOS mirror: SheetsUITests.
 */
@RunWith(AndroidJUnit4::class)
class SheetsFlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private var host: ActivityScenario<OfficeEditorActivity>? = null
    private lateinit var before: Set<String>
    private val made = mutableListOf<File>()

    @Before fun setUp() {
        requireEnglishStrings()
        documents.mkdirs()
        before = documents.list().orEmpty().toSet()
    }

    @After fun tearDown() {
        back()
        host?.close()
        // Only what this test made; the user's documents stay.
        documents.listFiles().orEmpty().filter { it.name !in before }.forEach { it.delete() }
        made.forEach { it.delete() }
        // The list remembers its last tab; other tests expect the Docs list.
        OfficeEnvironment.preferences(context).edit().remove(com.usesenko.app.office.ui.TAB_PREFERENCE).commit()
    }

    private fun back() {
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        idle(500)
    }

    /** The Office list, hosted in a test window (as OfficeAccessibilityAuditTest does). */
    private fun showOfficeList() {
        val holder = File(context.cacheDir, "sheets-flow-host").apply { mkdirs() }
        val doc = File(holder, "Host.docx").apply { writeBytes(OfficeTestAssets.file("templates/blank.docx").readBytes()) }
        made += doc
        host = ActivityScenario.launch(OfficeEditorActivity.intent(context, doc))
        host!!.onActivity { (it as ComponentActivity).setContent { SenkoTheme(darkTheme = false) { OfficeDocumentsScreen {} } } }
        waitFor { node("office.kind") } ?: throw AssertionError("no Office list")
    }

    /** What [cell] holds in the file on disk (its formula or typed text), read by a fresh engine. */
    private fun storedInput(file: File, cell: String): String? = runCatching {
        runBlocking {
            SheetsEngine.open(file.name, file.readBytes()).use { engine ->
                val revision = engine.inspect().json().getLong("revision")
                val answer = engine.run("""{"id":"cell.get","params":{"cell":"$cell"}}""", revision).json().getJSONObject("result")
                if (answer.isNull("input")) null else answer.getString("input")
            }
        }
    }.getOrNull()

    private fun cellText(name: String): String? = node("sheets.cell.$name")?.contentDescription?.toString()

    private fun waitForCell(name: String, description: String): String? =
        waitFor(10_000) { cellText(name)?.takeIf { it == description } }

    private fun typeInFormulaBar(text: String) {
        click("sheets.formula")
        val field = waitFor { node("sheets.formula.field") } ?: throw AssertionError("no formula field")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) { "the formula field refused the text" }
        idle(200)
        click("sheets.formula.commit")
    }

    @Test fun newSpreadsheetTakesAFormulaAndKeepsItAfterReopening() {
        showOfficeList()
        click("office.tab.sheets")
        click("office.add")
        click("office.new.sheet")
        waitFor(15_000) { node("sheets.grid") } ?: throw AssertionError("the Sheets screen never showed")
        val created = waitFor { documents.listFiles().orEmpty().firstOrNull { it.name !in before && it.name.endsWith(".xlsx") } }
        assertNotNull("New Spreadsheet wrote an .xlsx into Documents", created)
        assertTrue(created!!.name.matches(Regex("""Spreadsheet( \d+)?\.xlsx""")))
        assertNotNull("a new spreadsheet is editable", waitFor { node("sheets.formula") })
        assertEquals(null, node("sheets.readonly"))

        typeInFormulaBar("=1+2")
        assertEquals("A1, 3, formula", waitForCell("A1", "A1, 3, formula"))
        // Return moved the selection down to A2.
        assertNotNull(waitFor { node("sheets.namebox")?.contentDescription?.toString()?.takeIf { it.endsWith("A2") } })

        back()
        val row = "office.sheet.${created.name}"
        waitFor(10_000) { node(row) } ?: throw AssertionError("the new spreadsheet isn't listed")
        // Closing saved the edit: the file itself holds the formula.
        val saved = waitFor(10_000) { storedInput(created, "A1").takeIf { it == "=1+2" } }
        assertEquals("=1+2", saved)

        click(row)
        assertEquals("reopened", "A1, 3, formula", waitForCell("A1", "A1, 3, formula"))
    }

    /** Final review M5: with Sheets remembered, New Document switches the list back to Docs, where the document is. */
    @Test fun newDocumentSwitchesTheListBackToDocs() {
        val preferences = OfficeEnvironment.preferences(context)
        preferences.edit().putString(com.usesenko.app.office.ui.TAB_PREFERENCE, "sheets").commit()
        showOfficeList()
        waitFor { node("office.sheets.list") ?: node("office.empty.newsheet") } ?: throw AssertionError("the list doesn't open on Sheets")
        click("office.add")
        click("office.new.document")
        click("office.template.blank")
        val created = waitFor(15_000) { documents.listFiles().orEmpty().firstOrNull { it.name !in before && it.name.endsWith(".docx") } }
        assertNotNull("New Document wrote a .docx into Documents", created)
        assertEquals("docs", preferences.getString(com.usesenko.app.office.ui.TAB_PREFERENCE, null))
        idle(1_000)
        back()
        waitFor(10_000) { node("office.document.${created!!.nameWithoutExtension}") }
            ?: throw AssertionError("the new document isn't in the list shown on the way back")
    }

    private fun launch(file: File): ActivityScenario<Activity> {
        val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file))
        waitFor(15_000) { node("sheets.grid") } ?: throw AssertionError("the Sheets screen never showed")
        return scenario
    }

    private fun viewerFile(name: String, asset: String = "sheets/viewer/v01-date-filter.xlsx"): File {
        val file = File(documents, name)
        file.writeBytes(instrumentation.context.assets.open(asset).use { it.readBytes() })
        made += file
        return file
    }

    /**
     * U-3, Keep Editing: a viewer file whose open drops content edits, after one prompt that names what saving
     * removes. The edit then goes ahead and saves, and nothing asks again.
     */
    @Test fun aFileThatDropsContentAsksOnceThenEdits() {
        val file = viewerFile("Sheets flow filters.xlsx")
        val scenario = launch(file)
        try {
            assertEquals("no Read only pill any more", null, node("sheets.readonly"))
            assertNotNull("the open's note", waitFor { node("sheets.notice") })
            val before = file.readBytes()
            click("sheets.formula")
            assertNotNull("the prompt", waitFor { node("sheets.u3") })
            assertEquals("the field waits for the answer", null, node("sheets.formula.field"))
            click("sheets.u3.keep")
            val field = waitFor { node("sheets.formula.field") } ?: throw AssertionError("Keep Editing didn't start the edit")
            val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "kept") }
            check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args))
            idle(200)
            click("sheets.formula.commit")
            assertNotNull("saved", waitFor(10_000) { file.readBytes().takeIf { !it.contentEquals(before) } })
            // Never again in this open.
            click("sheets.formula")
            assertNotNull(waitFor { node("sheets.formula.field") })
            assertEquals(null, node("sheets.u3"))
        } finally {
            scenario.close()
        }
    }

    /** U-3, Edit a Copy: a copy beside the original opens in its place; the original stays as it was. */
    @Test fun editACopyOpensACopyAndLeavesTheOriginal() {
        val file = viewerFile("Sheets flow report.xlsx")
        val before = file.readBytes()
        val scenario = launch(file)
        try {
            click("sheets.formula")
            waitFor { node("sheets.u3") } ?: throw AssertionError("no prompt")
            click("sheets.u3.copy")
            val copy = File(documents, "Sheets flow report copy.xlsx")
            made += copy
            assertNotNull("the copy is written", waitFor(10_000) { copy.takeIf { it.exists() } })
            // The copy's screen replaces the original's, and the original is untouched.
            assertNotNull(waitFor(15_000) { node("sheets.grid") })
            idle(1_000)
            assertTrue("the original is untouched", before.contentEquals(file.readBytes()))
        } finally {
            scenario.close()
        }
    }

    /** Cancel applies nothing and stays in the original. */
    @Test fun cancelAppliesNothing() {
        val file = viewerFile("Sheets flow cancel.xlsx")
        val before = file.readBytes()
        val scenario = launch(file)
        try {
            click("sheets.formula")
            click("sheets.u3.cancel")
            idle(500)
            assertEquals(null, node("sheets.u3"))
            assertEquals(null, node("sheets.formula.field"))
            assertTrue(before.contentEquals(file.readBytes()))
        } finally {
            scenario.close()
        }
    }

    /** A new spreadsheet with A1 = 1 and A2 = 2, on screen. */
    private fun newSheetWithTwoValues(): ActivityScenario<Activity> {
        val bytes = runBlocking { SheetsEngine.create().use { it.save("xlsx").bytes } }
        val file = File(documents, "Sheets flow edit.xlsx").apply { writeBytes(bytes) }
        made += file
        val scenario = launch(file)
        typeInFormulaBar("1")
        typeInFormulaBar("2")
        waitForCell("A2", "A2, 2") ?: throw AssertionError("A2 isn't 2")
        return scenario
    }

    /** Drags on the screen from ([x0], [y0]) to ([x1], [y1]) in screen pixels, as a finger does. */
    private fun drag(x0: Float, y0: Float, x1: Float, y1: Float) {
        val start = SystemClock.uptimeMillis()
        fun send(action: Int, x: Float, y: Float, at: Long) {
            val event = MotionEvent.obtain(start, at, action, x, y, 0)
            event.source = InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        send(MotionEvent.ACTION_DOWN, x0, y0, start)
        val steps = 12
        for (i in 1..steps) {
            send(MotionEvent.ACTION_MOVE, x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps, start + i * 16L)
            SystemClock.sleep(16)
        }
        send(MotionEvent.ACTION_UP, x1, y1, start + (steps + 1) * 16L)
        idle(400)
    }

    private fun bounds(tag: String): Rect = Rect().also { (waitFor { node(tag) } ?: throw AssertionError("no $tag")).getBoundsInScreen(it) }

    /**
     * A cell's rectangle on screen, once it stops moving (the keyboard closing resizes the grid). Since R5 a cell's
     * node is exactly its drawn cell, however short (R3's TalkBack offset is fixed; see [shortRowsAreReportedWhereTheyAreDrawn]).
     */
    private fun stableBounds(tag: String): Rect {
        var last = bounds(tag)
        repeat(20) {
            idle(300)
            val now = bounds(tag)
            if (now == last) return now
            last = now
        }
        return last
    }

    /**
     * R5, the R3 carry-over: TalkBack's touch exploration finds a cell by its node's bounds. Compose used to grow a
     * clickable node under 48 dp around its centre for touch, so a 15 pt row was reported about a row high and a
     * finger landed on the row below. Each cell's node is now exactly where it is drawn: rows follow on without a gap
     * or an overlap, each 15 pt tall, the first one just under the column headers, and columns likewise.
     */
    @Test fun shortRowsAreReportedWhereTheyAreDrawn() {
        val scenario = newSheetWithTwoValues()
        try {
            val density = context.resources.displayMetrics.density
            val grid = stableBounds("sheets.grid")
            val a1 = stableBounds("sheets.cell.A1")
            val a2 = stableBounds("sheets.cell.A2")
            val a3 = stableBounds("sheets.cell.A3")
            val b1 = stableBounds("sheets.cell.B1")
            val row = 15 * density
            for ((name, r) in listOf("A1" to a1, "A2" to a2, "A3" to a3)) {
                assertTrue("$name is one 15 pt row tall: $r", kotlin.math.abs(r.height() - row) <= 2f)
            }
            assertTrue("A1 starts under the 24 dp column headers: $a1 in $grid", kotlin.math.abs(a1.top - grid.top - 24 * density) <= 2f)
            assertTrue("A2 starts where A1 ends: $a1 $a2", kotlin.math.abs(a2.top - a1.bottom) <= 1)
            assertTrue("A3 starts where A2 ends: $a2 $a3", kotlin.math.abs(a3.top - a2.bottom) <= 1)
            assertTrue("B1 starts where A1 ends: $a1 $b1", kotlin.math.abs(b1.left - a1.right) <= 1)
            assertEquals("B1 is on A1's row", a1.top, b1.top)
            // The centre of each node is in its own row: a tap there selects that cell (A3 is active after the typing, so
            // A2 and A1, the rows above it).
            press(a2.exactCenterX(), a2.exactCenterY(), 60)
            assertNotNull("A2's centre selects A2: ${nameBox()}", waitFor { nameBox()?.takeIf { it.endsWith("A2") } })
            press(a1.exactCenterX(), a1.exactCenterY(), 60)
            assertNotNull("A1's centre selects A1: ${nameBox()}", waitFor { nameBox()?.takeIf { it.endsWith("A1") } })
        } finally {
            scenario.close()
        }
    }

    private fun nameBox(): String? = node("sheets.namebox")?.contentDescription?.toString()

    /** Opens the context menu on the selection: a click on a selected cell, as a tap on it. */
    private fun openMenuOn(cell: String) {
        click("sheets.cell.$cell")
        if (node("sheets.menu.copy") == null) click("sheets.cell.$cell")
        waitFor { node("sheets.menu.copy") } ?: throw AssertionError("no context menu")
    }

    /** R3 Part 1: select a range with the handles, then Copy, and Paste elsewhere. */
    @Test fun aRangeSelectedWithTheHandlesCopiesAndPastes() {
        val scenario = newSheetWithTwoValues()
        try {
            click("sheets.cell.A1")
            waitFor { nameBox()?.takeIf { it.endsWith("A1") } } ?: throw AssertionError("A1 isn't selected")
            val a1 = stableBounds("sheets.cell.A1")
            val a2 = stableBounds("sheets.cell.A2")

            // The end handle sits on A1's bottom-right corner: drag it to A2.
            drag(a1.right - 2f, a1.bottom - 2f, a2.exactCenterX(), a2.exactCenterY())
            assertNotNull("the handles selected A1:A2", waitFor { nameBox()?.takeIf { it.endsWith("A1:A2") } })
            openMenuOn("A1")
            click("sheets.menu.copy")
            click("sheets.cell.C1")
            openMenuOn("C1")
            click("sheets.menu.paste")
            assertEquals("C1, 1", waitForCell("C1", "C1, 1"))
            assertEquals("C2, 2", waitForCell("C2", "C2, 2"))
        } finally {
            scenario.close()
        }
    }

    /** Holds a finger on the screen at ([x], [y]) for [ms], then lifts it. */
    private fun press(x: Float, y: Float, ms: Long) {
        val start = SystemClock.uptimeMillis()
        fun send(action: Int, at: Long) {
            val event = MotionEvent.obtain(start, at, action, x, y, 0)
            event.source = InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        send(MotionEvent.ACTION_DOWN, start)
        SystemClock.sleep(ms)
        send(MotionEvent.ACTION_UP, start + ms)
        idle(500)
    }

    /** Touch: a long press on a cell selects it and opens the menu; a tap on the selection opens it too. */
    @Test fun aLongPressOrATapOnTheSelectionOpensTheMenu() {
        val scenario = newSheetWithTwoValues()
        try {
            val c3 = stableBounds("sheets.cell.C3")
            press(c3.exactCenterX(), c3.exactCenterY(), 900)
            assertNotNull("a long press opens the menu", waitFor { node("sheets.menu.copy") })
            instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
            idle(500)
            assertEquals(null, node("sheets.menu.copy"))
            // Read once the menu (a popup over the screen) is gone.
            assertNotNull("the pressed cell is selected: ${nameBox()}", waitFor { nameBox()?.takeIf { it.endsWith("C3") } })
            press(c3.exactCenterX(), c3.exactCenterY(), 60)
            assertNotNull("a tap on the selected cell opens the menu", waitFor { node("sheets.menu.copy") })
        } finally {
            scenario.close()
        }
    }

    /** R3 Part 1: Insert a row above A1 moves 1 and 2 down. */
    @Test fun insertARow() {
        val scenario = newSheetWithTwoValues()
        try {
            click("sheets.cell.A1")
            openMenuOn("A1")
            click("sheets.menu.insert")
            click("sheets.menu.insertrows")
            assertEquals("A2, 1", waitForCell("A2", "A2, 1"))
            assertEquals("A3, 2", waitForCell("A3", "A3, 2"))
            assertEquals("A1, blank", waitForCell("A1", "A1, blank"))
        } finally {
            scenario.close()
        }
    }

    /** R3 Part 1: rename a sheet; `a/b` is refused with the reason under the field, and the dialog stays. */
    @Test fun renameASheetAndSeeTheRefusal() {
        val scenario = newSheetWithTwoValues()
        try {
            val tab = waitFor { node("sheets.tab.Sheet1") } ?: throw AssertionError("no Sheet1 tab")
            check(tab.performAction(AccessibilityNodeInfo.ACTION_LONG_CLICK)) { "the tab refused the long press" }
            click("sheets.tabmenu.rename")
            fun name(text: String) {
                val field = waitFor { node("sheets.rename.field") } ?: throw AssertionError("no name field")
                val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
                check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args))
                idle(200)
                click("sheets.rename.save")
            }
            name("a/b")
            val error = waitFor { node("sheets.rename.error") } ?: throw AssertionError("no refusal shown")
            assertEquals(context.getString(com.usesenko.app.R.string.sheets_name_invalid_char), error.text?.toString())
            assertNotNull("the dialog stays open", node("sheets.rename.field"))
            name("Data")
            assertNotNull(waitFor { node("sheets.tab.Data") })
            assertEquals(null, node("sheets.rename.field"))
        } finally {
            scenario.close()
        }
    }

    // R3 Part 2

    /** A fresh engine's view of [cell] in the saved [file]: its text and whether it is bold. */
    private fun storedCell(file: File, cell: String): Pair<String?, Boolean> = runBlocking {
        val r = com.usesenko.app.office.sheets.core.SheetRange.fromA1(cell)!!
        SheetsEngine.open(file.name, file.readBytes()).use { engine ->
            val v = engine.viewport(SheetViewport.Request(0, 0, 0, 10, 10))
            val c = v.cells.firstOrNull { it.row == r.row && it.col == r.col }
            c?.text to (c?.let(v::styleOf)?.font?.bold == true)
        }
    }

    private val editFile: File get() = File(documents, "Sheets flow edit.xlsx")

    /** Part 2, phones: Bold from the format sheet, and it is still bold after reopening. */
    @Test fun boldFromTheFormatSheetShowsOnReopen() {
        val scenario = newSheetWithTwoValues()
        try {
            click("sheets.cell.A1")
            waitFor { nameBox()?.takeIf { it.endsWith("A1") } } ?: throw AssertionError("A1 isn't selected")
            click("sheets.format")
            waitFor { node("sheets.format.sheet") } ?: throw AssertionError("no format sheet")
            assertEquals("Off", node("sheets.format.bold")?.stateDescription?.toString())
            click("sheets.format.bold")
            assertNotNull("the button follows the cell", waitFor { node("sheets.format.bold")?.takeIf { it.stateDescription?.toString() == "On" } })
            click("sheets.format.close")
        } finally {
            scenario.close()
        }
        assertNotNull("saved bold", waitFor(10_000) { storedCell(editFile, "A1").takeIf { it.second } })
        val again = launch(editFile)
        try {
            // A1 is selected on opening (a click on it would open the menu).
            waitFor { nameBox()?.takeIf { it.endsWith("A1") } } ?: throw AssertionError("A1 isn't selected")
            click("sheets.format")
            assertNotNull("bold on reopen", waitFor { node("sheets.format.bold")?.takeIf { it.stateDescription?.toString() == "On" } })
        } finally {
            again.close()
        }
    }

    /** Part 2: Currency from the Number tab, in the device locale's currency. */
    @Test fun theCurrencyFormat() {
        val scenario = newSheetWithTwoValues()
        try {
            click("sheets.cell.A2")
            click("sheets.format")
            click("sheets.format.tab.number")
            waitFor { node("sheets.format.number.currency.example") } ?: throw AssertionError("no examples")
            click("sheets.format.number.currency")
            click("sheets.format.close")
            val money = SheetNumberFormats.money(java.util.Locale.getDefault())
            val expected = runBlocking {
                SheetsEngine.format(SheetNumberFormats.formatRequest(2.0, SheetNumberFormats.currencyCode(money), "{}")).json().getString("text")
            }
            assertEquals("A2, $expected", waitForCell("A2", "A2, $expected"))
        } finally {
            scenario.close()
        }
        val code = SheetNumberFormats.currencyCode(SheetNumberFormats.money(java.util.Locale.getDefault()))
        fun stored(): String = runBlocking {
            SheetsEngine.open(editFile.name, editFile.readBytes()).use { engine ->
                val revision = engine.inspect().json().getLong("revision")
                engine.run("""{"id":"cell.get","params":{"cell":"A2"}}""", revision).json().getJSONObject("result").getJSONObject("style").getString("num_fmt")
            }
        }
        assertEquals("saved with the locale's code", code, waitFor(10_000) { stored().takeIf { it == code } })
    }

    /** Part 2, wide windows: the ribbon instead of the Format button; Bold and Percent from it. */
    @Test fun theRibbonOnATabletWindow() {
        shell("wm size 2560x1600")
        shell("wm density 320")
        idle(1_500)
        try {
            val scenario = newSheetWithTwoValues()
            try {
                assertNotNull("the ribbon", waitFor { node("sheets.ribbon") })
                assertEquals("no Format button on a wide window", null, node("sheets.format"))
                click("sheets.cell.A1")
                click("sheets.ribbon.bold")
                assertNotNull(waitFor { node("sheets.ribbon.bold")?.takeIf { it.stateDescription?.toString() == "On" } })
                if (node("sheets.ribbon.number") == null) click("sheets.ribbon.more")
                click("sheets.ribbon.number")
                click("sheets.ribbon.number.percent")
                // Close More if the number field was in it.
                if (node("sheets.ribbon") == null) back()
                assertEquals("A1, 100.00%", waitForCell("A1", "A1, 100.00%"))
                // The controls are drawn at the widths SheetRibbon declares (its JVM fit test relies on them).
                fun drawnWidths() = com.usesenko.app.office.editor.OfficeRibbonProbe.widths.map { g -> g.map { Math.round(it).toDouble() } }
                assertEquals("Home", SheetRibbon.widths(SheetRibbon.Tab.HOME), drawnWidths())

                // R3e2: the Data tab, reachable by TalkBack and the keyboard, then Sort Ascending on C2's region.
                val data = waitFor { node("sheets.ribbon.tab.data") } ?: throw AssertionError("no Data tab")
                // TalkBack reads the tab's label (the node's own text, or its Text child's, which it merges).
                val label = data.text?.toString() ?: data.contentDescription?.toString()
                    ?: (0 until data.childCount).mapNotNull { data.getChild(it)?.text?.toString() }.firstOrNull()
                assertEquals("Data", label)
                assertTrue("a tab takes the keyboard focus", data.isFocusable)
                click("sheets.ribbon.tab.data")
                assertNotNull("the Data row", waitFor { node("sheets.ribbon.sortdescending") })
                assertEquals("Data", SheetRibbon.widths(SheetRibbon.Tab.DATA), drawnWidths())
                // Plain numbers (a bold, formatted A1 would read as a header to GridCraft, as to Excel).
                click("sheets.cell.C1")
                listOf("3", "1", "2").forEach(::typeInFormulaBar)
                click("sheets.cell.C2")
                click("sheets.ribbon.sortascending")
                assertEquals("C1, 1", waitForCell("C1", "C1, 1"))
                assertEquals("C2, 2", waitForCell("C2", "C2, 2"))
                assertEquals("C3, 3", waitForCell("C3", "C3, 3"))

                // The tab is the screen's, as Docs' is: a narrow window (folding a Fold) and back keeps Data.
                shell("wm size 1080x2400")
                shell("wm density 420")
                idle(1_500)
                assertEquals("no ribbon on a narrow window", null, node("sheets.ribbon"))
                shell("wm size 2560x1600")
                shell("wm density 320")
                idle(1_500)
                assertNotNull("Data is still the tab", waitFor { node("sheets.ribbon.sortascending") })
                assertTrue(node("sheets.ribbon.tab.data")!!.isSelected)
                click("sheets.ribbon.tab.cells")
                assertNotNull("the Cells row", waitFor { node("sheets.ribbon.insertrows") })
                assertEquals("Cells", SheetRibbon.widths(SheetRibbon.Tab.CELLS), drawnWidths())
                click("sheets.ribbon.tab.home")
            } finally {
                scenario.close()
            }
            assertNotNull("saved bold", waitFor(10_000) { storedCell(editFile, "A1").takeIf { it.second } })
        } finally {
            resetWindow()
            idle(1_000)
        }
    }

    /** Part 2: a hardware shortcut on the grid (Ctrl+B) bolds the selection; Ctrl+B again takes it off. */
    @Test fun aShortcutBoldsTheSelection() {
        val scenario = newSheetWithTwoValues()
        try {
            val a1 = stableBounds("sheets.cell.A1")
            // A real tap, so the grid has the keyboard focus.
            press(a1.exactCenterX(), a1.exactCenterY(), 60)
            waitFor { nameBox()?.takeIf { it.endsWith("A1") } } ?: throw AssertionError("A1 isn't selected")
            fun ctrl(code: Int) {
                val now = SystemClock.uptimeMillis()
                val meta = android.view.KeyEvent.META_CTRL_ON or android.view.KeyEvent.META_CTRL_LEFT_ON
                instrumentation.sendKeySync(android.view.KeyEvent(now, now, android.view.KeyEvent.ACTION_DOWN, code, 0, meta))
                instrumentation.sendKeySync(android.view.KeyEvent(now, now + 30, android.view.KeyEvent.ACTION_UP, code, 0, meta))
                idle(500)
            }
            ctrl(android.view.KeyEvent.KEYCODE_B)
            assertNotNull("Ctrl+B saved bold", waitFor(10_000) { storedCell(editFile, "A1").takeIf { it.second } })
            ctrl(android.view.KeyEvent.KEYCODE_B)
            assertNotNull("and off again", waitFor(10_000) { storedCell(editFile, "A1").takeIf { !it.second } })
            // The Meta+/ helper lists the grid's shortcuts, one group per kind.
            val groups = mutableListOf<android.view.KeyboardShortcutGroup>()
            scenario.onActivity { it.onProvideKeyboardShortcuts(groups, null, -1) }
            val sheets = groups.takeLast(4)
            assertEquals(listOf("Format", "Clipboard", "Edit", "Move"), sheets.map { it.label.toString() })
            val bold = sheets[0].items.first()
            assertEquals("Bold", bold.label.toString())
            assertEquals(android.view.KeyEvent.KEYCODE_B, bold.keycode)
            assertTrue(bold.modifiers and android.view.KeyEvent.META_CTRL_ON != 0)
            assertTrue("Paste Values is Ctrl+Shift+V", sheets[1].items.any { it.label.toString() == "Paste Values" && it.keycode == android.view.KeyEvent.KEYCODE_V &&
                it.modifiers == (android.view.KeyEvent.META_CTRL_ON or android.view.KeyEvent.META_SHIFT_ON) })
        } finally {
            scenario.close()
        }
    }

    /** The same workbook as an .xlsm keeps its macros on save, so it stays editable. */
    @Test fun aMacroWorkbookStaysEditable() {
        val file = File(documents, "Sheets flow macros.xlsm")
        file.writeBytes(instrumentation.context.assets.open("sheets/files/f05-macro.xlsm").use { it.readBytes() })
        made += file
        val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file))
        try {
            waitFor(15_000) { node("sheets.formula") } ?: throw AssertionError("the Sheets screen never showed")
            idle(500)
            assertEquals(null, node("sheets.readonly"))
            assertNotNull(node("sheets.undo"))
            // Final review M3: the note iOS shows, that the macros were kept but won't run.
            assertNotNull("the macros note", node("sheets.notice"))
            assertEquals("no Save a Copy to Edit on an editable file", null, node("sheets.notice.copy"))
        } finally {
            scenario.close()
        }
    }
}
