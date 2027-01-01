package com.usesenko.app.office.sheets

import android.accessibilityservice.AccessibilityService
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.util.Log
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.core.content.FileProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeExport
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.ui.TextImportSheet
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.LicensesScreen
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * R5c (Android wave 1) end to end on emulator-5584, against the real engine: Fill › Series… from the context menu,
 * the ribbon's on state, Export as PDF and Print, CSV and TSV import (into a new spreadsheet too), the licenses screen
 * and held keys. Driven through accessibility. `-e sheetsTour r5c` also takes the screenshots, light and dark, into
 * the app's files/sheets-shots (r5c-*.png).
 */
@RunWith(AndroidJUnit4::class)
class SheetsR5Test {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private val shots = File(context.filesDir, "sheets-shots")
    private var host: ActivityScenario<OfficeEditorActivity>? = null
    private lateinit var before: Set<String>
    private var themeMode = 0

    @Before fun setUp() {
        requireEnglishStrings()
        documents.mkdirs()
        before = documents.list().orEmpty().toSet()
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
        shots.mkdirs()
    }

    @After fun tearDown() {
        host?.close()
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        resetWindow()
        documents.listFiles().orEmpty().filter { it.name !in before }.forEach { it.delete() }
    }

    private val tour: Boolean get() = InstrumentationRegistry.getArguments().getString("sheetsTour") == "r5c"

    private fun shoot(name: String) {
        if (!tour) return
        idle(900)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        File(shots, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        Log.i(TAG, "shot $name")
    }

    private fun theme(dark: Boolean) {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, if (dark) 2 else 1).commit()
    }

    private fun back() {
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        idle(600)
    }

    private fun command(id: String, params: JSONObject) = JSONObject().put("id", id).put("params", params)

    /** A workbook made by the engine from [commands], saved into Documents as [title]. */
    private fun seed(title: String, commands: JSONArray): File = runBlocking {
        SheetsEngine.create().use { engine ->
            engine.edit(commands.toString(), 1)
            OfficeEnvironment.store(context).create(title, engine.save("xlsx").bytes, "xlsx")
        }
    }

    private fun values(vararg rows: List<Any>): JSONArray = JSONArray().apply { rows.forEach { put(JSONArray(it)) } }

    private fun budget(title: String = "Series"): File = seed(title, JSONArray()
        .put(command("range.setValues", JSONObject().put("range", "A1").put("values", values(listOf(1, "Month", "Amount")))))
        .put(command("home.underline", JSONObject().put("range", "B1").put("on", true)))
        .put(command("home.wrapText", JSONObject().put("range", "C1").put("on", true))))

    private fun <T> open(file: File, then: () -> T): T {
        val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file))
        try {
            waitFor(20_000) { node("sheets.grid") } ?: throw AssertionError("no grid")
            idle(1_000)
            return then()
        } finally {
            scenario.close()
            idle(800)
        }
    }

    private fun cellText(name: String): String? = node("sheets.cell.$name")?.contentDescription?.toString()
    private fun nameBox(): String? = node("sheets.namebox")?.contentDescription?.toString()

    private fun setText(tag: String, text: String) {
        val field = waitFor { node(tag) } ?: throw AssertionError("no $tag")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) { "$tag refused the text" }
        idle(200)
    }

    private fun openMenuOn(cell: String) {
        click("sheets.cell.$cell")
        if (node("sheets.menu.copy") == null) click("sheets.cell.$cell")
        waitFor { node("sheets.menu.copy") } ?: throw AssertionError("no context menu")
    }

    private fun stored(file: File, cell: String): JSONObject = runBlocking {
        SheetsEngine.open(file.name, file.readBytes()).use { engine ->
            engine.run(command("cell.get", JSONObject().put("cell", cell)).toString(), engine.inspect().json().getLong("revision")).json().getJSONObject("result")
        }
    }

    // Fill › Series…

    /** The context menu's Series… on one cell: step 2, stop 9 fills A1:A5 with 1, 3, 5, 7, 9 as one undo step. */
    @Test fun seriesFillsFromTheContextMenu() {
        val file = budget()
        open(file) {
            openMenuOn("A1")
            click("sheets.menu.fillseries")
            waitFor { node("sheets.series") } ?: throw AssertionError("no Series dialog")
            assertTrue("one cell: series in columns", node("sheets.series.columns")!!.isSelected || node("sheets.series.columns")!!.isChecked)
            click("sheets.series.fill")
            assertNotNull("one cell needs a stop", waitFor { node("sheets.series.stop.error") })
            // Out of range: a step this small would need more cells than fit; the dialog says so and stays.
            setText("sheets.series.step", "1e-9")
            setText("sheets.series.stop", "9")
            click("sheets.series.fill")
            val tooMany = waitFor { node("sheets.series.stop.error") } ?: throw AssertionError("no out-of-range message")
            assertTrue(tooMany.text.toString(), tooMany.text.toString().startsWith("This series would fill more than"))
            // A huge step fills nothing past the start, at once.
            setText("sheets.series.step", "1e20")
            setText("sheets.series.stop", "9")
            click("sheets.series.fill")
            waitFor { node("sheets.series")?.let { null } ?: Unit }
            assertEquals("A2, blank", waitFor { cellText("A2") })
            openMenuOn("A1")
            click("sheets.menu.fillseries")
            waitFor { node("sheets.series") } ?: throw AssertionError("no Series dialog")
            setText("sheets.series.step", "2")
            setText("sheets.series.stop", "9")
            click("sheets.series.fill")
            assertEquals("A5, 9", waitFor(10_000) { cellText("A5")?.takeIf { it == "A5, 9" } })
            assertEquals("A3, 5", cellText("A3"))
            assertEquals("the filled range is selected: ${nameBox()}", true, nameBox()?.endsWith("A1:A5"))
            click("office.undo")
            assertEquals("one undo step", "A5, blank", waitFor { cellText("A5")?.takeIf { it == "A5, blank" } })
        }
    }

    // Merges and pane edges (R5c review I1, I2)

    /** Every cell node on screen, by its name (`B12`), with its bounds: one walk of the accessibility tree. */
    private fun cellNodes(): Map<String, android.graphics.Rect> {
        val automation = instrumentation.uiAutomation
        automation.clearCache()
        val out = HashMap<String, android.graphics.Rect>()
        fun walk(n: AccessibilityNodeInfo) {
            n.viewIdResourceName?.takeIf { it.startsWith("sheets.cell.") }?.let { id ->
                out[id.removePrefix("sheets.cell.")] = android.graphics.Rect().also { n.getBoundsInScreen(it) }
            }
            for (i in 0 until n.childCount) n.getChild(i)?.let(::walk)
        }
        automation.rootInActiveWindow?.let(::walk)
        return out
    }

    private fun bounds(tag: String): android.graphics.Rect? = node(tag)?.let { n -> android.graphics.Rect().also { n.getBoundsInScreen(it) } }

    /** A slow finger drag on the grid by ([dx], [dy]) pixels from its centre, so the sheet scrolls by about that much. */
    private fun dragGrid(dx: Float, dy: Float) {
        val g = bounds("sheets.grid") ?: throw AssertionError("no grid")
        val x0 = g.exactCenterX()
        val y0 = g.exactCenterY()
        val start = SystemClock.uptimeMillis()
        fun send(action: Int, x: Float, y: Float, at: Long) {
            val event = android.view.MotionEvent.obtain(start, at, action, x, y, 0)
            event.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        send(android.view.MotionEvent.ACTION_DOWN, x0, y0, start)
        val steps = 30
        for (i in 1..steps) {
            send(android.view.MotionEvent.ACTION_MOVE, x0 + dx * i / steps, y0 + dy * i / steps, start + i * 40L)
            SystemClock.sleep(40)
        }
        // Held still before lifting: no fling.
        send(android.view.MotionEvent.ACTION_MOVE, x0 + dx, y0 + dy, start + (steps + 8) * 40L)
        SystemClock.sleep(320)
        send(android.view.MotionEvent.ACTION_UP, x0 + dx, y0 + dy, start + (steps + 9) * 40L)
        idle(800)
    }

    private fun framed(title: String, freeze: String): File = seed(title, JSONArray()
        .put(command("range.setValues", JSONObject().put("range", "A1").put("values", values(listOf("Quarterly report")))))
        .put(command("range.setValues", JSONObject().put("range", "A2").put("values", JSONArray().apply {
            for (r in 2..80) put(JSONArray(listOf("Row $r", r, r * 2, r * 3, r * 4)))
        })))
        .put(command("home.mergeCells", JSONObject().put("range", "A1:AN1")))
        .put(command("view.freezePanes", JSONObject().put("cell", freeze))))

    /**
     * I1: a frozen title merged across 52 columns (A1:AZ1), with the sheet scrolled down past row 200 and right to column
     * AH, so the title's own tile (rows 1–64, columns A–P) isn't read; the viewport of a later tile brings A1 as the
     * merge's top-left cell, and the title still reads (and draws) its text, its node at A1, cut to what shows of it.
     */
    @Test fun aFrozenTitleMergedAcrossColumnsReadsScrolledRight() {
        val file = seed("Title", JSONArray()
            .put(command("range.setValues", JSONObject().put("range", "A1").put("values", values(listOf("Quarterly report")))))
            .put(command("range.setValues", JSONObject().put("range", "A2").put("values", JSONArray().apply { for (r in 2..400) put(JSONArray(listOf("Row $r"))) })))
            .put(command("range.setValues", JSONObject().put("range", "BA2").put("values", JSONArray().apply { for (r in 2..400) put(JSONArray(listOf(r))) })))
            .put(command("home.mergeCells", JSONObject().put("range", "A1:AZ1")))
            .put(command("view.freezePanes", JSONObject().put("cell", "A2"))))
        open(file) {
            val grid = bounds("sheets.grid")!!
            // The cell whose node holds the grid's centre, from one walk of the accessibility tree.
            fun centre(): Pair<Int, Int>? {
                val shown = cellNodes()
                val hit = shown.entries.firstOrNull { (_, r) -> r.contains(grid.centerX(), grid.centerY()) } ?: return null
                val range = com.usesenko.app.office.sheets.core.SheetRange.fromA1(hit.key) ?: return null
                return range.row to range.col
            }
            repeat(7) { dragGrid(0f, -grid.height() * 0.8f) }
            var guard = 0
            while ((centre()?.second ?: 0) < 31 && guard++ < 14) dragGrid(-grid.width() * 0.5f, 0f)
            val (row, col) = centre() ?: throw AssertionError("no cell at the centre")
            assertTrue("scrolled below row 200 (row ${row + 1})", row >= 199)
            assertTrue("scrolled right to column AF or beyond, inside the title (column ${col + 1})", col in 31..51)
            assertEquals(null, node("sheets.cell.B2"))
            val title = waitFor { node("sheets.cell.A1") } ?: throw AssertionError("the merged title has no node")
            assertEquals("A1, Quarterly report", title.contentDescription?.toString())
            val r = bounds("sheets.cell.A1")!!
            assertTrue("it is what shows of the title, from the pane's edge: $r in $grid", r.left >= grid.left && r.width() > 0 && r.right <= grid.right)
            shoot("r5c-merge-scrolled-light")
        }
    }

    /**
     * I2: under a frozen row and a frozen column, a scrolled cell's node is only what shows of it: it starts at the frozen
     * pane's edge, never reaches into the frozen cells, and a tap just above that edge selects the frozen row's cell.
     */
    @Test fun scrolledCellsStopAtTheFrozenPanes() {
        val file = framed("Panes", "B2")
        open(file) {
            val a1 = bounds("sheets.cell.A1")!!
            // A2's node, the frozen column's first scrolled row, before scrolling: just under the frozen row.
            // Part of a column, so B still shows at any density.
            dragGrid(-bounds("sheets.cell.A5")!!.width() * 0.7f, -90f)
            val rowsShown = waitFor { (2..40).mapNotNull { r -> bounds("sheets.cell.B$r")?.let { r to it } }.ifEmpty { null } }.orEmpty()
            assertTrue("rows are shown: $rowsShown", rowsShown.isNotEmpty())
            val (firstRow, first) = rowsShown.first()
            val frozenBottom = bounds("sheets.cell.B1")?.bottom ?: a1.bottom
            assertTrue("B$firstRow starts at the frozen row's edge ($frozenBottom): $first", first.top >= frozenBottom - 1)
            val row = 15 * context.resources.displayMetrics.density
            assertTrue("B$firstRow is at most a row: $first", first.height() <= row + 2)
            val colsShown = listOf("B", "C", "D", "E").mapNotNull { c -> bounds("sheets.cell.${c}5")?.let { c to it } }
            val frozenRight = bounds("sheets.cell.A5")!!.right
            assertTrue("scrolled columns start at the frozen column's edge ($frozenRight): $colsShown", colsShown.all { it.second.left >= frozenRight - 1 })
            // A tap just above the frozen row's edge, over column B's part of it, selects B1 (or the cell under it there).
            val tapX = (first.left + first.right) / 2f
            val tapY = frozenBottom - 4f
            val startT = SystemClock.uptimeMillis()
            for ((action, at) in listOf(android.view.MotionEvent.ACTION_DOWN to startT, android.view.MotionEvent.ACTION_UP to startT + 60)) {
                val event = android.view.MotionEvent.obtain(startT, at, action, tapX, tapY, 0)
                event.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
                instrumentation.uiAutomation.injectInputEvent(event, true)
                event.recycle()
            }
            assertNotNull("the frozen row's cell is selected: ${nameBox()}", waitFor { nameBox()?.takeIf { Regex("[A-Z]+1$").containsMatchIn(it) || it.endsWith("A1:AN1") } })
        }
    }

    // The ribbon's on state

    /** Wide: Underline ▾ reads "On" while B1 is underlined, and its menu marks Underline on and Strikethrough off. */
    @Test fun theRibbonShowsUnderlineAndWrapOn() {
        val file = budget("Ribbon")
        shell("wm size 2560x1600")
        shell("wm density 320")
        idle(1_500)
        try {
            open(file) {
                click("sheets.cell.B1")
                val button = waitFor { node("sheets.ribbon.underline")?.takeIf { it.stateDescription?.startsWith("On") == true } }
                assertNotNull("Underline ▾ is on: ${node("sheets.ribbon.underline")?.stateDescription}", button)
                click("sheets.ribbon.underline")
                assertEquals("On", waitFor { node("sheets.ribbon.underline.underline") }?.stateDescription?.toString())
                assertEquals("Off", node("sheets.ribbon.underline.strike")?.stateDescription?.toString())
                back()
                assertFalse("Align ▾ isn't on for B1", node("sheets.ribbon.align")?.stateDescription?.startsWith("On") == true)
                click("sheets.cell.C1")
                assertNotNull("Align ▾ is on while C1 wraps", waitFor { node("sheets.ribbon.align")?.takeIf { it.stateDescription?.startsWith("On") == true } })
                click("sheets.cell.A1")
                assertNotNull("nothing on for A1", waitFor { node("sheets.ribbon.underline")?.takeIf { it.stateDescription?.startsWith("On") == false } })
            }
        } finally {
            resetWindow()
        }
    }

    // Export as PDF and Print

    private fun exports(): List<File> = OfficeExport.root(context).walkTopDown().filter { it.isFile && it.name.endsWith(".pdf") }.toList()

    /** Document › Export › PDF writes the engine's PDF ("Series.pdf", pages and all) and offers it to the chooser. */
    @Test fun exportAsPdfWritesTheWorkbook() {
        val file = budget()
        val old = exports().toSet()
        open(file) {
            click("office.title")
            click("office.menu.export")
            click("sheets.pdf.go")
            val pdf = waitFor(20_000) { (exports() - old).firstOrNull() } ?: throw AssertionError("no PDF written")
            assertEquals("${file.nameWithoutExtension}.pdf", pdf.name)
            assertTrue(SheetsExport.isPdf(pdf.readBytes()))
            ParcelFileDescriptor.open(pdf, ParcelFileDescriptor.MODE_READ_ONLY).use { fd -> PdfRenderer(fd).use { assertTrue(it.pageCount >= 1) } }
            idle(1_500)
            back() // the chooser
        }
    }

    /** Document › Print hands the PDF to the system's print dialog. */
    @Test fun printOpensThePrintDialog() {
        val file = budget()
        open(file) {
            click("office.title")
            click("office.menu.print")
            click("sheets.pdf.go")
            val spooler = waitFor(20_000) { shell("dumpsys window displays").takeIf { it.contains("com.android.printspooler") } }
            assertNotNull("the print dialog is up", spooler)
            idle(1_500)
            back()
            back()
        }
    }

    // CSV and TSV import

    private fun shared(name: String, text: String): android.net.Uri {
        val folder = File(context.cacheDir, "share/r5c-import").apply { mkdirs() }
        val f = File(folder, name).apply { writeText(text) }
        return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", f)
    }

    /** Import into New Spreadsheet makes an `.xlsx` of the TSV's contents; opening it as it is keeps a `.tsv`. */
    @Test fun aTsvImportsIntoANewSpreadsheet() {
        val uri = shared("Trips.tsv", "City\tDays\nLima\t4\nOaxaca\t6\n")
        val workbook = runBlocking { SheetsOpenActivity.import(context, uri, null, asWorkbook = true) } ?: throw AssertionError("no workbook")
        assertEquals("Trips.xlsx", workbook.name)
        assertEquals("PK", String(workbook.readBytes().copyOf(2)))
        assertEquals("Oaxaca", stored(workbook, "A3").optString("input"))
        assertEquals(6.0, stored(workbook, "B3").getDouble("value"), 0.0)
        val text = runBlocking { SheetsOpenActivity.import(context, uri, null) } ?: throw AssertionError("no TSV")
        assertEquals("Trips.tsv", text.name)
        // Opened and edited, a TSV is saved as TSV.
        open(text) {
            click("sheets.cell.C1")
            click("sheets.formula")
            setText("sheets.formula.field", "Note")
            click("sheets.formula.commit")
            idle(500)
        }
        assertTrue("still tab-separated: ${text.readText()}", text.readText().lines().first() == "City\tDays\tNote")
        val csv = runBlocking { SheetsOpenActivity.import(context, shared("Team.csv", "Name,Role\nAda,Lead\n"), null, asWorkbook = true) }
        assertEquals("Team.xlsx", csv?.name)
    }

    /** The import sheet: Import into New Spreadsheet and Open as TSV, each doing what it says. */
    @OptIn(ExperimentalComposeUiApi::class)
    @Test fun theImportSheetOffersBothWays() {
        for (dark in TourFilter.modes()) {
            var chose = ""
            hostContent(dark) { TextImportSheet("Trips.tsv", onDismiss = { chose = "dismiss" }, onOpen = { chose = "open" }, onImport = { chose = "import" }) }
            waitFor { node("office.import.text.workbook") } ?: throw AssertionError("no import sheet")
            assertNotNull(node("office.import.text.open"))
            shoot("r5c-import-${if (dark) "dark" else "light"}")
            click("office.import.text.workbook")
            assertEquals("import", chose)
        }
    }

    // The licenses screen

    @OptIn(ExperimentalComposeUiApi::class)
    private fun hostContent(dark: Boolean, content: @androidx.compose.runtime.Composable () -> Unit) {
        host?.close()
        val holder = File(context.cacheDir, "sheets-r5-host").apply { mkdirs() }
        val doc = File(holder, "Host.docx").apply { writeBytes(OfficeTestAssets.file("templates/blank.docx").readBytes()) }
        host = ActivityScenario.launch(OfficeEditorActivity.intent(context, doc))
        host!!.onActivity {
            (it as ComponentActivity).setContent {
                SenkoTheme(darkTheme = dark) {
                    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                        Box(Modifier.semantics { testTagsAsResourceId = true }) { content() }
                    }
                }
            }
        }
        idle(800)
    }

    /** Settings › About › Open-source licenses: the bundled notices, searched and stepped through. */
    @Test fun theLicensesAreSearchable() {
        for (dark in TourFilter.modes()) {
            hostContent(dark) { LicensesScreen(onBack = {}) }
            waitFor(10_000) { node("licenses.list") } ?: throw AssertionError("no licenses")
            shoot("r5c-licenses-${if (dark) "dark" else "light"}")
            setText("licenses.search", "GridCraft")
            // "1 of N" in any language (R5 wave 3 runs this in other locales): the two numbers, in order.
            fun counted() = node("licenses.count")?.text?.toString()?.let { t -> Regex("""\d+""").findAll(t).map { it.value.toInt() }.toList() }
            val count = waitFor { counted()?.takeIf { it.size == 2 && it[0] == 1 } }
            assertNotNull("matches counted: ${node("licenses.count")?.text}", count)
            assertTrue("GridCraft is in several notices: $count", count!![1] > 3)
            click("licenses.next")
            assertNotNull(waitFor { counted()?.takeIf { it.size == 2 && it[0] == 2 } })
            shoot("r5c-licenses-search-${if (dark) "dark" else "light"}")
            setText("licenses.search", "no such words here")
            assertNotNull(waitFor { node("licenses.count")?.text?.toString()?.takeIf { it == context.getString(com.usesenko.app.R.string.licenses_no_matches) } })
        }
    }

    // Held keys

    private fun tap(tag: String) {
        val r = android.graphics.Rect().also { (waitFor { node(tag) } ?: throw AssertionError("no $tag")).getBoundsInScreen(it) }
        val start = SystemClock.uptimeMillis()
        for ((action, at) in listOf(android.view.MotionEvent.ACTION_DOWN to start, android.view.MotionEvent.ACTION_UP to start + 60)) {
            val event = android.view.MotionEvent.obtain(start, at, action, r.exactCenterX(), r.exactCenterY(), 0)
            event.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        idle(600)
    }

    private fun key(code: Int, meta: Int, repeat: Int, action: Int, down: Long) {
        val event = KeyEvent(down, SystemClock.uptimeMillis(), action, code, repeat, meta, android.view.KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, android.view.InputDevice.SOURCE_KEYBOARD)
        check(instrumentation.uiAutomation.injectInputEvent(event, true)) { "key $code refused" }
    }

    /** A key held with three repeats: Ctrl+B toggles bold once (B1 ends bold), the Down arrow moves four rows. */
    @Test fun heldFormatKeysDontRepeatButMovesDo() {
        val file = budget("Keys")
        open(file) {
            // A tap, so the grid takes the keyboard's focus.
            tap("sheets.cell.B1")
            assertNotNull(waitFor { nameBox()?.takeIf { it.endsWith("B1") } })
            val ctrl = KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON
            val down = SystemClock.uptimeMillis()
            key(KeyEvent.KEYCODE_CTRL_LEFT, ctrl, 0, KeyEvent.ACTION_DOWN, down)
            for (r in 0..3) key(KeyEvent.KEYCODE_B, ctrl, r, KeyEvent.ACTION_DOWN, down)
            key(KeyEvent.KEYCODE_B, ctrl, 0, KeyEvent.ACTION_UP, down)
            key(KeyEvent.KEYCODE_CTRL_LEFT, 0, 0, KeyEvent.ACTION_UP, down)
            idle(800)
            val arrow = SystemClock.uptimeMillis()
            for (r in 0..3) key(KeyEvent.KEYCODE_DPAD_DOWN, 0, r, KeyEvent.ACTION_DOWN, arrow)
            key(KeyEvent.KEYCODE_DPAD_DOWN, 0, 0, KeyEvent.ACTION_UP, arrow)
            assertNotNull("four moves: ${nameBox()}", waitFor { nameBox()?.takeIf { it.endsWith("B5") } })
        }
        val font = stored(file, "B1").getJSONObject("style").getJSONObject("font")
        assertTrue("bold after one toggle, not four: $font", font.getBoolean("bold"))
    }

    // The screenshot tour

    /** `-e sheetsTour r5c`: the Series dialog, the context menu's Series…, the Share menu, light and dark (phone). */
    @Test fun phoneTour() {
        assumeTrue(tour)
        val file = budget()
        for (dark in TourFilter.modes()) {
            val mode = if (dark) "dark" else "light"
            theme(dark)
            open(file) {
                openMenuOn("A1")
                shoot("r5c-menu-$mode")
                click("sheets.menu.fillseries")
                waitFor { node("sheets.series") } ?: throw AssertionError("no Series dialog")
                setText("sheets.series.step", "2")
                setText("sheets.series.stop", "9")
                shoot("r5c-series-$mode")
                click("sheets.series.cancel")
                click("office.title")
                shoot("r5c-share-$mode")
                back()
            }
        }
    }

    /** `-e sheetsTour r5c`: the ribbon's Underline ▾ on, its menu, and the Data tab's Series… (a wide window). */
    @Test fun wideTour() {
        assumeTrue(tour)
        val file = budget("Ribbon")
        shell("wm size 2560x1600")
        shell("wm density 320")
        idle(1_500)
        try {
            for (dark in TourFilter.modes()) {
                val mode = if (dark) "dark" else "light"
                theme(dark)
                open(file) {
                    click("sheets.cell.B1")
                    idle(600)
                    shoot("r5c-ribbon-on-$mode")
                    click("sheets.ribbon.underline")
                    shoot("r5c-ribbon-underline-$mode")
                    back()
                    click("sheets.cell.C1")
                    click("sheets.ribbon.align")
                    shoot("r5c-ribbon-wrap-$mode")
                    back()
                    click("sheets.ribbon.tab.data")
                    shoot("r5c-ribbon-data-$mode")
                }
            }
        } finally {
            resetWindow()
        }
    }

    private companion object {
        const val TAG = "SheetsR5"
    }
}
