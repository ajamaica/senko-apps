package com.usesenko.app.ui.direction

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.components.SwipeRowAction
import com.usesenko.app.ui.components.SwipeRowActions
import com.usesenko.app.ui.sessions.HistorySwipeRow
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The chrome swipe rows reveal their actions from the reading-direction edges in RTL (Task 6 gestures). */
class RtlSwipeRowsTest {
    @get:Rule val rule = createComposeRule()
    private val pin = InstrumentationRegistry.getInstrumentation().targetContext.getString(R.string.sessionlist_pin)

    private fun show(direction: LayoutDirection, content: @Composable () -> Unit) {
        rule.setContent {
            CompositionLocalProvider(LocalLayoutDirection provides direction) {
                Box(Modifier.width(360.dp)) { content() }
            }
        }
        rule.waitForIdle()
    }

    @Composable private fun historyRow() {
        HistorySwipeRow(enabled = true, pinned = false, onPin = {}, onMore = {}, onDelete = {}, onSelect = {}) {
            Box(Modifier.fillMaxWidth().height(64.dp).testTag("row")) { Text("Conversation") }
        }
    }

    /** Swipes the row from 30 % to 70 % of its width (physically right), or back. */
    private fun swipeRow(tag: String, physicallyRight: Boolean) {
        rule.onNodeWithTag(tag).performTouchInput {
            val y = centerY
            val (from, to) = if (physicallyRight) width * 0.3f to width * 0.7f else width * 0.7f to width * 0.3f
            swipe(Offset(from, y), Offset(to, y), durationMillis = 300)
        }
        rule.waitForIdle()
    }

    @Test fun historyPinRevealsFromTheStartEdgeInLtr() {
        show(LayoutDirection.Ltr) { historyRow() }
        swipeRow("row", physicallyRight = true)
        rule.onNodeWithText(pin).assertExists()
    }

    @Test fun historyPinRevealsFromTheStartEdgeInRtl() {
        show(LayoutDirection.Rtl) { historyRow() }
        // In RTL the start edge is on the right: dragging toward the end (physically left) opens the pin action.
        swipeRow("row", physicallyRight = false)
        rule.onNodeWithText(pin).assertExists()
        val pinLeft = rule.onNodeWithText(pin).getBoundsInRoot().left
        val rowLeft = rule.onNodeWithTag("row").getBoundsInRoot().left
        assertTrue("pin ($pinLeft) should sit right of the slid row ($rowLeft)", pinLeft > rowLeft)
    }

    @Test fun historyRtlSwipeTowardTheStartDoesNotPin() {
        show(LayoutDirection.Rtl) { historyRow() }
        swipeRow("row", physicallyRight = true)
        rule.onNodeWithText(pin).assertDoesNotExist()
    }

    @Test fun swipeRowActionsRevealOnTheEndEdgeInRtl() {
        show(LayoutDirection.Rtl) {
            SwipeRowActions(listOf(SwipeRowAction("Delete", Icons.Outlined.Delete, Color.Red, Color.White) {})) {
                Box(Modifier.fillMaxWidth().height(64.dp).testTag("content")) { Text("Item") }
            }
        }
        // The tray is on the end (left) edge in RTL, so the row slides physically right to reveal it.
        swipeRow("content", physicallyRight = true)
        val left = rule.onNodeWithTag("content").getBoundsInRoot().left
        assertTrue("content should have slid right, left = $left", left.value > 40f)
    }
}
