package com.usesenko.app.images

import android.app.Application
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.unit.Density
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.images.ui.historyRows
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/** Adjust's panel in the editor (iOS twin: the panel tests in ImagesAdjustTests and ImagesLayoutTests' Adjust cases). */
class ImagesAdjustPanelTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-adjust-panel-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() {
        ImagesEditorLayout.wideMinWidthOverride = null
        InstrumentationRegistry.getInstrumentation().runOnMainSync { model.dropAsk() }
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun idle() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun bounds(tag: String) = rule.onNodeWithTag(tag).getBoundsInRoot()
    private fun exists(tag: String) = rule.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()
    private fun image() {
        model.submit {}.get(); model.create("Adjust panel", 64, 64, "white"); model.submit {}.get()
        model.run("layer.new.layer"); model.submit {}.get()
        model.run("edit.fill", JSONObject().put("color", "#cc3322")); model.submit {}.get()
    }
    /** The editor at [fontScale], phone ([wide] false: the width rule raised so it stays compact) or wide, Adjust open. */
    private fun open(wide: Boolean = false, fontScale: Float? = null) {
        ImagesEditorLayout.wideMinWidthOverride = if (wide) 1f else 100_000f
        rule.setContent {
            val d = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(d.density, fontScale ?: d.fontScale)) { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        }
        idle()
        rule.onNodeWithTag("images.tool.adjustments").performScrollTo().performClick(); idle()
    }

    @Test fun phoneShowsDialsRulerAndHeaderActions() {
        image(); open()
        ImagesAdjustDial.entries.forEach { rule.onNodeWithTag("images.adjust.dial.${it.id}").assertExists() }
        listOf("images.adjust.slider", "images.adjust.looks", "images.adjust.reset", "images.adjust.done", "images.adjust.all").forEach { assertTrue(it, exists(it)) }
        // One page at a time: the looks row is laid out but not placed.
        assertFalse(exists("images.adjust.look.warm"))
        rule.onNodeWithTag("images.adjust.slider").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "0"))
        rule.onNodeWithTag("images.adjust.reset").assertIsDisplayed()
    }

    @Test fun phoneCanvasKeeps240dpAndLooksPageKeepsTheHeight() {
        image(); open()
        val canvas = bounds("images.canvas")
        assertTrue("canvas ${canvas.bottom - canvas.top}", (canvas.bottom - canvas.top).value >= 240f)
        val inspector = bounds("images.inspector")
        rule.onNodeWithTag("images.adjust.looks").performClick(); idle()
        assertTrue(model.adjustLooksOpen)
        rule.onNodeWithTag("images.adjust.look.warm").assertIsDisplayed()
        assertFalse(exists("images.adjust.slider"))
        val after = bounds("images.inspector")
        assertEquals((inspector.bottom - inspector.top).value, (after.bottom - after.top).value, 0.5f)
        // Choosing a look stays on the Looks page.
        rule.onNodeWithTag("images.adjust.look.warm").performClick(); idle()
        assertTrue(model.adjustLooksOpen)
        assertEquals(ImagesAdjustLook.WARM, model.state.value.adjust.values.look)
        rule.onNodeWithTag("images.adjust.looks").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, app.getString(com.usesenko.app.R.string.images_on)))
    }

    @Test fun setProgressMovesTheValueAndDoneCommitsOneStep() {
        image(); open()
        val before = model.state.value.historyRows().size
        rule.onNodeWithTag("images.adjust.slider").performSemanticsAction(SemanticsActions.SetProgress) { it(-0.5f) }; idle()
        assertEquals(-0.5, model.state.value.adjust.values[ImagesAdjustDial.EXPOSURE], 1e-9)
        rule.onNodeWithTag("images.adjust.slider").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "−0.5"))
        rule.onNodeWithTag("images.adjust.done").performClick(); idle()
        assertFalse(model.state.value.adjust.isPending)
        assertEquals(before + 1, model.state.value.historyRows().size)
        assertEquals("Adjust", model.state.value.historyRows().last().label)
    }

    @Test fun aTextLayerShowsTheReasonAndAllAdjustmentsOnly() {
        image()
        model.run("type.create", JSONObject().put("text", "Hi").put("size", 12.0).put("x", 8).put("y", 20)); model.submit {}.get()
        open()
        rule.onNodeWithTag("images.adjust.ineligible").assertIsDisplayed()
        assertTrue(exists("images.adjust.all"))
        listOf("images.adjust.slider", "images.adjust.reset", "images.adjust.done", "images.adjust.looks", "images.adjust.dial.exposure").forEach { assertFalse(it, exists(it)) }
    }

    @Test fun allAdjustmentsKeepsInvertAndTheList() {
        image(); open()
        rule.onNodeWithTag("images.adjust.all").performScrollTo().performClick(); idle()
        rule.onNodeWithTag("images.operation.invert").assertExists()
        rule.onNodeWithTag("images.adjust.back").performClick(); idle()
        assertTrue(exists("images.adjust.slider"))
    }

    @Test fun wideShowsRowsTilesAndApply() {
        image(); open(wide = true)
        ImagesAdjustDial.entries.forEach { rule.onNodeWithTag("images.adjust.dial.${it.id}").assertExists() }
        ImagesAdjustLook.entries.forEach { rule.onNodeWithTag("images.adjust.look.${it.id}").assertExists() }
        assertFalse(exists("images.adjust.looks"))
        rule.onNodeWithTag("images.adjust.done").assertExists()
        rule.onNodeWithTag("images.adjust.dial.sharpen").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "0"))
    }

    @Test fun largestFontKeepsTargetsAndTheCanvas() {
        image(); open(fontScale = 2f)
        listOf("images.adjust.reset", "images.adjust.done", "images.adjust.looks").forEach {
            val b = bounds(it); assertTrue("$it ${b.bottom - b.top}", (b.bottom - b.top).value >= 47.5f)
        }
        val window = rule.onRoot().getBoundsInRoot()
        val panel = (bounds("images.inspector").bottom - bounds("images.panel.header").top).value
        assertTrue("panel $panel ≤ half the editor", panel <= (window.bottom - window.top).value * 0.5f)
        val node = rule.onNodeWithTag("images.adjust.slider").fetchSemanticsNode()
        assertTrue(node.config.getOrNull(SemanticsActions.SetProgress) != null)
    }
}
