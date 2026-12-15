package com.usesenko.app.ui.direction

import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.filter
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.camera.CameraMode
import com.usesenko.app.ui.camera.CameraModeSwitcher
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.UserMessageBubble
import com.usesenko.app.videos.pressPointAnchor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Task 6 review fixes: the camera mode switcher keeps its size, the clip menu anchor sits at the press, bubbles read as written. */
class RtlFixRoundTest {
    @get:Rule val rule = createComposeRule()

    private fun show(direction: LayoutDirection, content: @Composable () -> Unit) {
        rule.setContent {
            CompositionLocalProvider(LocalLayoutDirection provides direction, LocalDensity provides Density(1f), LocalSenkoPassingNotes provides rememberSenkoPassingNoteState()) {
                Box(Modifier.width(800.dp)) { content() }
            }
        }
        rule.waitForIdle()
    }

    private fun switcherKeepsItsRowWidth(direction: LayoutDirection) {
        show(direction) { CameraModeSwitcher(CameraMode.entries[1], {}) }
        val switcher = rule.onNodeWithTag("camera.mode.switcher").getBoundsInRoot()
        val modes = rule.onAllNodes(isSelectable()).fetchSemanticsNodes().map { it.boundsInRoot }
        val rowWidth = modes.maxOf { it.right } - modes.minOf { it.left }
        assertEquals("switcher wraps its row ($direction)", rowWidth, switcher.right.value - switcher.left.value, 1f)
        assertTrue("narrower than the 800 dp host", switcher.right.value - switcher.left.value < 790f)
        val chosen = rule.onAllNodes(isSelectable()).filter(isSelected()).fetchSemanticsNodes().single().boundsInRoot
        val indicator = rule.onNodeWithTag("camera.mode.indicator", useUnmergedTree = true).getBoundsInRoot()
        assertEquals("indicator under the chosen mode ($direction)", chosen.left, indicator.left.value, 1f)
        assertEquals(chosen.right, indicator.right.value, 1f)
    }

    @Test fun cameraSwitcherLtr() = switcherKeepsItsRowWidth(LayoutDirection.Ltr)
    @Test fun cameraSwitcherRtl() = switcherKeepsItsRowWidth(LayoutDirection.Rtl)

    @Test fun clipMenuAnchorSitsAtThePhysicalPressInRtl() {
        show(LayoutDirection.Rtl) {
            Box(Modifier.size(400.dp, 200.dp).testTag("parent")) { Box(Modifier.pressPointAnchor(DpOffset(30.dp, 40.dp))) }
        }
        // The anchor's inner 1 dp box sits 30 dp from the parent's physical left, 40 dp down.
        val parent = rule.onNodeWithTag("parent").getBoundsInRoot()
        val anchor = rule.onNodeWithTag("videos.menu.anchor").getBoundsInRoot()
        assertEquals(30f, anchor.left.value - parent.left.value, 0.5f)
        assertEquals(40f, anchor.top.value - parent.top.value, 0.5f)
        assertEquals(1f, anchor.right.value - anchor.left.value, 0.5f)
    }

    @Test fun userBubbleReadsAsWritten() {
        val content = "مرحبا\n\nhello there\n123"
        show(LayoutDirection.Rtl) { UserMessageBubble(ChatMessage("u1", "user", content)) }
        rule.onNodeWithText(content).assertExists()
    }
}
