package com.usesenko.app.images

import android.app.Application
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesHistorySheet
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/** The phone's History sheet over the real engine (iOS twin: ImagesUITests.testHistorySheetJumpsBack). */
class ImagesHistoryPanelTest {
    @get:Rule val rule = createComposeRule()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-history-ui-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() { model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively() }

    private fun flush() { model.submit {}.get(); rule.waitForIdle() }

    @Test fun sheetListsStepsAndATapJumpsBack() {
        model.submit {}.get(); model.create("History UI", 64, 64, "white"); flush()
        model.run("layer.new.layer"); flush()
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); flush()
        val live = checkNotNull(model.state.value.identity)
        model.submit { model.editForAgent(live.project, live.revision, """[{"id":"image.adjustments.invert","params":{}},{"id":"image.adjustments.desaturate","params":{}}]""", model.versionForAgent(live.project)) }.get()
        rule.setContent { SenkoTheme { val state by model.state.collectAsState(); ImagesHistorySheet(state, model) {} } }
        rule.waitForIdle()
        val steps = model.state.value.document!!.getJSONArray("history").length()
        // The current row is selected, not a button; earlier rows are.
        rule.onNodeWithTag("images.history.row.${steps - 1}").assertIsSelected().assertHasNoClickAction()
        rule.onNodeWithTag("images.history.row.1").assertHasClickAction()
        shot("history-sheet-current")
        rule.onNodeWithTag("images.history.row.1").performClick()
        flush(); rule.waitForIdle()
        val doc = model.state.value.document!!
        assertEquals(2, doc.getJSONArray("history").length())
        assertEquals(steps - 2, doc.getJSONArray("redoHistory").length())
        rule.onNodeWithTag("images.history.row.1").assertIsSelected().assertHasNoClickAction()
        // A redo row jumps forward.
        rule.onNodeWithTag("images.history.row.${steps - 1}").assertHasClickAction()
        shot("history-sheet-after-jump")
        rule.onNodeWithTag("images.history.row.${steps - 1}").performClick()
        flush(); rule.waitForIdle()
        assertEquals(steps, model.state.value.document!!.getJSONArray("history").length())
    }

    /** A screenshot for review, taken through the shell (it outlives the test app's uninstall). */
    private fun shot(name: String) {
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("screencap -p /data/local/tmp/$name.png").close()
        Thread.sleep(1500)
    }
}
