package com.usesenko.app.office.sheets

import android.app.Activity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.core.OfficeRibbonFit
import com.usesenko.app.office.editor.OfficeRibbonProbe
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * R3e2: the ribbon's fit as the screen draws it, on emulator-5584. At the open Fold's 884 dp every tab shows all its
 * groups; at font scale 1.3 (960 and 884 dp) the font and size fields grow with their text instead of cutting it, and
 * the screen's fit is OfficeRibbonFit's on what it measured (a group that no longer fits goes into More, from the end).
 */
@RunWith(AndroidJUnit4::class)
class SheetsRibbonFitTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private lateinit var file: File
    private var fontScale = "1.0"

    @Before fun setUp() {
        fontScale = shell("settings get system font_scale").trim().ifEmpty { "1.0" }
        val bytes = runBlocking { SheetsEngine.create().use { it.save("xlsx").bytes } }
        file = File(OfficeEnvironment.documentsDir(context).apply { mkdirs() }, "Sheets ribbon fit.xlsx").apply { writeBytes(bytes) }
    }

    @After fun tearDown() {
        shell("settings put system font_scale $fontScale")
        resetWindow()
        idle(1_000)
        file.delete()
    }

    private fun window(size: String, density: Int) {
        shell("wm size $size")
        shell("wm density $density")
        idle(1_500)
    }

    /** Opens the file and reads each tab's fit and measured widths: (tab, fit, widths). */
    private fun eachTab(block: (SheetRibbon.Tab, OfficeRibbonFit.Fit, List<List<Double>>) -> Unit) {
        val scenario = ActivityScenario.launch<Activity>(SheetsActivity.intent(context, file))
        try {
            waitFor(15_000) { node("sheets.ribbon") } ?: throw AssertionError("no ribbon")
            idle(800)
            for (tab in SheetRibbon.Tab.entries) {
                click("sheets.ribbon.tab.${tab.tag}")
                idle(600)
                block(tab, OfficeRibbonProbe.last ?: throw AssertionError("no fit"), OfficeRibbonProbe.widths)
            }
            click("sheets.ribbon.tab.home")
        } finally {
            scenario.close()
            idle(500)
        }
    }

    private val fontIndex = 0 to 1
    private fun fontField(widths: List<List<Double>>) = widths[1][0]
    private fun sizeField(widths: List<List<Double>>) = widths[1][1]

    /** The open Fold (884 dp): every tab in one row, the controls at their declared widths. */
    @Test fun everyTabFitsOnTheFoldsWidth() {
        window("1768x1200", 320)
        eachTab { tab, fit, widths ->
            assertEquals("$tab at 884 dp", OfficeRibbonFit.Fit(SheetRibbon.TABS.getValue(tab).size, 0, false), fit)
            assertEquals("$tab drawn as declared", SheetRibbon.widths(tab), widths.map { g -> g.map { Math.round(it).toDouble() } })
        }
    }

    /**
     * Font scale 1.3 at 960 and 884 dp: the fields grew past their 1.0 widths ("Calibri" and "11" whole), the other
     * controls kept theirs, and the screen's fit is OfficeRibbonFit's on the measured widths. Logged for the report.
     */
    @Test fun largeTextGrowsTheFieldsAndTheFitFollows() {
        shell("settings put system font_scale 1.3")
        for ((size, dp) in listOf("1920x1200" to 960, "1768x1200" to 884)) {
            window(size, 320)
            eachTab { tab, fit, widths ->
                val expected = OfficeRibbonFit.fit(widths, dp - SheetRibbon.ROW_PADDING)
                assertEquals("$tab at $dp dp, font 1.3: the screen's fit is the model's", expected, fit)
                val shown = SheetRibbon.TABS.getValue(tab).take(if (fit.groups > 0) fit.groups else 0).map { it.first.name }
                android.util.Log.i("SheetsRibbonFitTest", "font 1.3, $dp dp, $tab: $fit, groups shown $shown, widths $widths")
                if (tab == SheetRibbon.Tab.HOME) {
                    // The fields are measured in the first group that shows them (More holds the rest).
                    if (fit.groups >= 2) {
                        assertTrue("the font field grew with its text: ${fontField(widths)}", fontField(widths) > SheetRibbon.FONT_FIELD)
                        assertTrue("the size field holds \"11\" whole: ${sizeField(widths)}", sizeField(widths) >= SheetRibbon.SIZE_FIELD)
                    }
                    assertTrue("Clipboard and Font always show", fit.groups >= 2)
                } else {
                    // Cells and Data have no text fields: their fixed widths still fit.
                    assertEquals("$tab", OfficeRibbonFit.Fit(SheetRibbon.TABS.getValue(tab).size, 0, false), fit)
                }
            }
        }
    }
}
