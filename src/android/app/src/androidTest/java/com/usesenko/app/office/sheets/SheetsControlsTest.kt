package com.usesenko.app.office.sheets

import android.graphics.Rect
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FormatColorText
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.office.editor.FontMenu
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.office.editor.OfficeFormatChoices
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.office.editor.SizeStepper
import com.usesenko.app.office.editor.Swatches
import com.usesenko.app.office.editor.Tabs
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The shared format controls as the Sheets screen uses them (re-review notes 2 and M6): a disabled font field, size
 * stepper and swatch button can't be used, and the tabs draw their outline from the palette. Hosted in a test window
 * on emulator-5584, read through accessibility and a screenshot.
 */
@RunWith(AndroidJUnit4::class)
class SheetsControlsTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private var host: ActivityScenario<OfficeEditorActivity>? = null

    @After fun tearDown() {
        host?.close()
    }

    @OptIn(ExperimentalComposeUiApi::class)
    private fun show(content: @androidx.compose.runtime.Composable () -> Unit) {
        val holder = File(context.cacheDir, "sheets-controls-host").apply { mkdirs() }
        val doc = File(holder, "Host.docx").apply { writeBytes(OfficeTestAssets.file("templates/blank.docx").readBytes()) }
        host = ActivityScenario.launch(OfficeEditorActivity.intent(context, doc))
        host!!.onActivity {
            (it as ComponentActivity).setContent {
                SenkoTheme(darkTheme = false) { Box(Modifier.semantics { testTagsAsResourceId = true }) { content() } }
            }
        }
        idle(800)
    }

    @Test fun disabledControlsCantBeUsed() {
        var picked = 0
        show {
            Column(Modifier.padding(32.dp)) {
                FontMenu("Arial", { picked++ }, Modifier.width(200.dp), tag = "test.off.font", enabled = false)
                SizeStepper(11, { picked++ }, tag = "test.off.size", enabled = false)
                Swatches(true, R.string.office_font_color, "test.off.color", Icons.Outlined.FormatColorText, OfficeFormatChoices.COLORS, null, { null }, enabled = false) { picked++ }
                FontMenu("Arial", { picked++ }, Modifier.width(200.dp), tag = "test.on.font")
                SizeStepper(11, { picked++ }, tag = "test.on.size")
            }
        }
        for (tag in listOf("test.off.font", "test.off.size", "test.off.size.smaller", "test.off.size.larger", "test.off.color")) {
            val n = waitFor { node(tag) } ?: throw AssertionError("no $tag")
            assertFalse("$tag is disabled", n.isEnabled)
            n.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK)
            idle(300)
        }
        assertEquals("no menu opened", null, node("test.off.font.Calibri"))
        assertEquals(null, node("test.off.size.12"))
        assertEquals(0, picked)
        // The same controls, enabled: the font list opens and a pick goes through.
        assertTrue(node("test.on.font")!!.isEnabled)
        assertTrue(node("test.on.size.larger")!!.isEnabled)
        node("test.on.size.larger")!!.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK)
        idle(300)
        assertEquals(1, picked)
        node("test.on.font")!!.performAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK)
        assertNotNull("the font list", waitFor { node("test.on.font.Calibri") })
    }

    /**
     * The tabs draw their outline in the theme's `outline` (Style `line`; here a red one to find it). Before 1.0 Docs drew
     * its own grey (0xFF79747E) from the Docs format palette, which 1.0 retired for the theme's roles.
     */
    @Test fun theTabsOutlineIsTheThemesOutline() {
        show {
            MaterialTheme(colorScheme = MaterialTheme.colorScheme.copy(outline = Color.Red)) {
                Box(Modifier.padding(32.dp)) {
                    Tabs(0, {}, listOf(R.string.sheets_format_text to "test.tab.a", R.string.sheets_format_cell to "test.tab.b"), "test.tabs", Modifier.width(300.dp))
                }
            }
        }
        val r = Rect().also { (waitFor { node("test.tabs") } ?: throw AssertionError("no tabs")).getBoundsInScreen(it) }
        val shot = instrumentation.uiAutomation.takeScreenshot() ?: throw AssertionError("no screenshot")
        // The outline's top edge, a quarter of the way in (clear of the rounded ends).
        val x = r.left + r.width() / 4
        val red = (r.top..r.top + 4).any { y ->
            val p = shot.getPixel(x, y)
            android.graphics.Color.red(p) > 200 && android.graphics.Color.green(p) < 90 && android.graphics.Color.blue(p) < 90
        }
        assertTrue("the outline is the palette's red at ($x, ${r.top})", red)
    }
}
