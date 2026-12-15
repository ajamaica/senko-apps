package com.usesenko.app.images

import android.app.Application
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.doubleClick
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.longClick
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.hasTestTag
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.images.ui.ImagesScreen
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

/**
 * The blank image's Add slot on the real engine (iOS twins: testBlankSlotTakesOnlyATap, the slot checks of Task 2): shown on a
 * new image only, a single tap with no canvas tool opens the Add menu, a double tap on it fits, and with Brush open a stroke
 * that starts on it draws (and the slot goes with the first edit).
 */
class ImagesCanvasSlotTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-slot-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() { model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively() }

    private fun flush() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun steps() = model.state.value.document?.optJSONArray("history")?.length() ?: 0
    private fun blank(title: String) {
        model.submit {}.get(); model.create(title, 640, 480, "white"); model.submit {}.get()
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
    }
    private fun menuShown() = rule.onAllNodes(hasTestTag("images.addImage")).fetchSemanticsNodes().isNotEmpty()

    @Test fun aNewImageIsBlankAndASingleTapOpensTheAddMenu() {
        blank("Slot")
        assertTrue("a new image is blank", model.state.value.blank)
        rule.onNodeWithTag("images.canvas.addSlot").assertExists()
        rule.onNodeWithTag("images.canvas.addSlot").performClick()
        rule.waitUntil(5_000) { menuShown() }
        // The menu is the Layers panel's: Empty layer adds one, and the slot goes.
        rule.onNodeWithTag("images.layers.add.layer").performClick(); flush()
        assertFalse(model.state.value.blank)
        rule.onNodeWithTag("images.canvas.addSlot").assertDoesNotExist()
    }

    @Test fun aDoubleTapOnTheSlotFitsAndOpensNothing() {
        blank("Double")
        // Zoom in from the percentage's long-press menu (the bar under the canvas).
        rule.onNodeWithTag("images.canvas.tool.zoom").performTouchInput { longClick() }; flush()
        rule.onNodeWithTag("images.zoom.in").performClick(); flush()
        assertTrue(model.canvasZoom > 1f)
        rule.onNodeWithTag("images.canvas.addSlot").performTouchInput { doubleClick(center) }
        rule.mainClock.advanceTimeBy(1_000); flush()
        assertEquals(1f, model.canvasZoom)
        assertFalse("no menu after a double tap", menuShown())
    }

    @Test fun talkBackOpensTheMenuEvenWithACanvasToolOpen() {
        blank("Speak")
        model.inspector(ImagesTools.Inspector.PAINT); flush()
        rule.onNodeWithTag("images.canvas.addSlot").performSemanticsAction(SemanticsActions.OnClick)
        rule.waitUntil(5_000) { menuShown() }
    }

    @Test fun aBrushStrokeStartingOnTheSlotDraws() {
        blank("Stroke")
        model.inspector(ImagesTools.Inspector.PAINT); flush()
        val before = steps()
        rule.onNodeWithTag("images.canvas.addSlot").performTouchInput { swipe(center, centerRight, 300) }
        rule.waitUntil(5_000) { model.submit {}.get(); steps() > before }
        flush()
        assertFalse("the first edit ends the blank state", model.state.value.blank)
        assertFalse("a stroke opens no menu", menuShown())
        rule.onNodeWithTag("images.canvas.addSlot").assertDoesNotExist()
    }

    @Test fun aPictureIsNotBlank() {
        model.submit {}.get(); model.create("Picture", 64, 64, "white"); model.submit {}.get()
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); model.submit {}.get()
        assertFalse("History is not empty", model.state.value.blank)
    }
}
