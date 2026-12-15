package com.usesenko.app.ui.components

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The Style dialog's answers (moved from the old SenkoAlertDialog's tests): order, the one tapped runs, wrapping. */
@RunWith(AndroidJUnit4::class)
class SenkoDialogTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val pressed = mutableListOf<String>()

    private fun node(label: String) = ui.onNodeWithText(label).fetchSemanticsNode()

    /** Start to end, then top to bottom: a later answer is further along the reading order. */
    private fun before(first: String, second: String): Boolean {
        val a = node(first).positionInRoot
        val b = node(second).positionInRoot
        return if (a.y == b.y) a.x < b.x else a.y < b.y
    }

    @Test fun threeActionsKeepTheirOrderAndOnlyTheTappedOneRuns() {
        ui.setContent { SenkoTheme {
            SenkoDialog("Title", null, listOf(
                SenkoDialogAction("Dismiss", Icons.Outlined.Close) { pressed += "dismiss" },
                SenkoDialogAction("Confirm", Icons.Outlined.Check, SenkoActionKind.Primary) { pressed += "confirm" },
                SenkoDialogAction("Neutral", Icons.Outlined.Check, SenkoActionKind.Primary) { pressed += "neutral" },
            ), onDismiss = { pressed += "outside" })
        } }
        assertTrue(before("Dismiss", "Confirm"))
        assertTrue(before("Confirm", "Neutral"))
        ui.onNodeWithText("Neutral").performClick()
        ui.runOnIdle { assertEquals(listOf("neutral"), pressed) }
    }

    @Test fun longTwoButtonLabelsWrapInsteadOfClipping() {
        // Each label fits on a line of its own, but the pair cannot share one at this width.
        val dismiss = "Keep this draft for later"
        val confirm = "Replace the current draft"
        ui.setContent { SenkoTheme {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale = 1f),
                LocalLayoutDirection provides LayoutDirection.Ltr) {
                Box(Modifier.width(280.dp).testTag("card")) {
                    SenkoDialogCard("Title", null, listOf(
                        SenkoDialogAction(dismiss, Icons.Outlined.Close) {},
                        SenkoDialogAction(confirm, Icons.Outlined.Check, SenkoActionKind.Primary) {},
                    ))
                }
            }
        } }
        val card = extent(ui.onNodeWithTag("card").fetchSemanticsNode())
        val first = label(dismiss)
        val second = label(confirm)
        assertTrue("confirm wraps below dismiss", extent(second).top >= extent(first).bottom)
        listOf(first, second).forEach { node ->
            val text = extent(node)
            assertTrue("label stays inside the card", text.left >= card.left && text.top >= card.top &&
                text.right <= card.right && text.bottom <= card.bottom)
            val layouts = mutableListOf<TextLayoutResult>()
            node.config[SemanticsActions.GetTextLayoutResult].action!!(layouts)
            assertFalse("label text is not clipped", layouts.single().hasVisualOverflow)
        }
    }

    /** The node's own layout rectangle, which boundsInRoot would clip to its parents. */
    private fun extent(node: SemanticsNode) =
        Rect(node.positionInRoot, Size(node.size.width.toFloat(), node.size.height.toFloat()))

    private fun label(text: String) = ui.onNodeWithText(text, useUnmergedTree = true).fetchSemanticsNode()
}
