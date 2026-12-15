package com.usesenko.app.office.sheets

import android.accessibilityservice.AccessibilityService
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.util.Log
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
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.ui.OfficeDocumentsScreen
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Screenshots of the Sheets screens for the user (light and dark) and a scroll check on a 10,000-row
 * sheet. Runs only when asked (`-e sheetsTour 1`), on emulator-5584. The pictures go to the app's
 * files/sheets-shots (pull with `adb exec-out run-as com.usesenko.app cat files/sheets-shots/NAME.png`).
 */
@RunWith(AndroidJUnit4::class)
class SheetsScreenshotTour {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private val shots = File(context.filesDir, "sheets-shots")
    private var host: ActivityScenario<OfficeEditorActivity>? = null
    private lateinit var before: Set<String>
    private var themeMode = 0

    @Before fun setUp() {
        assumeTrue("screenshot tour: run with -e sheetsTour 1 (R2), r3c, r3e or r3e2", tourArg in setOf("1", "r3c", "r3c-fix1", "r3e", "r3e2"))
        documents.mkdirs()
        before = documents.list().orEmpty().toSet()
        shots.mkdirs()
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
    }

    @After fun tearDown() {
        if (!::before.isInitialized) return
        host?.close()
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        resetWindow()
        documents.listFiles().orEmpty().filter { it.name !in before }.forEach { it.delete() }
        OfficeEnvironment.preferences(context).edit().remove(com.usesenko.app.office.ui.TAB_PREFERENCE).commit()
    }

    private fun shell(command: String): String {
        val output = instrumentation.uiAutomation.executeShellCommand(command)
        return ParcelFileDescriptor.AutoCloseInputStream(output).bufferedReader().use { it.readText() }
    }

    private fun shoot(name: String) {
        idle(900)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        File(shots, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        Log.i(TAG, "shot $name")
    }

    private fun back() {
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        idle(600)
    }

    private fun theme(dark: Boolean) {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, if (dark) 2 else 1).commit()
    }

    private fun fixture(name: String): ByteArray = instrumentation.context.assets.open("sheets/files/$name").use { it.readBytes() }

    private fun command(id: String, params: JSONObject) = JSONObject().put("id", id).put("params", params)

    private fun rows(vararg values: List<Any>): JSONArray = JSONArray().apply { values.forEach { put(JSONArray(it)) } }

    /** A small budget with a bold, filled header row, a total and a tab colour. */
    private fun seedBudget(): File = runBlocking {
        SheetsEngine.create().use { engine ->
            val commands = JSONArray()
                .put(command("range.setValues", JSONObject().put("range", "A1").put("values", rows(
                    listOf("Category", "Planned", "Actual", "Left"),
                    listOf("Rent", 1200, 1200, "=B2-C2"),
                    listOf("Groceries", 450, 512.4, "=B3-C3"),
                    listOf("Transport", 120, 96.5, "=B4-C4"),
                    listOf("Savings", 300, 300, "=B5-C5"),
                    listOf("Total", "=SUM(B2:B5)", "=SUM(C2:C5)", "=SUM(D2:D5)"),
                ))))
                .put(command("home.bold", JSONObject().put("range", "A1:D1").put("on", true)))
                .put(command("home.fillColor", JSONObject().put("range", "A1:D1").put("color", "#E8F1EA")))
                .put(command("home.bold", JSONObject().put("range", "A6:D6").put("on", true)))
                .put(command("home.borders", JSONObject().put("range", "A6:D6").put("preset", "top").put("style", "thin").put("color", "#2E7D4F")))
                .put(command("home.numberFormat", JSONObject().put("range", "B2:D6").put("code", "#,##0.00;[Red]-#,##0.00")))
                .put(command("sheet.tabColor", JSONObject().put("sheet", 0).put("color", "#2E7D4F")))
            engine.edit(commands.toString(), 1)
            val bytes = engine.save("xlsx").bytes
            OfficeEnvironment.store(context).create("Budget 2026", bytes, "xlsx")
        }
    }

    /** 10,000 rows × 8 columns of numbers and text, for the scroll check. */
    private fun seedLarge(): File = runBlocking {
        SheetsEngine.create().use { engine ->
            var revision = 1L
            for (block in 0 until 10) {
                val values = JSONArray()
                for (r in 0 until 1_000) {
                    val row = block * 1_000 + r
                    values.put(JSONArray(listOf("Item ${row + 1}", row * 3, row % 97, "=B${row + 1}*2", "North", row * 0.5, "x$row", row)))
                }
                val out = engine.run(command("range.setValues", JSONObject().put("range", "A${block * 1_000 + 1}").put("values", values)).toString(), revision)
                revision = out.json().getLong("revision")
            }
            val bytes = engine.save("xlsx").bytes
            OfficeEnvironment.store(context).create("Large 10k rows", bytes, "xlsx")
        }
    }

    private fun showList(dark: Boolean) {
        host?.close()
        val holder = File(context.cacheDir, "sheets-tour-host").apply { mkdirs() }
        val doc = File(holder, "Host.docx").apply { writeBytes(OfficeTestAssets.file("templates/blank.docx").readBytes()) }
        host = ActivityScenario.launch(OfficeEditorActivity.intent(context, doc))
        host!!.onActivity { (it as ComponentActivity).setContent { SenkoTheme(darkTheme = dark) { OfficeDocumentsScreen {} } } }
        waitFor { node("office.kind") } ?: throw AssertionError("no Office list")
        click("office.tab.sheets")
    }

    private fun type(text: String) {
        click("sheets.formula")
        val field = waitFor { node("sheets.formula.field") } ?: throw AssertionError("no formula field")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args))
        idle(150)
        click("sheets.formula.commit")
    }

    private fun open(file: File, then: () -> Unit) {
        val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file))
        try {
            waitFor(15_000) { node("sheets.grid") } ?: throw AssertionError("no grid")
            idle(1_200)
            then()
        } finally {
            scenario.close()
            idle(800)
        }
    }

    private val tourArg: String? get() = InstrumentationRegistry.getArguments().getString("sheetsTour")

    @Test fun tour() {
        assumeTrue(tourArg == "1")
        val budget = seedBudget()
        val styled = OfficeEnvironment.store(context).create("Styled workbook (f09)", fixture("f09-styles.xlsx"), "xlsx")
        OfficeEnvironment.store(context).create("Team roster", fixture("f08-data.csv"), "csv")

        // 1. The Office list on Sheets, light and dark.
        showList(dark = false)
        shoot("01-list-light")
        showList(dark = true)
        shoot("02-list-dark")

        // 2. A new spreadsheet after edits (New Spreadsheet from +, then typed through the formula bar).
        theme(dark = false)
        showList(dark = false)
        click("office.add")
        click("office.new.sheet")
        waitFor(15_000) { node("sheets.grid") } ?: throw AssertionError("no grid")
        idle(800)
        listOf("Trip", "Flights", "Hotel", "Food", "Total").forEach(::type)
        click("sheets.cell.B1")
        listOf("Cost", "640", "410.5", "185", "=SUM(B2:B4)").forEach(::type)
        click("sheets.cell.B5")
        shoot("03-new-spreadsheet-light")
        back()
        val created = documents.listFiles().orEmpty().first { it.name !in before && it.name.startsWith("Spreadsheet") }
        theme(dark = true)
        open(created) {
            click("sheets.cell.B5")
            shoot("04-new-spreadsheet-dark")
        }

        // 3. The styled fixture (f09) and the budget, light and dark.
        theme(dark = false)
        open(styled) { shoot("05-styled-f09-light") }
        theme(dark = true)
        open(styled) { shoot("06-styled-f09-dark") }
        theme(dark = false)
        open(budget) { click("sheets.cell.D6"); shoot("07-budget-light") }
        // Frozen panes, a merge and a hidden sheet (f04).
        val layout = OfficeEnvironment.store(context).create("Layout (f04)", fixture("f04-layout.xlsx"), "xlsx")
        open(layout) { shoot("11-layout-f04-light") }

        // 4. Wide (the unfolded Fold's 841 × 701 dp): Find in the top bar, zoom in the formula bar.
        shell("wm size 2208x1840")
        shell("wm density 420")
        idle(1_500)
        open(styled) { shoot("08-styled-f09-wide-light") }
        theme(dark = true)
        open(budget) { shoot("09-budget-wide-dark") }
        resetWindow()
        idle(1_500)

        // 5. Scroll on 10,000 rows: flings, then the frame stats.
        theme(dark = false)
        val large = seedLarge()
        open(large) {
            shell("dumpsys gfxinfo com.usesenko.app reset")
            repeat(6) {
                shell("input swipe 540 1900 540 500 120")
                idle(700)
            }
            repeat(3) {
                shell("input swipe 900 1200 200 1200 150")
                idle(500)
            }
            shoot("10-large-scrolled-light")
            val stats = shell("dumpsys gfxinfo com.usesenko.app")
            stats.lines().filter { it.contains("Total frames") || it.contains("Janky") || it.contains("percentile") }
                .forEach { Log.i(TAG, "gfx: ${it.trim()}") }
            File(shots, "gfxinfo.txt").writeText(stats)
        }
    }

    /** Drags on the screen as a finger does, in screen pixels. */
    private fun drag(x0: Float, y0: Float, x1: Float, y1: Float) {
        val start = SystemClock.uptimeMillis()
        fun send(action: Int, x: Float, y: Float, at: Long) {
            val event = MotionEvent.obtain(start, at, action, x, y, 0)
            event.source = InputDevice.SOURCE_TOUCHSCREEN
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        send(MotionEvent.ACTION_DOWN, x0, y0, start)
        for (i in 1..12) {
            send(MotionEvent.ACTION_MOVE, x0 + (x1 - x0) * i / 12, y0 + (y1 - y0) * i / 12, start + i * 16L)
            SystemClock.sleep(16)
        }
        send(MotionEvent.ACTION_UP, x1, y1, start + 13 * 16L)
        idle(500)
    }

    /** A cell's drawn rectangle: Compose reports a node under 48 dp shifted by half its touch-target growth. */
    private fun cellRect(name: String): Rect {
        val node = waitFor { node("sheets.cell.$name") } ?: throw AssertionError("no cell $name")
        val r = Rect().also(node::getBoundsInScreen)
        val min = (48 * context.resources.displayMetrics.density).toInt()
        val dy = maxOf(0, (min - r.height()) / 2)
        val dx = maxOf(0, (min - r.width()) / 2)
        return Rect(r.left + dx, r.top + dy, r.right + dx, r.bottom + dy)
    }

    private fun setText(tag: String, text: String) {
        val field = waitFor { node(tag) } ?: throw AssertionError("no $tag")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args))
        idle(200)
    }

    private fun longPress(tag: String) {
        val target = waitFor { node(tag) } ?: throw AssertionError("no $tag")
        check(target.performAction(AccessibilityNodeInfo.ACTION_LONG_CLICK)) { "$tag refused the long press" }
        idle(500)
    }

    /** The R3c editing screens: menus, dialogs, the handles, fill mode, the copy marker, U-3, CSV and the toast. */
    private fun r3cShots(prefix: String, budget: File, layout: File, filters: File, roster: File) {
        open(budget) {
            click("sheets.cell.B2")
            val b2 = cellRect("B2")
            val c4 = cellRect("C4")
            drag(b2.right - 2f, b2.bottom - 2f, c4.exactCenterX(), c4.exactCenterY())
            shoot("$prefix-01-range-handles")
            click("sheets.cell.B2")
            waitFor { node("sheets.menu.copy") }
            shoot("$prefix-02-context-menu")
            click("sheets.menu.insert")
            shoot("$prefix-03-insert-choice")
            back()
            click("sheets.cell.B2")
            click("sheets.menu.copy")
            click("sheets.cell.F2")
            idle(300)
            shoot("$prefix-04-copy-marker")
            click("sheets.cell.F2")
            click("sheets.menu.fill")
            shoot("$prefix-05-fill-mode")
            click("sheets.fillhint.close")
            longPress("sheets.tab.Sheet1")
            shoot("$prefix-06-tab-menu")
            click("sheets.tabmenu.rename")
            setText("sheets.rename.field", "a/b")
            click("sheets.rename.save")
            waitFor { node("sheets.rename.error") }
            shoot("$prefix-07-rename-refusal")
            back()
            idle(300)
            if (node("sheets.rename.field") != null) back()
            longPress("sheets.tab.Sheet1")
            click("sheets.tabmenu.duplicate")
            waitFor { node("sheets.tab.Sheet1 (2)") }
            longPress("sheets.tab.Sheet1 (2)")
            click("sheets.tabmenu.delete")
            waitFor { node("sheets.delete") }
            shoot("$prefix-08-delete-confirm")
            click("sheets.delete.confirm")
        }
        open(layout) {
            click("sheets.addsheet")
            shoot("$prefix-09-add-menu-unhide")
            back()
        }
        open(filters) {
            click("sheets.formula")
            waitFor { node("sheets.u3") }
            shoot("$prefix-10-u3-prompt")
            click("sheets.u3.cancel")
            shoot("$prefix-11-open-note")
        }
        open(roster) {
            click("sheets.addsheet")
            shoot("$prefix-12-csv-one-sheet")
            back()
            click("sheets.cell.F2")
            type("=1+2")
            idle(200)
            shoot("$prefix-13-csv-toast")
            // Undo the formula, so the roster stays as it was.
            click("sheets.undo")
        }
    }

    /** R3c (Android Part 1): phone and tablet windows, light and dark. Run with `-e sheetsTour r3c`. */
    @Test fun r3cTour() {
        assumeTrue(tourArg == "r3c")
        val budget = seedBudget()
        val layout = OfficeEnvironment.store(context).create("Layout (f04)", fixture("f04-layout.xlsx"), "xlsx")
        val filters = OfficeEnvironment.store(context).create(
            "Date filters (v01)", instrumentation.context.assets.open("sheets/viewer/v01-date-filter.xlsx").use { it.readBytes() }, "xlsx",
        )
        val roster = OfficeEnvironment.store(context).create("Team roster", fixture("f08-data.csv"), "csv")
        for ((size, window) in listOf("phone" to null, "tablet" to ("2560x1600" to 320)).filter { TourFilter.window(it.first) }) {
            if (window != null) {
                shell("wm size ${window.first}")
                shell("wm density ${window.second}")
                idle(1_500)
            }
            for (dark in TourFilter.modes()) {
                theme(dark)
                r3cShots("r3c-$size-${if (dark) "dark" else "light"}", budget, layout, filters, roster)
            }
            resetWindow()
            idle(1_500)
        }
    }

    /** R3c fix round 1 (M5): the phone's context menu as a bottom sheet, light and dark. `-e sheetsTour r3c-fix1`. */
    @Test fun r3cFix1Tour() {
        assumeTrue(tourArg == "r3c-fix1")
        val budget = seedBudget()
        for (dark in TourFilter.modes()) {
            theme(dark)
            val prefix = "r3c-fix1-phone-${if (dark) "dark" else "light"}"
            open(budget) {
                click("sheets.cell.B2")
                val b2 = cellRect("B2")
                val c4 = cellRect("C4")
                drag(b2.right - 2f, b2.bottom - 2f, c4.exactCenterX(), c4.exactCenterY())
                click("sheets.cell.B2")
                waitFor { node("sheets.menu.copy") } ?: throw AssertionError("no menu sheet")
                shoot("$prefix-01-menu-sheet")
                click("sheets.menu.insert")
                shoot("$prefix-02-insert-choice")
                back()
            }
        }
    }

    /** A mouse hovering at ([x], [y]) on the screen, as a trackpad or mouse does. */
    private fun hoverMouse(x: Float, y: Float) {
        val now = SystemClock.uptimeMillis()
        for ((i, action) in listOf(MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE, MotionEvent.ACTION_HOVER_MOVE).withIndex()) {
            val props = arrayOf(MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE })
            val coords = arrayOf(MotionEvent.PointerCoords().apply { this.x = x + i; this.y = y; pressure = 0f; size = 1f })
            val event = MotionEvent.obtain(now, now + i * 16L, action, 1, props, coords, 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0)
            // Straight to the screen's window (as Docs' pointer tests do): injected hover isn't routed to a window.
            instrumentation.runOnMainSync {
                androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry.getInstance()
                    .getActivitiesInStage(androidx.test.runner.lifecycle.Stage.RESUMED).firstOrNull()
                    ?.window?.decorView?.dispatchGenericMotionEvent(event)
            }
            event.recycle()
        }
        idle(400)
    }

    /** A mouse click at ([x], [y]): down and up of the primary button. */
    private fun clickMouse(x: Float, y: Float) {
        val now = SystemClock.uptimeMillis()
        fun send(action: Int, at: Long, buttons: Int) {
            val props = arrayOf(MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE })
            val coords = arrayOf(MotionEvent.PointerCoords().apply { this.x = x; this.y = y; pressure = 1f; size = 1f })
            val event = MotionEvent.obtain(now, at, action, 1, props, coords, 0, buttons, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0)
            instrumentation.uiAutomation.injectInputEvent(event, true)
            event.recycle()
        }
        send(MotionEvent.ACTION_DOWN, now, MotionEvent.BUTTON_PRIMARY)
        send(MotionEvent.ACTION_UP, now + 60, 0)
        idle(400)
    }

    /** The R3e phone screens: the Format button, the format sheet's tabs, Format… in the menu, merge and size dialogs. */
    private fun r3ePhoneShots(prefix: String, budget: File) {
        open(budget) {
            click("sheets.cell.B3")
            shoot("$prefix-01-top-bar-format")
            click("sheets.format")
            waitFor { node("sheets.format.sheet") } ?: throw AssertionError("no format sheet")
            shoot("$prefix-02-format-text")
            click("sheets.format.tab.cell")
            shoot("$prefix-03-format-cell")
            click("sheets.format.tab.number")
            waitFor { node("sheets.format.number.currency.example") }
            shoot("$prefix-04-format-number")
            click("sheets.format.number.custom")
            waitFor { node("sheets.format.custom.field") }
            shoot("$prefix-05-format-custom")
            click("sheets.format.close")
            idle(400)
            // Row height: the value opens a field in points.
            click("sheets.format")
            click("sheets.format.tab.cell")
            click("sheets.format.rowheight.value")
            waitFor { node("sheets.size.field") }
            shoot("$prefix-06-row-height")
            back()
            idle(300)
            if (node("sheets.size.field") != null) back()
            if (node("sheets.format.sheet") != null) click("sheets.format.close")
        }
        open(budget) {
            // Merging over values asks first.
            click("sheets.cell.A2")
            val a2 = cellRect("A2")
            val a3 = cellRect("A3")
            drag(a2.right - 2f, a2.bottom - 2f, a3.exactCenterX(), a3.exactCenterY())
            click("sheets.format")
            waitFor { node("sheets.format.sheet") } ?: throw AssertionError("no format sheet")
            idle(600)
            click("sheets.format.tab.cell")
            waitFor { node("sheets.format.merge") } ?: throw AssertionError("no Merge in the Cell tab")
            click("sheets.format.merge")
            waitFor { node("sheets.merge") } ?: throw AssertionError("no merge question")
            shoot("$prefix-09-merge-warning")
            click("sheets.merge.cancel")
            click("sheets.format.close")
            idle(400)
        }
        open(budget) {
            // A selection low on the screen stays above the menu sheet.
            click("sheets.cell.A40")
            click("sheets.cell.A40")
            waitFor { node("sheets.menu.format") } ?: throw AssertionError("no Format… in the menu")
            shoot("$prefix-07-menu-format-item")
            click("sheets.menu.format")
            waitFor { node("sheets.format.sheet") }
            shoot("$prefix-08-format-from-menu")
            click("sheets.format.close")
        }
    }

    /** Which groups of [tab] the fit shows at this width (OfficeRibbonFit, read through Docs' debug probe), logged and kept. */
    private fun logFit(prefix: String, tab: SheetRibbon.Tab): String {
        val fit = com.usesenko.app.office.editor.OfficeRibbonProbe.last
        val shown = SheetRibbon.TABS.getValue(tab).take(fit?.groups ?: 0).map { it.first.name }
        val width = context.resources.configuration.screenWidthDp
        val line = "$width dp, ${tab.name}: $fit; groups shown $shown"
        Log.i(TAG, "ribbon $line")
        File(shots, "$prefix-${tab.tag}-ribbon-fit.txt").writeText(line + "\n")
        return line
    }

    /**
     * R3e2: the ribbon's three tabs at 1,280 and 960 dp, light and dark, and the fit of each tab on the open Fold's
     * 884 dp (logged only). Run with `-e sheetsTour r3e2`.
     */
    @Test fun r3e2Tour() {
        assumeTrue(tourArg == "r3e2")
        val budget = seedBudget()
        val windows = listOf("1280" to ("2560x1600" to 320), "960" to ("1920x1200" to 320), "884" to ("1768x1200" to 320))
        for ((width, window) in windows) {
            for (dark in TourFilter.modes()) {
                if (width == "884" && dark) continue
                shell("wm size ${window.first}")
                shell("wm density ${window.second}")
                idle(1_500)
                theme(dark)
                val prefix = "r3e2-$width-${if (dark) "dark" else "light"}"
                open(budget) {
                    click("sheets.cell.B3")
                    waitFor { node("sheets.ribbon") } ?: throw AssertionError("no ribbon")
                    for (tab in SheetRibbon.Tab.entries) {
                        click("sheets.ribbon.tab.${tab.tag}")
                        idle(500)
                        logFit(prefix, tab)
                        if (width != "884") shoot("$prefix-${tab.tag}")
                    }
                    click("sheets.ribbon.tab.home")
                }
                resetWindow()
                idle(1_500)
            }
        }
    }

    /** Clicks a ribbon control, through More when the window is too narrow for its group. */
    private fun ribbon(tag: String) {
        closeMenus()
        if (node(tag) == null) {
            click("sheets.ribbon.more")
            waitFor { node(tag) } ?: throw AssertionError("$tag isn't in More either")
        }
        click(tag)
    }

    /** Closes open menus (a ribbon menu, and More around it) until the screen's own nodes show again. */
    private fun closeMenus() {
        repeat(3) {
            if (node("sheets.ribbon") != null) return
            back()
        }
    }

    /** The R3e wide screens: the ribbon, its menus, More at a narrow wide width, and the pointer's handle. */
    private fun r3eWideShots(prefix: String, budget: File, narrow: Boolean) {
        open(budget) {
            click("sheets.cell.B3")
            waitFor { node("sheets.ribbon") } ?: throw AssertionError("no ribbon")
            shoot("$prefix-10-ribbon")
            // Which groups the fit shows at this width (OfficeRibbonFit, read through Docs' debug probe).
            logFit(prefix, SheetRibbon.Tab.HOME)
            if (narrow) {
                click("sheets.ribbon.more")
                waitFor { node("sheets.ribbon.more.menu") }
                shoot("$prefix-11-ribbon-more")
                back()
                return@open
            }
            ribbon("sheets.ribbon.number")
            waitFor { node("sheets.ribbon.number.currency") }
            shoot("$prefix-12-ribbon-number")
            back()
            ribbon("sheets.ribbon.borders")
            waitFor { node("sheets.ribbon.borders.outside") }
            shoot("$prefix-13-ribbon-borders")
            back()
            closeMenus()
            click("sheets.ribbon.tab.cells")
            waitFor { node("sheets.ribbon.insertrows") }
            shoot("$prefix-14-ribbon-cells")
            click("sheets.ribbon.tab.home")
            // The pointer: a click selects, the square fill handle shows at the corner, the hovered cell is tinted.
            val c4 = cellRect("C4")
            clickMouse(c4.exactCenterX(), c4.exactCenterY())
            val d5 = cellRect("D5")
            hoverMouse(d5.exactCenterX(), d5.exactCenterY())
            shoot("$prefix-15-pointer")
        }
    }

    /** R3e (Android Part 2): phone, tablet and a narrow wide window, light and dark. Run with `-e sheetsTour r3e`. */
    @Test fun r3eTour() {
        assumeTrue(tourArg == "r3e")
        val only = InstrumentationRegistry.getArguments().getString("sheetsShots")
        val budget = seedBudget()
        val windows = listOf("phone" to null, "tablet" to ("2560x1600" to 320), "wide960" to ("1920x1200" to 320), "narrow" to ("1280x2000" to 336))
        for ((size, window) in windows) {
            for (dark in TourFilter.modes()) {
                val prefix = "r3e-$size-${if (dark) "dark" else "light"}"
                if (only != null && !prefix.contains(only)) continue
                if (window != null) {
                    shell("wm size ${window.first}")
                    shell("wm density ${window.second}")
                    idle(1_500)
                }
                theme(dark)
                if (window == null) r3ePhoneShots(prefix, budget) else r3eWideShots(prefix, budget, narrow = size == "narrow")
                resetWindow()
                idle(1_500)
            }
        }
    }

    private companion object {
        const val TAG = "SheetsTour"
    }
}
