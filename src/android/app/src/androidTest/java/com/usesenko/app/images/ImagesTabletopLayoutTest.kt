package com.usesenko.app.images

import android.app.Application
import android.view.View
import androidx.compose.ui.focus.FocusManager
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.getBoundsInRoot
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.longClick
import androidx.compose.ui.unit.dp
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONObject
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
 * Tabletop on a half-open fold (iOS twin: testTabletopPutsCanvasAboveCrease). The debug seam puts the crease across this
 * phone's middle (a real fold gives it from FoldingFeature), so the same editor lays out with the title and canvas above
 * the crease and the panel and tool strip below it; a layer rename there survives a transient blur and commits once.
 */
class ImagesTabletopLayoutTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-tabletop-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)
    private lateinit var focus: FocusManager
    private lateinit var view: View

    @After fun tearDown() {
        ImagesEditorLayout.debugTabletopAnyWindow = false
        ImagesEditorLayout.wideMinWidthOverride = null
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun flush() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun steps() = model.state.value.document?.optJSONArray("history")?.length() ?: 0
    private fun bounds(tag: String): Rect = rule.onNodeWithTag(tag).getBoundsInRoot().let { Rect(it.left.value, it.top.value, it.right.value, it.bottom.value) }
    private fun open(title: String): Long {
        model.submit {}.get(); model.create(title, 64, 64, "white"); model.submit {}.get()
        model.run("layer.new.layer"); model.submit {}.get()
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); model.submit {}.get()
        assertNull(model.state.value.error)
        return checkNotNull(model.state.value.document).getLong("activeLayer")
    }
    private fun show() {
        // Edge to edge, as ImagesActivity is: the editor sees the keyboard's insets (and pads for them) itself.
        // (This host window may still pan for the keyboard; ImagesActivity, adjustResize from its manifest, does not.
        // Bounds here are the editor's own layout, which is what the assertions check.)
        rule.runOnUiThread { rule.activity.enableEdgeToEdge() }
        rule.setContent {
            focus = LocalFocusManager.current; view = LocalView.current
            SenkoTheme { ImagesScreen(model, emptyList()) {} }
        }
        flush()
    }
    /** The debug crease: the editor area's middle (dp, root coordinates). */
    private fun crease(): Float { val area = bounds("images.editor.area"); return area.top + area.height / 2 }
    private fun waitForKeyboard(up: Boolean) {
        val until = System.currentTimeMillis() + 5_000
        while (keyboardUp() != up && System.currentTimeMillis() < until) { Thread.sleep(100); rule.waitForIdle() }
        Thread.sleep(500); flush()
    }
    private fun keyboardUp() = ViewCompat.getRootWindowInsets(view)?.isVisible(WindowInsetsCompat.Type.ime()) == true

    @Test fun tabletopPutsCanvasAboveCrease() {
        open("Tabletop")
        ImagesEditorLayout.debugTabletopAnyWindow = true
        show()
        val crease = crease()
        // The upright half: title and canvas (with its floating toolbar) above the crease; the flat half: the strip.
        val canvas = bounds("images.canvas")
        assertTrue("the canvas ends at the crease (${canvas.bottom} > $crease)", canvas.bottom <= crease + 1)
        assertTrue("the canvas keeps room (${canvas.height})", canvas.height >= 120)
        assertTrue("the title is above the crease", bounds("images.editor.title").bottom <= crease + 1)
        assertTrue("the bar under the canvas is above the crease", bounds("images.canvas.tool.zoom").bottom <= crease + 1)
        assertTrue("+ Add is above the crease", bounds("images.bar.add").bottom <= crease + 1)
        assertEquals("the flat half starts at the crease", crease, bounds("images.tabletop.flat").top, 1.5f)
        assertTrue("the tool strip is below the crease", bounds("images.tools.strip").top >= crease - 1)
        // No tool: the flat half holds Properties' no-tool pane (Add and Image) between the crease and the strip.
        assertTrue("the pane is below the crease", bounds("images.inspector.none").top >= crease - 1)
        val photos = bounds("images.properties.add.photos")
        assertTrue("Photos is on the flat half, above the strip", photos.top >= crease - 1 && photos.bottom <= bounds("images.tools.strip").top + 1)
        rule.onNodeWithTag("images.properties.add.text").performScrollTo().assertExists()
        shot("images-tabletop-no-tool")
        // ⋯ keeps History (not wide).
        rule.onNodeWithTag("images.editor.more").performClick(); flush()
        rule.onNodeWithTag("images.menu.history").assertExists()
        rule.onNodeWithTag("images.menu.history").performClick(); flush()
        rule.onNodeWithTag("images.history.sheet").assertExists()
        rule.onNodeWithTag("images.history.done").performClick(); flush()
        rule.onNodeWithTag("images.history.sheet").assertDoesNotExist()

        // Brush: its panel fills the flat half above the strip, in place of the pane; closing it brings the pane back.
        rule.onNodeWithTag("images.tool.paint").performClick(); flush()
        rule.onNodeWithTag("images.inspector.none").assertDoesNotExist()
        assertTrue("the Brush panel is below the crease", bounds("images.inspector").top >= crease - 1)
        assertTrue("the canvas still ends at the crease", bounds("images.canvas").bottom <= crease + 1)
        shot("images-tabletop-brush")
        model.inspector(ImagesTools.Inspector.NONE); flush()
        rule.onNodeWithTag("images.inspector.none").assertExists()
        rule.onNodeWithTag("images.tool.paint").performClick(); flush()
        // Move: its bar below the crease.
        rule.onNodeWithTag("images.tool.move").performScrollTo().performClick(); flush()
        assertTrue("the Move bar is below the crease", bounds("images.move.actions").top >= crease - 1)
        shot("images-tabletop-move")

        // Tabletop → compact → tabletop keeps the tool, the zoom and Move's pending transform; nothing commits. Zoom in is in
        // the percentage's long-press menu.
        rule.onNodeWithTag("images.canvas.tool.zoom").performTouchInput { longClick() }; flush()
        rule.onNodeWithTag("images.zoom.in").performClick(); flush()
        val target = checkNotNull(model.state.value.transformTarget())
        model.finishMove(target, ImagesRect(target.rect.x, target.rect.y, target.rect.w * 2, target.rect.h * 2), 0.0, model.state.value.identity); flush()
        val pending = checkNotNull(model.state.value.pending)
        val before = model.state.value.identity; val history = steps()
        assertFalse("zoomed in", zoomIsFit())
        ImagesEditorLayout.debugTabletopAnyWindow = false; flush()
        rule.onNodeWithTag("images.tabletop.flat").assertDoesNotExist()
        assertFalse("zoom kept on the phone layout", zoomIsFit()); assertEquals(pending, model.state.value.pending)
        ImagesEditorLayout.debugTabletopAnyWindow = true; flush()
        rule.onNodeWithTag("images.tabletop.flat").assertExists()
        assertFalse("zoom kept back on tabletop", zoomIsFit()); assertEquals(pending, model.state.value.pending)
        assertEquals(ImagesTools.Inspector.MOVE, model.state.value.inspector)
        assertEquals(before, model.state.value.identity); assertEquals(history, steps())
        // Tabletop beats wide (a fold half-open on its side): with the width rule lowered, still tabletop.
        ImagesEditorLayout.wideMinWidthOverride = 300f; flush()
        rule.onNodeWithTag("images.tabletop.flat").assertExists()
        rule.onNodeWithTag("images.tools").assertDoesNotExist()
    }

    @Test fun tabletopRenameSurvivesABlurAndCommitsOnce() {
        val layer = open("Rename")
        ImagesEditorLayout.debugTabletopAnyWindow = true
        show()
        val crease = crease()
        rule.onNodeWithTag("images.tool.layers").performScrollTo().performClick(); flush()
        assertTrue("Layers opens below the crease", bounds("images.inspector").top >= crease - 1)
        rule.onNodeWithTag("images.layers.row.$layer").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.layers.rename").performTextReplacement("Sky"); flush()
        val history = steps(); val identity = model.state.value.identity
        if (keyboardUp()) waitForKeyboard(true)
        val field = bounds("images.layers.rename")
        if (keyboardUp()) {
            // The soft keyboard is up: the strip steps aside and the field stays on screen above the keyboard.
            val ime = ViewCompat.getRootWindowInsets(view)!!.getInsets(WindowInsetsCompat.Type.ime()).bottom / view.resources.displayMetrics.density
            val screen = view.rootView.height / view.resources.displayMetrics.density
            assertTrue("the field stays above the keyboard (${field.bottom} > ${screen - ime})", field.bottom <= screen - ime + 1)
            rule.onNodeWithTag("images.tools.strip").assertDoesNotExist()
            // The window resizes rather than pans: the bar and the canvas stay on screen above the panel.
            assertTrue("the bar stays on screen", bounds("images.editor.done").top >= bounds("images.editor.area").top - 1)
            assertTrue("the canvas keeps some room", bounds("images.canvas").height > 40)
            shot("images-tabletop-rename-keyboard")
        } else {
            assertTrue("the field is on the flat half", field.top >= crease - 1)
            shot("images-tabletop-rename")
        }

        // A transient blur (focus moves away) does not end the rename while the panel owns it.
        rule.runOnIdle { focus.clearFocus(force = true) }
        flush(); Thread.sleep(300); flush()
        rule.onNodeWithTag("images.layers.rename").assertTextContains("Sky")
        assertEquals(ImagesRenameDraft(layer, "Sky"), model.layerRename.current)
        assertEquals(identity, model.state.value.identity); assertEquals(history, steps())
        assertTrue("the editor still counts as typing", model.textEditing)

        // A canvas touch commits it: one step.
        rule.onNodeWithTag("images.canvas").performTouchInput { down(center); up() }; flush()
        rule.onNodeWithTag("images.layers.rename").assertDoesNotExist()
        assertEquals(history + 1, steps())
        assertEquals("Sky", model.layerRows().first { it.id == layer }.name)
        assertFalse(model.textEditing)
        // The keyboard goes away with the field: the split comes back, the strip below the crease.
        waitForKeyboard(false)
        assertTrue("the strip is back below the crease", bounds("images.tools.strip").top >= crease - 1)

        // Another tool commits a rename too (one step). Layers is still open.
        rule.onNodeWithTag("images.layers.row.$layer").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.layers.rename").performTextReplacement("Sea"); flush()
        // The keyboard put away (the field blurs, the rename stays open): the strip comes back, and another tool ends it.
        rule.runOnIdle { focus.clearFocus(force = true) }
        waitForKeyboard(false)
        rule.onNodeWithTag("images.layers.rename").assertTextContains("Sea")
        rule.onNodeWithTag("images.tool.paint").performScrollTo().performClick(); flush()
        assertEquals(history + 2, steps())
        assertEquals("Sea", model.layerRows().first { it.id == layer }.name)
        assertNull(model.layerRename.current)
    }

    /** Whether the zoom is at Fit (it lives on the model, so a layout switch keeps it). */
    private fun zoomIsFit(): Boolean = model.canvasZoom == 1f

    /** A screenshot for review, taken through the shell (it outlives the test app's uninstall). */
    private fun shot(name: String) {
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("screencap -p /data/local/tmp/$name.png").close()
        Thread.sleep(1500)
    }
}
