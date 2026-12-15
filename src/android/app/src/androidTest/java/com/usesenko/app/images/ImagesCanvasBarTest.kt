package com.usesenko.app.images

import android.app.Application
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesCanvasBar
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/**
 * The bar under the canvas on the real engine (iOS twins: the zoom test's percentage checks, testAddPillOpensTheLayersAddMenu,
 * testLayerChipOpensLayers): the percentage toggles Fit and 100% and holds the presets and steps on a long press, + Add opens
 * the one Add menu, the chip opens and closes Layers, large text stacks the bar, the floating toolbar shows only a tool's
 * options, and the wide bar's three widths.
 */
class ImagesCanvasBarTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-bar-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() {
        ImagesEditorLayout.wideMinWidthOverride = null
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun flush() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun bounds(tag: String): Rect = rule.onNodeWithTag(tag).getBoundsInRoot().let { Rect(it.left.value, it.top.value, it.right.value, it.bottom.value) }
    private fun exists(tag: String) = rule.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().isNotEmpty()
    private fun percent() = rule.onNodeWithTag("images.canvas.tool.zoom").fetchSemanticsNode().config[SemanticsProperties.StateDescription]
    private fun image(title: String, fontScale: Float? = null) {
        ImagesEditorLayout.wideMinWidthOverride = 100_000f
        model.submit {}.get(); model.create(title, 640, 480, "white"); model.submit {}.get()
        rule.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale ?: density.fontScale)) {
                SenkoTheme { ImagesScreen(model, emptyList()) {} }
            }
        }
        flush()
    }
    private fun holdPercent() { rule.onNodeWithTag("images.canvas.tool.zoom").performTouchInput { longClick() }; flush() }

    @Test fun percentageTogglesFitAndActualPixelsAndHoldsTheSteps() {
        image("Zoom")
        // Always the real scale ("NN%"), never "Fit".
        assertTrue(percent(), percent().endsWith("%"))
        assertTrue(model.canvasFitted)
        rule.onNodeWithTag("images.canvas.tool.zoom").performClick(); flush()
        assertEquals("fitted → 100%", 1f / model.canvasFitScale, model.canvasZoom, 1e-3f)
        assertEquals("100%", percent())
        rule.onNodeWithTag("images.canvas.tool.zoom").performClick(); flush()
        assertTrue("100% → Fit", model.canvasFitted)
        // Touch and hold: Fit, 50, 100, 200, then Zoom in and Zoom out (the phone bar has no step buttons).
        holdPercent()
        listOf("images.zoom.menu.fit", "images.zoom.50", "images.zoom.100", "images.zoom.200", "images.zoom.out").forEach { assertTrue(it, exists(it)) }
        val order = listOf("images.zoom.menu.fit", "images.zoom.50", "images.zoom.100", "images.zoom.200", "images.zoom.in", "images.zoom.out").map { bounds(it).top }
        assertEquals("menu order", order.sorted(), order)
        rule.onNodeWithTag("images.zoom.in").performClick(); flush()
        assertEquals(1.5f, model.canvasZoom, 1e-4f)
        holdPercent(); rule.onNodeWithTag("images.zoom.200").performClick(); flush()
        assertEquals("200%", percent())
        rule.onNodeWithTag("images.zoom.fit").performClick(); flush()
        assertTrue("the bar's Fit", model.canvasFitted)
        shot("t8-bar-phone")
    }

    /** The floating toolbar holds only the open tool's options: nothing with no tool or a tool without any, no zoom with Brush. */
    @Test fun floatingToolbarShowsOnlyToolOptions() {
        image("Options")
        assertFalse("no tool: no floating toolbar", exists("images.canvas.tools"))
        model.inspector(ImagesTools.Inspector.ADJUST); flush()
        assertFalse("Adjust has no canvas options", exists("images.canvas.tools"))
        model.inspector(ImagesTools.Inspector.PAINT); flush()
        assertTrue(exists("images.canvas.tools")); assertTrue(exists("images.canvas.tool.brush"))
        assertFalse("the zoom left the floating toolbar", exists("images.zoom.in"))
        assertTrue(exists("images.canvas.tool.zoom"))
    }

    /** + Add opens the one Add menu (the Layers +'s items, in order); Text enters the Text tool. */
    @Test fun addPillOpensTheAddMenuAndTextOpensTheTextTool() {
        image("Add")
        rule.onNodeWithTag("images.bar.add").performClick(); flush()
        val tags = listOf("images.addImage", "images.layers.add.layer", "images.layers.add.text", "images.layers.add.adjustment", "images.layers.add.group")
        val tops = tags.map { bounds(it).top }
        assertEquals("one order", tops.sorted(), tops)
        shot("t8-bar-add-menu")
        rule.onNodeWithTag("images.layers.add.text").performClick(); flush()
        assertEquals(ImagesTools.Inspector.TEXT, model.state.value.inspector)
        // Empty layer from the pill adds one; the image stops being blank.
        model.inspector(ImagesTools.Inspector.NONE); flush()
        assertTrue(model.state.value.blank)
        rule.onNodeWithTag("images.bar.add").performClick(); flush()
        rule.onNodeWithTag("images.layers.add.layer").performClick(); flush()
        assertFalse(model.state.value.blank)
        assertNull(model.state.value.error)
    }

    /** The chip names the selected layer and opens (then closes) Layers. */
    @Test fun layerChipOpensAndClosesLayers() {
        image("Chip")
        val name = model.layerRows().first { it.selected }.name
        rule.onNodeWithTag("images.bar.layer").assert(SemanticsMatcher.expectValue(SemanticsProperties.ContentDescription, listOf(name)))
        rule.onNodeWithTag("images.bar.layer").performClick(); flush()
        assertEquals(ImagesTools.Inspector.LAYERS, model.state.value.inspector)
        // On the phone the bar steps aside while Layers is open (the panel has its own +); the canvas takes its room.
        assertFalse("no bar while Layers is open", exists("images.bar"))
        rule.onNodeWithTag("images.panel.close").performClick(); flush()
        assertEquals(ImagesTools.Inspector.NONE, model.state.value.inspector)
        assertTrue("the bar returns when Layers closes", exists("images.bar.layer"))
    }

    /** The percentage is a button to TalkBack (a tap toggles Fit and 100%). */
    @Test fun percentageIsAButton() {
        image("Role")
        rule.onNodeWithTag("images.canvas.tool.zoom").assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button))
    }

    /** The image fits the whole canvas with no tool open; a tool with options reserves the toolbar's band, and Fit refits. */
    @Test fun bandIsReservedOnlyWhileTheToolbarShows() {
        image("Band")
        val none = model.canvasFitScale
        model.inspector(ImagesTools.Inspector.SELECTION); flush()
        assertTrue("the band shrinks the Fit: $none → ${model.canvasFitScale}", model.canvasFitScale <= none)
        assertEquals(1f, model.canvasZoom)
        model.inspector(ImagesTools.Inspector.NONE); flush()
        assertEquals(none, model.canvasFitScale, 1e-4f)
    }

    /** Large text stacks the bar (Add and the chip, then the percentage and Fit), the chip without its name; every target 48dp. */
    @Test fun largeTextStacksTheBar() {
        image("Large", fontScale = 2f)
        val add = bounds("images.bar.add"); val chip = bounds("images.bar.layer"); val zoom = bounds("images.canvas.tool.zoom"); val fit = bounds("images.zoom.fit")
        assertTrue("two rows", zoom.top >= add.bottom - 0.5f && fit.top >= chip.bottom - 0.5f)
        listOf(add, chip, zoom, fit).forEach { assertTrue("48dp target: $it", it.height >= 47.5f && it.width >= 47.5f) }
        assertTrue("the chip drops the name: ${chip.width}", chip.width < 80f)
        rule.onNodeWithTag("images.bar.layer").assert(SemanticsMatcher.expectValue(SemanticsProperties.ContentDescription,
            listOf(model.layerRows().first { it.selected }.name)))
        shot("t8-bar-large-text")
    }

    /** The wide bar at its three widths: the slider from 420dp, the steps as buttons from 280dp, else in the percentage's menu. */
    @Test fun wideBarArrangements() {
        model.submit {}.get(); model.create("Wide", 640, 480, "white"); model.submit {}.get()
        var width by mutableFloatStateOf(500f)
        rule.setContent {
            val state by model.state.collectAsState()
            SenkoTheme { Box(Modifier.requiredWidth(width.dp)) { ImagesCanvasBar(state, model, wide = true, onAddImage = {}) } }
        }
        flush()
        assertFalse("no + Add on wide", exists("images.bar.add"))
        listOf("images.zoom.slider", "images.zoom.out", "images.zoom.in", "images.canvas.tool.zoom", "images.zoom.fit").forEach { assertTrue(it, exists(it)) }
        rule.onNodeWithTag("images.bar.layer").assert(SemanticsMatcher.keyNotDefined(SemanticsActions.OnClick))
        rule.onNodeWithTag("images.zoom.in").performClick(); flush()
        assertEquals(1.5f, model.canvasZoom, 1e-4f)
        width = 320f; flush()
        assertFalse(exists("images.zoom.slider")); assertTrue(exists("images.zoom.in")); assertTrue(exists("images.zoom.out"))
        width = 250f; flush()
        assertFalse(exists("images.zoom.in"))
        holdPercent()
        rule.onNodeWithTag("images.zoom.out").performClick(); flush()
        assertEquals(1f, model.canvasZoom, 1e-4f)
    }

    private fun shot(name: String) {
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("screencap -p /data/local/tmp/$name.png").close()
        Thread.sleep(1500)
    }
}
