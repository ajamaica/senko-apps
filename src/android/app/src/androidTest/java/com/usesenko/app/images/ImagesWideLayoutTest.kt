package com.usesenko.app.images

import android.app.Application
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.assertTextContains
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.Lifecycle
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.semantics.SemanticsActions
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/**
 * The wide layout (mockup 5) on the real engine, and what a compact ↔ wide switch keeps (iOS twins:
 * testWideLayoutShowsToolColumnPanelTabsAndLayers, testLayoutSwitchKeepsRenameAndPositionSheet). The switch is real: the
 * width rule is lowered so this phone lays out wide, then raised again, recomposing the same editor.
 */
class ImagesWideLayoutTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-wide-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() {
        ImagesEditorLayout.wideMinWidthOverride = null
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun flush() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun back() { rule.runOnUiThread { rule.activity.onBackPressedDispatcher.onBackPressed() }; flush(); flush() }
    private fun steps() = model.state.value.document?.optJSONArray("history")?.length() ?: 0
    private fun compact() { ImagesEditorLayout.wideMinWidthOverride = 100_000f; flush() }
    private fun wide() { ImagesEditorLayout.wideMinWidthOverride = 300f; flush() }
    private fun open(title: String): Long {
        model.submit {}.get(); model.create(title, 64, 64, "white"); model.submit {}.get()
        model.run("layer.new.layer"); model.submit {}.get()
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); model.submit {}.get()
        assertNull(model.state.value.error)
        return checkNotNull(model.state.value.document).getLong("activeLayer")
    }

    @Test fun modelRenameCommitsOnceAndColorsSwap() {
        val layer = open("Model")
        val history = steps(); val identity = model.state.value.identity
        model.layerRename.begin(layer, "Layer 1"); model.layerRename.edit("Sky")
        assertEquals(identity, model.state.value.identity)
        model.commitLayerRename(); model.submit {}.get()
        assertEquals(history + 1, steps())
        assertEquals("Sky", model.layerRows().first { it.id == layer }.name)
        // Esc: nothing commits.
        model.layerRename.begin(layer, "Sky"); model.layerRename.edit("Sea"); model.layerRename.cancel()
        model.commitLayerRename(); model.submit {}.get()
        assertEquals(history + 1, steps())
        model.brushColor = "#af451f"; model.secondaryColor = "#ffffff"
        model.swapColors()
        assertEquals("#ffffff", model.brushColor); assertEquals("#af451f", model.secondaryColor)
    }

    /**
     * The screen's own exits (final review I1): going to the background (ON_STOP) applies a layer name being typed, and
     * Back closes the image through close(), applying it first, so nothing of it reaches the next image.
     */
    @Test fun backgroundAndBackCommitAnOpenRename() {
        val layer = open("Lifecycle")
        compact()
        model.inspector(ImagesTools.Inspector.LAYERS)
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
        val project = checkNotNull(model.state.value.project)
        val history = steps()
        model.beginLayerRename(layer, "Layer 1"); model.layerRename.edit("Sky"); flush()
        rule.activityRule.scenario.moveToState(Lifecycle.State.CREATED); flush()
        assertNull(model.layerRename.current)
        assertEquals("Sky", model.layerRows().first { it.id == layer }.name)
        assertEquals(history + 1, steps())
        rule.activityRule.scenario.moveToState(Lifecycle.State.RESUMED); flush()
        model.beginLayerRename(layer, "Sky"); model.layerRename.edit("Sea"); flush()
        // Back closes the panel, which applies the name, then the image.
        back()
        assertEquals(ImagesTools.Inspector.NONE, model.state.value.inspector)
        assertNull(model.layerRename.current)
        assertEquals("Sea", model.layerRows().first { it.id == layer }.name)
        rule.onNodeWithTag("images.tool.layers").performScrollTo().performClick(); flush()
        model.beginLayerRename(layer, "Sea"); model.layerRename.edit("Shore"); flush()
        rule.onNodeWithTag("images.editor.done").performClick(); flush(); flush()
        assertNull("Close closed the image", model.state.value.project)
        assertNull(model.layerRename.current); assertFalse(model.textEditing)
        model.open(project); flush()
        assertEquals("Shore", model.layerRows().first { it.id == layer }.name)
    }

    @Test fun layoutSwitchKeepsRenameAndPositionDialog() {
        val layer = open("Switch")
        compact()
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
        // The phone: Layers on the strip, History in the menu.
        rule.onNodeWithTag("images.tool.layers").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.layers.row.$layer").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.layers.rename").performTextReplacement("Sky"); flush()
        val identity = model.state.value.identity; val history = steps()

        // Compact → wide → compact with the name half-typed: the field moves over with "Sky", nothing commits.
        wide()
        rule.onNodeWithTag("images.tools").assertExists()
        rule.onNodeWithTag("images.tool.layers").assertDoesNotExist()
        rule.onNodeWithTag("images.panel.tab.properties").assertIsSelected()
        rule.onNodeWithTag("images.layers.rename").assertTextContains("Sky")
        assertEquals("the wide Layers panel takes over the name being typed", ImagesRenameDraft(layer, "Sky"), model.layerRename.current)
        assertEquals(identity, model.state.value.identity)
        shot("images-wide-rename")
        compact()
        rule.onNodeWithTag("images.layers.rename").assertTextContains("Sky")
        assertEquals(identity, model.state.value.identity); assertEquals(history, steps())
        // Done on the keyboard commits it: one step.
        rule.onNodeWithTag("images.layers.rename").performImeAction(); flush()
        assertEquals(history + 1, steps())
        assertEquals("Sky", model.layerRows().first { it.id == layer }.name)

        // Position & size open with X typed, compact → wide → compact: still open with "5"; Cancel changes nothing.
        rule.onNodeWithTag("images.tool.move").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.move.actions").performClick(); flush()
        rule.onNodeWithTag("images.move.position").performClick(); flush()
        rule.onNodeWithTag("images.move.position.x").performTextReplacement("5"); flush()
        val moved = model.state.value.identity
        wide()
        rule.onNodeWithTag("images.move.position.x").assertTextContains("5")
        compact()
        rule.onNodeWithTag("images.move.position.x").assertTextContains("5")
        rule.onNodeWithTag("images.move.position.cancel").performClick(); flush()
        rule.onNodeWithTag("images.move.position.x").assertDoesNotExist()
        assertEquals(moved, model.state.value.identity)
        assertEquals(ImagesTools.Inspector.MOVE, model.state.value.inspector)

        // Zoom (the canvas is kept, not rebuilt at Fit) and Move's pending transform (nothing commits) survive too. The phone
        // bar's Zoom in is in the percentage's long-press menu.
        rule.onNodeWithTag("images.canvas.tool.zoom").performTouchInput { longClick() }; flush()
        rule.onNodeWithTag("images.zoom.in").performClick(); flush()
        assertFalse("zoomed in", zoomIsFit())
        val target = checkNotNull(model.state.value.transformTarget())
        model.finishMove(target, ImagesRect(target.rect.x, target.rect.y, target.rect.w * 2, target.rect.h * 2), 0.0, model.state.value.identity); flush()
        val pending = checkNotNull(model.state.value.pending)
        val before = model.state.value.identity; val stepsBefore = steps()
        wide()
        assertFalse("zoom kept on wide", zoomIsFit())
        assertEquals(pending, model.state.value.pending)
        compact()
        assertFalse("zoom kept back on the phone", zoomIsFit())
        assertEquals(pending, model.state.value.pending)
        assertEquals(before, model.state.value.identity); assertEquals(stepsBefore, steps())
    }

    /** Whether the zoom is at Fit (it lives on the model, so a layout switch keeps it). */
    private fun zoomIsFit(): Boolean = model.canvasZoom == 1f

    @Test fun wideShowsRailColorPairTabsAndLayers() {
        open("Wide")
        repeat(2) { model.run("layer.new.layer"); model.submit {}.get() }
        wide()
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
        // Photoshop's Layers: Blend and Opacity on one line, at least three rows in view, then the icon toolbar.
        rule.onNodeWithTag("images.panel.layers.blend").assertIsDisplayed()
        rule.onNodeWithTag("images.panel.layers.opacity").assertIsDisplayed()
        model.layerRows().take(3).forEach { rule.onNodeWithTag("images.layers.row.${it.id}").assertIsDisplayed() }
        listOf("dup", "mask", "group", "delete", "add").forEach { rule.onNodeWithTag("images.layers.$it").assertIsDisplayed() }
        shot("images-wide-layers")
        rule.onNodeWithTag("images.panel.layers").assertExists()
        rule.onNodeWithTag("images.tool.erase").assertExists()
        rule.onNodeWithTag("images.canvas.tool.zoom").assertExists()
        rule.onNodeWithTag("images.tool.paint").performClick(); flush()
        shot("images-wide-properties")
        // The menu has no History item: it is a tab.
        rule.onNodeWithTag("images.editor.title").performClick(); flush()
        rule.onNodeWithTag("images.project.name").assertExists()
        rule.onNodeWithTag("images.menu.history").assertDoesNotExist()
        androidx.test.espresso.Espresso.pressBack(); flush()
        rule.onNodeWithTag("images.project.name").assertDoesNotExist()
        rule.onNodeWithTag("images.panel.tab.history").performClick(); flush()
        rule.onNodeWithTag("images.panel.tab.history").assertIsSelected()
        rule.onNodeWithTag("images.panel.history").assertExists()
        shot("images-wide-history")
        rule.onNodeWithTag("images.panel.layers").assertExists()
        rule.onNodeWithTag("images.panel.tab.properties").performClick(); flush()
        // The colour pair: swap, then a chip opens the sheet.
        model.brushColor = "#af451f"; model.secondaryColor = "#ffffff"; flush()
        rule.onNodeWithTag("images.colors.swap").performClick(); flush()
        assertEquals("#ffffff", model.brushColor); assertEquals("#af451f", model.secondaryColor)
        rule.onNodeWithTag("images.colors.bg").performClick(); flush()
        rule.onNodeWithTag("images.colors.picker").assertExists()
        shot("images-wide-colors")
        // The sheet's own swatch (Brush's panel, open behind it, has the same row).
        rule.onNode(hasTestTag("images.color.black") and hasAnyAncestor(hasTestTag("images.colors.picker"))).performClick(); flush()
        assertEquals("#000000", model.secondaryColor)
        rule.onNodeWithTag("images.colors.picker.done").performClick(); flush()
        // The phone again: History is back in the menu.
        compact()
        rule.onNodeWithTag("images.editor.title").performClick(); flush()
        rule.onNodeWithTag("images.menu.history").assertExists()
    }

    /**
     * Properties with no tool open (iOS twin: testWidePropertiesWithNoToolShowsAddAndImage): the Add tiles and the Image
     * group; Size and Layers are read-only rows, Image Size… opens the image size form, the Text tile enters the Text tool.
     */
    @Test fun widePropertiesWithNoToolShowsAddAndImage() {
        open("Pane")
        wide()
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
        rule.onNodeWithTag("images.inspector.none").assertExists()
        listOf("photos", "files", "layer", "text").forEach { rule.onNodeWithTag("images.properties.add.$it").performScrollTo().assertIsDisplayed() }
        rule.onNodeWithTag("images.image.size").performScrollTo().assertTextContains("64 × 64 px", substring = true)
        rule.onNodeWithTag("images.image.layers").assertTextContains("2", substring = true)
        listOf("images.image.size", "images.image.layers").forEach { rule.onNodeWithTag(it).assert(SemanticsMatcher.keyNotDefined(SemanticsActions.OnClick)) }
        shot("t8-wide-pane")
        rule.onNodeWithTag("images.image.resize").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.imageSize.width").assertTextContains("64")
        rule.onNodeWithTag("images.imageSize.width").performTextReplacement("32"); flush()
        rule.onNodeWithTag("images.imageSize.apply").performClick(); flush()
        assertEquals(32, model.state.value.preview?.width)
        // Layer adds one: the count follows.
        rule.onNodeWithTag("images.properties.add.layer").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.image.layers").performScrollTo().assertTextContains("3", substring = true)
        rule.onNodeWithTag("images.properties.add.text").performScrollTo().performClick(); flush()
        assertEquals(ImagesTools.Inspector.TEXT, model.state.value.inspector)
        rule.onNodeWithTag("images.inspector.none").assertDoesNotExist()
        // The phone shows nothing new with no tool open.
        model.inspector(ImagesTools.Inspector.NONE); compact()
        rule.onNodeWithTag("images.inspector.none").assertDoesNotExist()
    }

    /** A screenshot for review, taken through the shell (it outlives the test app's uninstall). */
    private fun shot(name: String) {
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("screencap -p /data/local/tmp/$name.png").close()
        Thread.sleep(1500)
    }

    @Test fun aCommandsSettingsArePropertiesAndKeepWhatIsTypedAcrossLayouts() {
        open("Settings"); compact()
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }; flush()
        rule.onNodeWithTag("images.tool.effects").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.command.filter.blur.gaussianBlur").performScrollTo().performClick(); flush()
        rule.runOnUiThread { checkNotNull(model.commandSettings)["radius"] = "4" }; flush()
        wide()
        assertEquals("4", model.commandSettings?.get("radius"))
        rule.onNodeWithTag("studio.panel.apply").assertIsDisplayed()
        rule.onNodeWithTag("images.panel.preview").assertIsDisplayed()
        rule.onNodeWithTag("images.panel.layers").assertIsDisplayed()
        back()
        assertNull("Back cancels them", model.commandSettings)
        assertEquals("and stays in the image", "Settings", model.state.value.project?.title)
    }

    @Test fun anAdjustmentLayersOwnSettingsChangeThatLayer() {
        open("Levels")
        model.run("layer.newAdjustmentLayer.levels", JSONObject().put("inBlack", 10)); flush()
        assertNull(model.state.value.error)
        wide()
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }; flush()
        val before = steps()
        rule.onNodeWithTag("images.layer.adjustment").performScrollTo().performClick(); flush()
        val settings = checkNotNull(model.commandSettings)
        assertEquals("levels", settings.tone)
        assertFalse("as they opened", settings.changed)
        rule.runOnUiThread { settings.setTone("inBlack", 40.0) }; flush()
        rule.onNodeWithTag("studio.panel.apply").performClick()
        rule.waitUntil(5_000) { model.commandSettings == null && !model.state.value.busy }
        assertNull(model.state.value.error)
        assertEquals(before + 1, steps())
        assertEquals(40.0, checkNotNull(model.state.value.activeLayer()?.optJSONObject("adjustmentParams")).getDouble("inBlack"), 0.0)
    }
}
