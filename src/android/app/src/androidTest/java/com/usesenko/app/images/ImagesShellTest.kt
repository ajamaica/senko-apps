package com.usesenko.app.images

import android.app.Application
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.R
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/** Photos on the studio shell: the Project menu's commands and the tool panels, on the real engine. iOS twin: ImagesShellTests. */
class ImagesShellTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-shell-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    private fun flush() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun exists(tag: String) = rule.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()
    private fun openMenu() { rule.onNodeWithTag("images.editor.title").performClick(); flush() }

    @Before fun open() {
        ImagesEditorLayout.wideMinWidthOverride = 100_000f
        model.submit {}.get(); model.create("Trip", 64, 64, "white"); model.submit {}.get()
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
    }

    @After fun tearDown() {
        ImagesEditorLayout.wideMinWidthOverride = null
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    @Test fun theMenuRenamesTheImage() {
        openMenu()
        rule.onNodeWithTag("images.project.name").performTextReplacement("Harbor")
        rule.onNodeWithTag("images.project.name").performImeAction()
        rule.waitUntil(5_000) { model.state.value.project?.title == "Harbor" }
        assertNull(model.state.value.error)
    }

    @Test fun copyStaysInTheOriginal() {
        openMenu()
        val original = model.state.value.project?.id
        rule.onNodeWithTag("images.project.copy").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithText("Trip copy", substring = true).fetchSemanticsNodes().isNotEmpty() || model.state.value.error != null }
        assertNull(model.state.value.error)
        assertEquals(original, model.state.value.project?.id)
        model.library(); flush()
        assertTrue(model.state.value.projects.any { it.title == "Trip copy" })
    }

    @Test fun exportAsksWhetherToShareOrSave() {
        openMenu()
        rule.onNodeWithTag("images.project.export").performClick(); flush()
        listOf("png", "jpg", "webp", "tiff", "psd").forEach { assertTrue(it, exists("images.export.$it")) }
        rule.onNodeWithTag("images.export.psd").performClick(); flush()
        rule.onNodeWithTag("images.export.save").assertIsDisplayed()
        rule.onNodeWithTag("images.export.share").assertIsDisplayed()
        assertTrue("the menu is away", !exists("images.project.name"))
    }

    @Test fun rotateAndDeleteAreInTheMenu() {
        model.resize(64, 32, checkNotNull(model.state.value.identity)); flush()
        openMenu()
        rule.onNodeWithTag("images.menu.rotate90").performScrollTo().performClick()
        rule.waitUntil(5_000) { model.state.value.preview?.height == 64 && !model.state.value.busy }
        assertEquals(32, model.state.value.preview?.width)
        openMenu()
        rule.onNodeWithTag("images.project.delete").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.delete.confirm").performClick(); flush(); flush()
        assertNull(model.state.value.project)
    }

    @Test fun aToolsPanelIsTitledAndItsCloseLeavesTheTool() {
        rule.onNodeWithTag("images.undo").assertIsNotEnabled()
        for (id in listOf("selection", "text", "adjustments")) {
            rule.onNodeWithTag("images.tool.$id").performScrollTo().performClick(); flush()
            rule.onNodeWithTag("images.inspector.$id").assertIsDisplayed()
            rule.onNodeWithTag("studio.panel.close").performClick(); flush()
            assertEquals(ImagesTools.Inspector.NONE, model.state.value.inspector)
        }
        // Move and Crop keep the canvas: a bar, no panel.
        rule.onNodeWithTag("images.tool.move").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.move.bar").assertIsDisplayed()
        assertTrue(!exists("images.inspector.move"))
    }

    private val blur = "filter.blur.gaussianBlur"
    private fun openBlur() {
        rule.onNodeWithTag("images.tool.effects").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.command.$blur").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.inspector.settings").assertIsDisplayed()
    }
    private fun change() { rule.runOnUiThread { checkNotNull(model.commandSettings)["radius"] = "4" }; flush() }

    @Test fun anEffectsSettingsAreInThePanelAndCancelGoesBackToItsRow() {
        openBlur()
        // Undo and Redo would leave them behind, even as they opened; another tool only once they hold a change.
        rule.onNodeWithTag("images.undo").assertIsNotEnabled()
        rule.onNodeWithTag("images.tool.text").performScrollTo().assertIsEnabled()
        change()
        rule.onNodeWithTag("images.tool.text").assertIsNotEnabled()
        rule.onNodeWithTag("images.bar.add").assertIsNotEnabled()
        rule.waitUntil(5_000) { model.staged.image.value != null }
        rule.onNodeWithTag("studio.panel.cancel").performClick(); flush()
        assertNull(model.commandSettings)
        rule.waitUntil(5_000) { model.staged.image.value == null }
        rule.onNodeWithTag("images.command.$blur").assertIsDisplayed()
        assertEquals("nothing ran", 0, model.state.value.undo)
    }

    @Test fun applyRunsTheEffectAsOneStep() {
        openBlur(); change()
        rule.onNodeWithTag("studio.panel.apply").performClick()
        rule.waitUntil(5_000) { model.commandSettings == null && !model.state.value.busy }
        assertNull(model.state.value.error)
        assertEquals(1, model.state.value.undo)
        rule.onNodeWithTag("images.inspector.effects").assertIsDisplayed()
        rule.onNodeWithTag("images.undo").assertIsEnabled()
    }

    @Test fun whatApplyCantReadIsSaidInThePanel() {
        openBlur()
        rule.runOnUiThread { checkNotNull(model.commandSettings)["radius"] = "wide" }; flush()
        rule.onNodeWithTag("studio.panel.apply").performClick(); flush()
        rule.onNodeWithText(checkNotNull(model.commandSettings?.validation)).assertIsDisplayed()
        assertEquals(0, model.state.value.undo)
        // Back cancels them and stays in the editor.
        rule.runOnUiThread { rule.activity.onBackPressedDispatcher.onBackPressed() }; flush()
        assertNull(model.commandSettings)
        assertEquals(ImagesTools.Inspector.EFFECTS, model.state.value.inspector)
    }

    @Test fun anImageChangedUnderThemCantBeAppliedTo() {
        openBlur()
        model.run("layer.duplicate"); flush()
        rule.onNodeWithText(rule.activity.getString(R.string.images_settings_stale)).assertExists()
        rule.onNodeWithTag("studio.panel.apply").assertIsNotEnabled()
    }
}
