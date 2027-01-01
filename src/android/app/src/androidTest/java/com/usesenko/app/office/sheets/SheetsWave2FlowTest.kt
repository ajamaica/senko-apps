package com.usesenko.app.office.sheets

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Rect
import android.graphics.pdf.PdfRenderer
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.util.Log
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.editor.OfficeExport
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.charts.SheetChart
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * R5 wave 2 (R5e) on the Sheets screen, emulator-5584: insert a chart from a selection, build a PivotTable, open an `.xls`
 * and edit it (an `.xlsx` appears beside it), a refused `.xls`, and Export as PDF with options. `-e sheetsTour r5e` adds
 * the screenshots, light and dark, on a phone and a wide window (files/sheets-shots/r5e-*.png).
 */
@RunWith(AndroidJUnit4::class)
class SheetsWave2FlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private val shots = File(context.filesDir, "sheets-shots")
    private lateinit var before: Set<String>
    private var themeMode = 0
    private val tour: Boolean get() = InstrumentationRegistry.getArguments().getString("sheetsTour") == "r5e"

    @Before fun setUp() {
        requireEnglishStrings()
        documents.mkdirs()
        before = documents.list().orEmpty().toSet()
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
        shots.mkdirs()
    }

    @After fun tearDown() {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        resetWindow()
        documents.listFiles().orEmpty().filter { it.name !in before }.forEach { it.delete() }
    }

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

    private fun asset(path: String) = instrumentation.context.assets.open(path).use { it.readBytes() }

    private fun command(id: String, params: JSONObject) = JSONObject().put("id", id).put("params", params)

    private fun seed(title: String, rows: List<List<Any>>): File = runBlocking {
        SheetsEngine.create().use { engine ->
            val values = JSONArray().apply { rows.forEach { put(JSONArray(it)) } }
            engine.edit(JSONArray().put(command("range.setValues", JSONObject().put("range", "A1").put("values", values))).toString(), 1)
            OfficeEnvironment.store(context).create(title, engine.save("xlsx").bytes, "xlsx")
        }
    }

    private val sales = listOf(listOf("Region", "Sales"), listOf("North", 3), listOf("South", 5), listOf("North", 4))

    /** A workbook with [rows] at A1 and a clustered column chart of them at D2 (made through the engine, as Insert › Chart does). */
    private fun seedWithChart(title: String, rows: List<List<Any>>): File = runBlocking {
        SheetsEngine.create().use { engine ->
            suspend fun run(id: String, params: JSONObject) = engine.run(command(id, params).toString(), engine.inspect().json().getLong("revision"))
            run("range.setValues", JSONObject().put("range", "A1").put("values", JSONArray().apply { rows.forEach { put(JSONArray(it)) } }))
            run("insert.chart", JSONObject().put("range", "A1:B${rows.size}").put("type", "column").put("subtype", "clustered").put("at", "D2"))
            OfficeEnvironment.store(context).create(title, engine.save("xlsx").bytes, "xlsx")
        }
    }

    /** The pixels of [r] (clipped to the screen) as they are now. */
    private fun pixels(r: Rect): IntArray {
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        val box = Rect(r)
        check(box.intersect(0, 0, bitmap.width, bitmap.height)) { "the chart is off the screen" }
        val out = IntArray(box.width() * box.height())
        bitmap.getPixels(out, 0, box.width(), box.left, box.top, box.width(), box.height())
        bitmap.recycle()
        return out
    }

    private fun <T> open(file: File, then: () -> T): T {
        val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file))
        try {
            waitFor(20_000) { node("sheets.grid") ?: node("sheets.failed") } ?: throw AssertionError("no screen")
            idle(1_200)
            return then()
        } finally {
            scenario.close()
            idle(800)
        }
    }

    private fun nameBox(): String? = node("sheets.namebox")?.contentDescription?.toString()
    private fun cellText(name: String): String? = node("sheets.cell.$name")?.contentDescription?.toString()

    /** Every node on screen whose tag starts with [prefix], by tag, with its bounds: one walk of the tree. */
    private fun nodes(prefix: String): Map<String, Rect> {
        val automation = instrumentation.uiAutomation
        automation.clearCache()
        val out = HashMap<String, Rect>()
        fun walk(n: AccessibilityNodeInfo) {
            n.viewIdResourceName?.takeIf { it.startsWith(prefix) }?.let { id -> out[id] = Rect().also { n.getBoundsInScreen(it) } }
            for (i in 0 until n.childCount) n.getChild(i)?.let(::walk)
        }
        for (w in automation.windows) w.root?.let(::walk)
        return out
    }

    /** The cell [name]'s bounds: an exact tag, since "sheets.cell.A1" is also the start of A10's. */
    private fun cell(name: String): Rect = nodes("sheets.cell.$name")["sheets.cell.$name"] ?: throw AssertionError("no $name")

    private fun tap(r: Rect) {
        val start = SystemClock.uptimeMillis()
        for ((action, at) in listOf(MotionEvent.ACTION_DOWN to start, MotionEvent.ACTION_UP to start + 60)) {
            val event = MotionEvent.obtain(start, at, action, r.exactCenterX(), r.exactCenterY(), 0)
            event.source = InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        idle(700)
    }

    private fun key(code: Int, meta: Int = 0) {
        val now = SystemClock.uptimeMillis()
        for (action in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) {
            val event = KeyEvent(now, SystemClock.uptimeMillis(), action, code, 0, meta, android.view.KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD)
            instrumentation.uiAutomation.injectInputEvent(event, true)
        }
        idle(200)
    }

    /** Selects A1:‹col›‹rows› with the keyboard (Shift+arrows), as a user with a keyboard does. */
    private fun selectFromA1(down: Int, right: Int) {
        // A1 is selected when the file opens, and a tap on the selection opens its menu: select B1 first.
        tap(cell("B1"))
        tap(cell("A1"))
        val shift = KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON
        repeat(down) { key(KeyEvent.KEYCODE_DPAD_DOWN, shift) }
        repeat(right) { key(KeyEvent.KEYCODE_DPAD_RIGHT, shift) }
    }

    private fun openMenu() {
        tap(cell("A2"))
        waitFor { node("sheets.menu.copy") ?: node("sheets.chartmenu.title") } ?: throw AssertionError("no menu")
    }

    private fun setText(tag: String, text: String) {
        val field = waitFor { node(tag) } ?: throw AssertionError("no $tag")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args))
        idle(200)
    }

    // Flows

    /** Insert › Chart from A1:B4: the type picker (recommendations first), the chart drawn, selected, and its menu. */
    @Test fun aChartIsInsertedFromTheSelection() {
        val file = seed("Chart", sales)
        open(file) {
            selectFromA1(down = 3, right = 1)
            assertNotNull("A1:B4 selected: ${nameBox()}", waitFor { nameBox()?.takeIf { it.endsWith("A1:B4") } })
            openMenu()
            click("sheets.menu.insertchart")
            waitFor { node("sheets.charttype") } ?: throw AssertionError("no type picker")
            shoot("r5e-insert-chart-light")
            click("sheets.charttype.0")
            val chart = waitFor(10_000) { nodes("sheets.chart.").entries.firstOrNull() } ?: throw AssertionError("no chart node")
            val label = node(chart.key)!!.contentDescription.toString()
            // In the app's language (R5 wave 3): the list separator, then the word for a chart.
            val ending = context.getString(com.usesenko.app.R.string.sheets_list_separator) + context.getString(com.usesenko.app.R.string.sheets_chart)
            assertTrue("read as its title, type and chart: $label", label.endsWith(ending))
            // The new chart is selected; a tap on it opens its menu.
            tap(chart.value)
            assertNotNull("the chart's menu", waitFor { node("sheets.chartmenu.title") })
            shoot("r5e-chart-menu-light")
            click("sheets.chartmenu.showdata")
            assertNotNull("Show data selects its source", waitFor { nameBox()?.takeIf { it.endsWith("A1:B4") } })
        }
    }

    /**
     * R5e I1: editing a cell in a chart's source draws the chart again. The edit changes the workbook but not the chart
     * list (the same chart, the same anchor), so only the revision tells the grid: the chart's pixels must change.
     */
    @Test fun aChartIsDrawnAgainAfterItsDataChanges() {
        val file = seedWithChart("Chart edit", sales)
        open(file) {
            val chart = waitFor(10_000) { nodes("sheets.chart.").entries.firstOrNull() } ?: throw AssertionError("no chart node")
            idle(1_500)
            val before = pixels(chart.value)
            tap(cell("B2"))
            click("sheets.formula")
            setText("sheets.formula.field", "1000")
            click("sheets.formula.commit")
            assertEquals("B2 holds the new value", "B2, 1000", waitFor { cellText("B2")?.takeIf { it == "B2, 1000" } })
            idle(2_500)
            val after = pixels(chart.value)
            assertEquals(before.size, after.size)
            val differing = before.indices.count { before[it] != after[it] }
            assertTrue("the chart was drawn again with the new data: $differing of ${before.size} pixels differ", differing > before.size / 50)
        }
    }

    /** Insert › PivotTable on a new sheet; Region to rows and Sales to values from the panel: the report sums them. */
    @Test fun aPivotTableIsBuilt() {
        val file = seed("Pivot", sales)
        open(file) {
            selectFromA1(down = 3, right = 1)
            openMenu()
            click("sheets.menu.insertpivot")
            waitFor(10_000) { node("sheets.pivot.panel") } ?: throw AssertionError("no field panel")
            click("sheets.pivot.field.Region")
            waitFor { node("sheets.pivot.rows.0") } ?: throw AssertionError("Region isn't in rows")
            click("sheets.pivot.field.Sales")
            waitFor { node("sheets.pivot.values.0") } ?: throw AssertionError("Sales isn't in values")
            shoot("r5e-pivot-panel-light")
            click("sheets.pivot.close")
            val totals = waitFor(10_000) { nodes("sheets.cell.").keys.mapNotNull { node(it)?.contentDescription?.toString() }.takeIf { t -> t.any { it.endsWith(", 12") } } }
            assertNotNull("the grand total 12 is in the report", totals)
            assertTrue("North is 7: $totals", totals!!.any { it.endsWith(", 7") })
        }
    }

    /** An .xls: its note, an edit, and "Legacy.xlsx" beside it holding the edit; the .xls stays as it was. */
    @Test fun anXlsIsEditedAsANewXlsx() {
        val bytes = asset("sheets/structure/s05-legacy.xls")
        val xls = OfficeEnvironment.store(context).create("Legacy", bytes, "xls")
        open(xls) {
            waitFor { node("sheets.xlsnote") } ?: throw AssertionError("no .xls note")
            shoot("r5e-xls-note-light")
            // U-3 comes first (the .xls import drops formatting): Keep Editing, then type.
            tap(cell("H1"))
            click("sheets.formula")
            if (waitFor(3_000) { node("sheets.u3.keep") ?: node("sheets.formula.field") }?.viewIdResourceName == "sheets.u3.keep") click("sheets.u3.keep")
            if (waitFor(3_000) { node("sheets.formula.field") } == null) click("sheets.formula")
            setText("sheets.formula.field", "edited")
            click("sheets.formula.commit")
            idle(500)
        }
        val xlsx = File(documents, "Legacy.xlsx")
        assertTrue("the .xlsx beside it", waitFor(10_000) { xlsx.takeIf { it.isFile } } != null)
        assertTrue("the .xls is as it was", xls.readBytes().contentEquals(bytes))
        val input = runBlocking {
            SheetsEngine.open(xlsx.name, xlsx.readBytes()).use { e ->
                e.run(command("cell.get", JSONObject().put("cell", "H1")).toString(), e.inspect().json().getLong("revision")).json()
                    .getJSONObject("result").optString("input")
            }
        }
        assertEquals("edited", input)
    }

    /** A refused .xls says why, in the engine's words. */
    @Test fun aRefusedXlsSaysWhy() {
        val xls = OfficeEnvironment.store(context).create("Hostile", asset("sheets/hostile/h29-xls-shared-formula-copies.xls"), "xls")
        open(xls) {
            val detail = waitFor { node("sheets.failed.detail") } ?: throw AssertionError("no reason")
            assertTrue(detail.text.toString().isNotBlank())
            shoot("r5e-xls-refused-light")
        }
    }

    /** Export as PDF with options: this sheet, landscape: one PDF, its pages wider than tall. */
    @Test fun aPdfIsExportedWithOptions() {
        val file = seed("Report", sales)
        val old = OfficeExport.root(context).walkTopDown().filter { it.isFile }.toSet()
        open(file) {
            click("office.title")
            click("office.menu.export")
            click("sheets.menu.pdf")
            waitFor { node("sheets.pdf") } ?: throw AssertionError("no options")
            click("sheets.pdf.scope.sheet")
            click("sheets.pdf.orientation.landscape")
            shoot("r5e-pdf-options-light")
            click("sheets.pdf.go")
            val pdf = waitFor(20_000) { OfficeExport.root(context).walkTopDown().firstOrNull { it.isFile && it.name.endsWith(".pdf") && it !in old } }
                ?: throw AssertionError("no PDF")
            ParcelFileDescriptor.open(pdf, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                PdfRenderer(fd).use { r ->
                    assertTrue(r.pageCount >= 1)
                    r.openPage(0).use { page -> assertTrue("landscape: ${page.width}x${page.height}", page.width > page.height) }
                }
            }
            pdf.parentFile?.deleteRecursively()
            idle(1_500)
            instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
            idle(600)
        }
    }

    // The tour

    /** `-e sheetsTour r5e`: r06's charts, the pivot panel, the .xls note and the PDF options, light and dark, phone and wide. */
    @Test fun tour() {
        assumeTrue(tour)
        val charts = OfficeEnvironment.store(context).create("Charts", asset("sheets/reader/r06-charts.xlsx"), "xlsx")
        val xls = OfficeEnvironment.store(context).create("Legacy tour", asset("sheets/structure/s05-legacy.xls"), "xls")
        val windows = listOf("phone" to null, "wide" to ("2560x1600" to 320)).filter { TourFilter.window(it.first) }
        val chartsMap = chartsMap()
        try {
            for ((size, window) in windows) {
                if (window != null) {
                    shell("wm size ${window.first}")
                    shell("wm density ${window.second}")
                    idle(1_500)
                }
                for (dark in TourFilter.modes()) {
                    val mode = "$size-${if (dark) "dark" else "light"}"
                    theme(dark)
                    // A fresh workbook each time: the pivot a pass builds moves the next pass to its new sheet.
                    val pivot = seed("Pivot tour $mode", sales)
                    open(charts) {
                        shoot("r5e-charts-$mode")
                        // The rest of r06's charts: page right and then down, by swipes, a shot of each page.
                        shootChartPages("r5e-charts-$mode", chartsMap)
                    }
                    // Opened again, so A1 is in view: the first chart selected, its outline and handles (and no cell handle under it).
                    open(charts) {
                        nodes("sheets.chart.").entries.firstOrNull()?.let { (_, r) -> tap(r) }
                        shoot("r5e-chart-selected-$mode")
                    }
                    open(pivot) {
                        selectFromA1(down = 3, right = 1)
                        openMenu()
                        click("sheets.menu.insertpivot")
                        waitFor(10_000) { node("sheets.pivot.panel") }
                        click("sheets.pivot.field.Region")
                        click("sheets.pivot.field.Sales")
                        shoot("r5e-pivot-$mode")
                    }
                    open(xls) { shoot("r5e-xls-note-$mode") }
                    open(pivot) {
                        click("office.title")
                        click("office.menu.export")
                        click("sheets.menu.pdf")
                        waitFor { node("sheets.pdf") }
                        shoot("r5e-pdf-options-$mode")
                        instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
                        idle(600)
                    }
                }
                resetWindow()
                idle(1_500)
            }
        } finally {
            resetWindow()
        }
    }

    /** A slow swipe (no fling) of the finger by [dx], [dy] pixels from the middle of the screen. */
    private fun swipe(dx: Int, dy: Int) {
        val m = context.resources.displayMetrics
        val x = m.widthPixels / 2
        val y = (m.heightPixels * 0.6).toInt()
        shell("input swipe $x $y ${x + dx} ${y + dy} 700")
        idle(700)
    }

    /** The extent of r06's charts, in points, and the charts at its right and bottom ends: (width, height, rightmost, bottommost). */
    private class ChartsMap(val width: Double, val height: Double, val right: SheetChart, val bottom: SheetChart, val chartW: Double, val chartH: Double)

    private fun chartsMap(): ChartsMap = runBlocking {
        SheetsEngine.open("r06-charts.xlsx", asset("sheets/reader/r06-charts.xlsx")).use { e ->
            val l = e.layout(0)
            val rows = SheetAxis(l.defaultRowHeight, l.rowHeights, SheetAxis.MAX_ROWS)
            val cols = SheetAxis(l.defaultColWidth, l.colWidths, SheetAxis.MAX_COLS)
            val charts = l.charts
            fun right(c: SheetChart) = cols.offset(c.anchor.col) + c.anchor.dx + c.anchor.width
            fun bottom(c: SheetChart) = rows.offset(c.anchor.row) + c.anchor.dy + c.anchor.height
            val r = charts.maxByOrNull(::right)!!
            val b = charts.maxByOrNull(::bottom)!!
            ChartsMap(right(r), bottom(b), r, b, charts.maxOf { it.anchor.width }, charts.maxOf { it.anchor.height })
        }
    }

    /**
     * Shots of what [name]'s first shot didn't show of a sheet whose charts reach [map]: the sheet is paged in a snake
     * (right along the first row of pages, down one, left along the next, and so on). A page moves by the view less the
     * biggest chart (and a margin), so every chart is whole on at least one page. The sheet is left scrolled.
     */
    private fun shootChartPages(name: String, map: ChartsMap) {
        val m = context.resources.displayMetrics
        val density = m.density
        // The grid below the headers: about 54% of the screen's height, and its width less the row headers.
        val viewW = (m.widthPixels - 40 * density) / density
        val viewH = m.heightPixels * 0.5 / density
        val stepX = (viewW - map.chartW * 1.1).coerceAtLeast(viewW * 0.25)
        val stepY = (viewH - map.chartH * 1.1).coerceAtLeast(viewH * 0.25)
        val across = Math.ceil(((map.width - viewW) / stepX).coerceAtLeast(0.0)).toInt() + 1
        val down = Math.ceil(((map.height - viewH) / stepY).coerceAtLeast(0.0)).toInt() + 1
        var page = 1
        var dir = -1
        val pages = TourFilter.chartPages
        for (v in 0 until down) {
            if (page > pages) return
            if (v > 0) {
                swipe(0, -(stepY * density).toInt())
                shoot("$name-p${page++}")
            }
            for (a in 1 until across) {
                if (page > pages) return
                swipe(dir * (stepX * density).toInt(), 0)
                shoot("$name-p${page++}")
            }
            dir = -dir
        }
    }

    /**
     * R5e: charts past the used range can be scrolled to. On r06's chart sheet the chart farthest right and the one lowest
     * down each come fully on screen (their nodes are as big as the chart) after swiping toward them.
     */
    @Test fun everyChartOfASheetCanBeScrolledTo() {
        val map = chartsMap()
        val charts = OfficeEnvironment.store(context).create("Charts scroll", asset("sheets/reader/r06-charts.xlsx"), "xlsx")
        val density = context.resources.displayMetrics.density
        for ((label, chart) in listOf("rightmost" to map.right, "lowest" to map.bottom)) {
            // A fresh screen for each, at A1: the swipes below are the user's way to the chart.
            open(charts) {
                val tag = "sheets.chart.${chart.id ?: "skipped"}" // a skipped chart is tagged by that word
                val wantW = (chart.anchor.width * density).toInt() - 6
                val wantH = (chart.anchor.height * density).toInt() - 6
                val m = context.resources.displayMetrics
                fun whole(): Boolean = nodes(tag)[tag]?.let { it.width() >= wantW && it.height() >= wantH } == true
                var swipes = 0
                while (!whole() && swipes < 40) {
                    val r = nodes(tag)[tag]
                    when {
                        // Not on screen yet: along the first rows to the right, else down the sheet (to the chart's row).
                        r == null -> if (chart.anchor.row < 20) swipe(-(m.widthPixels * 0.5).toInt(), 0) else swipe(0, -(m.heightPixels * 0.2).toInt())
                        r.width() < wantW && r.right >= m.widthPixels - 2 -> swipe(-(m.widthPixels * 0.3).toInt(), 0)
                        r.width() < wantW -> swipe((m.widthPixels * 0.3).toInt(), 0)
                        else -> swipe(0, -(m.heightPixels * 0.15).toInt())
                    }
                    swipes++
                }
                assertTrue("the $label chart (${chart.kind}) comes fully on screen after $swipes swipes (want ${wantW}x$wantH): ${nodes("sheets.chart.")}", whole())
            }
        }
    }

    private companion object {
        const val TAG = "SheetsWave2"
    }
}
