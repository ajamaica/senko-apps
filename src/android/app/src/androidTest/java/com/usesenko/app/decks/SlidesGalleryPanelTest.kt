package com.usesenko.app.decks

import android.accessibilityservice.AccessibilityService
import android.view.KeyEvent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlidesToolView
import com.usesenko.app.decks.office.slidesFormatPalette
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * S4 critique #3 (fix round 1 I1): the ribbon gallery's own popup on emulator-5590, in a 600 dp wide window (the
 * narrowest with a ribbon). It hangs under its tool inside the window, stays inside at the right edge, meets the tool's
 * end edge in RTL, closes on a tap outside, Back and Esc, and Tab and the D-pad reach its tiles.
 */
@RunWith(AndroidJUnit4::class)
class SlidesGalleryPanelTest {
    @get:Rule val rule = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as android.app.Application
    private val model get() = DeckModel.get(app)
    private var project: DeckModel.Project? = null
    private val density get() = app.resources.displayMetrics.density
    private val tool = SlideRibbon.Tool.TRANSITION
    private val face = "slides.ribbon.${tool.tag}"
    private val gallery = "$face.gallery"

    private fun settle() = rule.waitUntil(20_000) { !model.busy }
    private fun exists(tag: String) = rule.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()

    @Before fun open() {
        // 600 dp at the emulator's 420 dpi.
        shell("wm size 1575x2400")
        instrumentation.waitForIdleSync()
        Thread.sleep(1_500)
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project = model.office { officeCreate() }
        rule.runOnUiThread { model.openID(project!!.id) }
        rule.waitUntil(20_000) { model.opened && !model.busy }
    }

    @After fun close() {
        resetWindow()
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project?.let { p -> runCatching { model.office { officeDelete(p) } } }
    }

    private fun host(alignment: Alignment, direction: LayoutDirection = LayoutDirection.Ltr) {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalOfficeFormatPalette provides slidesFormatPalette(), LocalLayoutDirection provides direction) {
                    Box(Modifier.fillMaxSize().padding(top = 96.dp, start = 16.dp, end = 16.dp)) {
                        Box(Modifier.align(alignment)) { SlidesToolView(model, tool) }
                    }
                }
            }
        }
        rule.waitForIdle()
    }

    /** A node's bounds on screen, in px (a popup's own bounds are in its own window). */
    private fun onScreen(tag: String): Rect {
        val node = rule.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode("no $tag")
        val at = node.positionOnScreen
        return Rect(at.x, at.y, at.x + node.size.width, at.y + node.size.height)
    }

    private fun window(): Rect {
        val metrics = app.resources.displayMetrics
        return Rect(0f, 0f, metrics.widthPixels.toFloat(), metrics.heightPixels.toFloat())
    }

    private fun openGallery() {
        rule.onNodeWithTag(face).performClick()
        rule.waitUntil(5_000) { exists(gallery) }
        rule.waitForIdle()
    }

    @Test fun itHangsUnderItsToolInsideTheWindow() {
        host(Alignment.TopStart)
        openGallery()
        val tool = onScreen(face)
        val panel = onScreen(gallery)
        val window = window()
        assertTrue("under the tool: tool $tool panel $panel", panel.top >= tool.bottom - 1 && panel.top <= tool.bottom + 24 * density)
        assertEquals("starts at the tool's start", tool.left, panel.left, 8 * density + 1)
        assertTrue("inside the window: $panel in $window", panel.left >= window.left && panel.right <= window.right && panel.bottom <= window.bottom)
    }

    @Test fun theRightMostToolKeepsThePanelInsideTheWindow() {
        host(Alignment.TopEnd)
        openGallery()
        val tool = onScreen(face)
        val panel = onScreen(gallery)
        val window = window()
        assertTrue("the panel is wider than the room right of the tool: $tool $panel", tool.left + panel.width > window.right)
        assertTrue("clamped inside the window, 8 dp from its edge: $panel in $window", panel.right <= window.right - 8 * density + 1 && panel.left >= window.left)
        assertTrue("still under the tool", panel.top >= tool.bottom - 1)
    }

    @Test fun inRightToLeftItMeetsTheToolsEndEdge() {
        host(Alignment.TopStart, LayoutDirection.Rtl)   // start is the right in RTL
        openGallery()
        val tool = onScreen(face)
        val panel = onScreen(gallery)
        assertEquals("end edges meet: tool $tool panel $panel", tool.right, panel.right, 8 * density + 1)
        assertTrue(panel.top >= tool.bottom - 1)
    }

    @Test fun aTapOutsideClosesIt() {
        host(Alignment.TopStart)
        openGallery()
        val window = window()
        shell("input tap ${(window.right - 20 * density).toInt()} ${(window.bottom - 200 * density).toInt()}")
        rule.waitUntil(5_000) { !exists(gallery) }
    }

    @Test fun backClosesIt() {
        host(Alignment.TopStart)
        openGallery()
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        rule.waitUntil(5_000) { !exists(gallery) }
    }

    @Test fun tabAndTheDpadReachTheTilesAndEscClosesIt() {
        host(Alignment.TopStart)
        openGallery()
        fun focused(): List<String> =
            rule.onAllNodes(androidx.compose.ui.test.SemanticsMatcher("focused") { node -> node.config.getOrNull(SemanticsProperties.Focused) == true }, useUnmergedTree = true)
                .fetchSemanticsNodes().mapNotNull { node -> node.config.getOrNull(SemanticsProperties.TestTag) }
        // The panel takes focus as it opens (its pane), so the keys go to its window.
        rule.waitUntil(3_000) { rule.onAllNodes(androidx.compose.ui.test.SemanticsMatcher("pane") { it.config.getOrNull(SemanticsProperties.PaneTitle) != null && it.config.getOrNull(SemanticsProperties.Focused) == true }).fetchSemanticsNodes().isNotEmpty() }
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_TAB)
        rule.waitForIdle()
        rule.waitUntil(3_000) { focused().any { it.startsWith("$face.") && it != gallery } }
        val first = focused().first { it.startsWith("$face.") && it != gallery }
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_RIGHT)
        rule.waitForIdle()
        rule.waitUntil(3_000) { focused().any { it.startsWith("$face.") && it != gallery && it != first } }
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_ESCAPE)
        rule.waitUntil(5_000) { !exists(gallery) }
        assertFalse(exists(gallery))
    }
}
