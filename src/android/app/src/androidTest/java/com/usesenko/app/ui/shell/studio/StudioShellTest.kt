package com.usesenko.app.ui.shell.studio

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.components.SenkoStageBar
import com.usesenko.app.ui.components.SenkoToolStripItem
import com.usesenko.app.ui.shell.ShellCommands
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellIds
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.rememberShellMenuState
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The studio shell's zones on screen, form by form (docs/design/senko-style.md, "Studio app shell"). iOS twin: StudioShellTests. */
@RunWith(AndroidJUnit4::class)
class StudioShellTest {
    @get:Rule val rule = createComposeRule()

    private var form by mutableStateOf<StudioForm>(StudioForm.Compact)
    private var panel by mutableStateOf<StudioPanel?>(null)
    private var keyboardUp by mutableStateOf(false)
    private var covered by mutableStateOf(false)
    private lateinit var dispatcher: androidx.activity.OnBackPressedDispatcher
    private var chosen by mutableStateOf<String?>(null)

    private fun tool(id: String) = SenkoToolStripItem("tool.$id", id, Icons.Outlined.Add, selected = chosen == id) { chosen = id }

    private fun show(width: Dp, height: Dp, sizes: StudioSizes = StudioSizes()) = rule.setContent {
        dispatcher = checkNotNull(androidx.activity.compose.LocalOnBackPressedDispatcherOwner.current).onBackPressedDispatcher
        SenkoTheme(darkTheme = false) {
            Box(Modifier.requiredSize(width, height).testTag("shell")) {
                StudioShell(
                    form, ShellDocument(SenkoEditorApp.Photos, "Trip", "Saved"), ShellCommands({}, {}, {}, canUndo = true, canRedo = true, ask = {}),
                    ShellMenu(delete = {}), rememberShellMenuState(), ShellIds.under("test"),
                    StudioTools(listOf("a", "b", "c").map(::tool), "Tools", "tools", covered = covered),
                    panel = panel, sizes = sizes, keyboardUp = keyboardUp, insets = PaddingValues(),
                    stageBar = { SenkoStageBar(Modifier.testTag("stageBar")) { Text("0:04") } },
                    workspace = { Box(Modifier.fillMaxWidth().height(80.dp).testTag("workspace")) },
                    contextBar = { SenkoStageBar(Modifier.testTag("contextBar")) { Text("Clip") } },
                    inspector = { Box(Modifier.fillMaxSize().testTag("inspector")) },
                ) {
                    var count by remember { mutableIntStateOf(0) }
                    Box(Modifier.fillMaxSize().testTag("stage"))
                    Text("$count", Modifier.testTag("count.$count"))
                    CountButton { count++ }
                }
            }
        }
    }

    /** A control of the stage's own, whose count is the stage's state. */
    @androidx.compose.runtime.Composable
    private fun CountButton(onClick: () -> Unit) =
        com.usesenko.app.ui.components.SenkoIconButton(Icons.Outlined.Add, "More", onClick, modifier = Modifier.testTag("count.more"))

    /** Where [tag] is in the shell (which may be wider than the screen). */
    private fun bounds(tag: String): DpRect {
        val shell = rule.onNodeWithTag("shell").getUnclippedBoundsInRoot()
        return rule.onNodeWithTag(tag).getUnclippedBoundsInRoot().let { DpRect(it.left - shell.left, it.top - shell.top, it.right - shell.left, it.bottom - shell.top) }
    }
    private fun height(tag: String) = bounds(tag).let { it.bottom - it.top }.value
    private fun exists(tag: String) = rule.onAllNodes(androidx.compose.ui.test.hasTestTag(tag)).fetchSemanticsNodes().isNotEmpty()

    private fun options(room: StudioPanelRoom, tall: Dp = 120.dp, command: StudioPanelApply? = null, title: String = "Adjust") =
        StudioPanel("panel", title, room, close = { panel = null }, command = command) { Box(Modifier.fillMaxWidth().height(tall).testTag("options")) }

    @Test fun onAPhoneTheZonesStackDownToTheStrip() {
        show(360.dp, 700.dp)
        val order = listOf("test.close", "stage", "stageBar", "workspace", "contextBar", "tools").map(::bounds)
        order.zipWithNext().forEach { (upper, lower) -> assertTrue("$upper over $lower", upper.bottom.value <= lower.top.value + 1f) }
        assertEquals("the strip ends at the window's foot", bounds("shell").bottom.value, order.last().bottom.value, 1f)
        assertEquals("the workspace is as tall as its content", 80f, height("workspace"), 1f)
        rule.onNodeWithTag("tool.b").performClick()
        rule.onNodeWithTag("tool.b").assertIsSelected()
    }

    @Test fun aPanelTakesItsHeightFromTheStage() {
        show(360.dp, 700.dp)
        val stage = height("stage")
        panel = options(StudioPanelRoom.FromStage(280f))
        rule.waitForIdle()
        assertEquals("only the stage gives", stage - height("panel"), height("stage"), 1f)
        assertEquals(80f, height("workspace"), 1f)
        assertEquals("the panel rests on the strip", bounds("tools").top.value, bounds("panel").bottom.value, 1f)
        // Longer options scroll: the panel stops at its limit.
        panel = options(StudioPanelRoom.FromStage(200f), tall = 900.dp)
        rule.waitForIdle()
        assertEquals(200f, height("panel"), 1f)
        rule.onNodeWithTag("studio.panel.close").performClick()
        rule.waitForIdle()
        assertEquals(stage, height("stage"), 1f)
    }

    @Test fun aPanelInTheWorkspacesPlaceLeavesTheStageAlone() {
        show(360.dp, 700.dp)
        val stage = bounds("stage")
        val foot = bounds("tools").top
        panel = options(StudioPanelRoom.ReplacesWorkspace, tall = 40.dp)
        rule.waitForIdle()
        assertEquals(stage, bounds("stage"))
        assertTrue("the workspace and the context bar are away", !rule.onNodeWithTag("workspace").isPlaced() && !rule.onNodeWithTag("contextBar").isPlaced())
        assertEquals(foot.value, bounds("panel").bottom.value, 1f)
    }

    private fun androidx.compose.ui.test.SemanticsNodeInteraction.isPlaced() = runCatching { fetchSemanticsNode().layoutInfo.isPlaced }.getOrDefault(false)

    @Test fun theStripLeavesForTheKeyboardButNotUnderASheetOfTheApps() {
        show(360.dp, 700.dp)
        val stage = bounds("stage")
        keyboardUp = true
        rule.waitForIdle()
        assertTrue("the strip leaves while typing", !exists("tools"))
        covered = true
        rule.waitForIdle()
        assertTrue("covered, it is out of TalkBack's reach", !exists("tool.a"))
        assertEquals("and keeps its room", stage, bounds("stage"))
    }

    @Test fun backClosesAPanelUnlessASheetOfTheAppsIsOverIt() {
        show(360.dp, 700.dp)
        panel = options(StudioPanelRoom.FromStage(280f))
        covered = true
        rule.waitForIdle()
        // Nothing of the shell's takes it here (the app's sheet would).
        assertTrue("the panel leaves Back alone", !back())
        assertTrue(exists("panel"))
        covered = false
        rule.waitForIdle()
        assertTrue(back())
        rule.waitForIdle()
        assertTrue(!exists("panel"))
    }

    /** Sends Back to the shell; false when nothing in it wants it. */
    private fun back(): Boolean = rule.runOnIdle { dispatcher.hasEnabledCallbacks().also { if (it) dispatcher.onBackPressed() } }

    @Test fun onWideTheToolsAreAColumnAndThePanelIsTheInspectors() {
        form = StudioForm.Wide
        show(1000.dp, 640.dp)
        assertEquals(60f, bounds("tools").let { it.right - it.left }.value, 1f)
        val inspector = bounds("inspector")
        assertEquals(320f, (inspector.right - inspector.left).value, 1f)
        assertEquals(bounds("shell").right.value, inspector.right.value, 1f)
        assertEquals("the stage starts at the column", bounds("tools").right.value, bounds("stage").left.value, 1f)
        assertEquals("and ends at the inspector", inspector.left.value, bounds("stage").right.value, 1f)
        panel = options(StudioPanelRoom.FromStage(280f))
        rule.waitForIdle()
        assertTrue("the app's inspector has the options", !exists("panel"))
    }

    @Test fun onItsSideTheStageIsBesideTheWorkspaceAndTheRail() {
        form = StudioForm.Landscape
        show(800.dp, 360.dp)
        assertTrue(bounds("stage").right.value <= bounds("workspace").left.value + 1f)
        assertTrue(bounds("workspace").right.value <= bounds("tools").left.value + 1f)
        assertEquals(80f, bounds("tools").let { it.right - it.left }.value, 1f)
    }

    @Test fun halfOpenTheStageKeepsToTheUprightHalf() {
        form = StudioForm.Tabletop(upper = 300f, flatTop = 320f)
        show(700.dp, 760.dp)
        assertEquals("the stage ends at the fold, measured from the shell's top", 300f, bounds("stage").bottom.value, 1f)
        assertEquals("the rest starts on the flat half", 320f, bounds("stageBar").top.value, 1f)
        val stage = bounds("stage")
        panel = options(StudioPanelRoom.FromStage(280f))
        rule.waitForIdle()
        assertEquals("a panel has the flat half", stage, bounds("stage"))
    }

    @Test fun theStageKeepsItsStateWhenTheWindowFoldsOpen() {
        show(700.dp, 700.dp)
        repeat(2) { rule.onNodeWithTag("count.more").performClick() }
        for (next in listOf(StudioForm.Wide, StudioForm.Landscape, StudioForm.Tabletop(300f, 320f), StudioForm.Compact)) {
            form = next
            rule.waitForIdle()
            assertTrue("$next", exists("count.2"))
        }
    }

    @Test fun aCommandsPanelEndsWithCancelAndApply() {
        var applied = false
        show(360.dp, 700.dp)
        panel = options(StudioPanelRoom.FromStage(280f), command = StudioPanelApply(true) { applied = true })
        rule.waitForIdle()
        assertTrue(!exists("studio.panel.close"))
        rule.onNodeWithTag("studio.panel.apply").performClick()
        rule.runOnIdle { assertTrue(applied) }
        // A long title costs the buttons their words, never their place on screen.
        panel = options(StudioPanelRoom.FromStage(280f), command = StudioPanelApply(true) {}, title = "Transparenter Hintergrund mit Schlagschatten")
        rule.waitForIdle()
        for (tag in listOf("studio.panel.cancel", "studio.panel.apply")) {
            val button = bounds(tag)
            assertTrue("$tag $button", button.left.value >= 0f && button.right.value <= bounds("shell").right.value && button.bottom - button.top >= 47.dp)
        }
        rule.onNodeWithTag("studio.panel.cancel").performClick()
        rule.waitForIdle()
        assertTrue(!exists("panel"))
    }
}
