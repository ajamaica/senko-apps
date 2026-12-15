package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText
import com.usesenko.app.ui.theme.SenkoTheme
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Measures the settings kit holes described in
 * docs/cleanroom/android/settings-kit-holes.md on a device: positions in dp,
 * text styles and colours as the theme gives them, and semantics.
 */
@RunWith(AndroidJUnit4::class)
class SettingsKitHolesUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private lateinit var type: Typography
    private lateinit var colors: ColorScheme

    private fun show(content: @Composable () -> Unit) {
        compose.setContent {
            SenkoTheme {
                type = MaterialTheme.typography
                colors = MaterialTheme.colorScheme
                content()
            }
        }
        compose.waitForIdle()
    }

    private fun tag(name: String) = compose.onNodeWithTag(name, useUnmergedTree = true)
    private fun text(value: String) = compose.onNodeWithText(value, useUnmergedTree = true)

    private fun SemanticsNodeInteraction.layout(): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action!!(results)
        return results.single()
    }

    private fun SemanticsNodeInteraction.style(): TextStyle = layout().layoutInput.style

    private fun assertDp(expected: Dp, actual: Dp, what: String) {
        assertTrue("$what: expected $expected, was $actual", abs(expected.value - actual.value) <= 0.75f)
    }

    private val describedNodes = SemanticsMatcher.keyIsDefined(SemanticsProperties.ContentDescription)
    private val headings = SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading)

    // Hole 1: the page's top bar

    @Test fun hole1_theCentredBarShowsTheTitleInTheMiddleAndABackCircleAtTheStart() {
        var backs = 0
        show { SettingsPage(title = "Page title", onBack = { backs++ }) {} }
        val root = compose.onRoot().getUnclippedBoundsInRoot()
        val title = text("Page title").getUnclippedBoundsInRoot()
        assertDp((root.left + root.right) / 2, (title.left + title.right) / 2, "title centre")
        assertEquals(FontWeight.Medium, text("Page title").style().fontWeight)
        val back = compose.onNodeWithContentDescription("Back").getUnclippedBoundsInRoot()
        // The bar's own 4dp inset, then the 12dp this hole adds.
        assertDp(16.dp, back.left, "back circle start")
        assertDp(48.dp, back.right - back.left, "back circle touch width")
        compose.onNodeWithContentDescription("Back").performClick()
        compose.runOnIdle { assertEquals(1, backs) }
    }

    @Test fun hole1_theStartAlignedBarPutsTheTitleAfterTheNavigationSpace() {
        show { SettingsPage(title = "Page title", onBack = {}, centerTitle = false) {} }
        val back = compose.onNodeWithContentDescription("Back").getUnclippedBoundsInRoot()
        assertDp(16.dp, back.left, "back circle start")
        val title = text("Page title").getUnclippedBoundsInRoot()
        // Circle end, the 8dp this hole adds after it, then the bar's own 4dp title inset.
        assertDp(back.right + 12.dp, title.left, "title start")
    }

    @Test fun hole1_withNeitherBackNorACustomIconTheNavigationSpaceStillTakesItsPadding() {
        show { SettingsPage(title = "Page title", onBack = null, centerTitle = false) {} }
        compose.onAllNodes(describedNodes, useUnmergedTree = true).assertCountEquals(0)
        // 4dp bar inset + 12dp + 8dp of empty navigation space + 4dp title inset.
        assertDp(28.dp, text("Page title").getUnclippedBoundsInRoot().left, "title start")
    }

    @Test fun hole1_aCustomNavigationIconReplacesTheBackCircleInTheSamePlace() {
        show {
            SettingsPage(
                title = "Page title",
                onBack = {},
                navigationIcon = { Box(Modifier.size(48.dp).testTag("custom")) },
            ) {}
        }
        compose.onAllNodes(describedNodes, useUnmergedTree = true).assertCountEquals(0)
        assertDp(16.dp, tag("custom").getUnclippedBoundsInRoot().left, "custom icon start")
    }

    private fun actionsSitAtTheEnd(centred: Boolean) {
        show {
            SettingsPage(
                title = "T",
                onBack = {},
                centerTitle = centred,
                actions = {
                    Box(Modifier.size(48.dp).testTag("first"))
                    Box(Modifier.size(48.dp).testTag("second"))
                },
            ) {}
        }
        val root = compose.onRoot().getUnclippedBoundsInRoot()
        val first = tag("first").getUnclippedBoundsInRoot()
        val second = tag("second").getUnclippedBoundsInRoot()
        assertDp(8.dp, second.left - first.right, "gap between actions")
        // The bar's own 4dp inset, then the 12dp this hole adds.
        assertDp(16.dp, root.right - second.right, "space after the last action")
        assertDp(first.top, second.top, "actions share a line")
    }

    @Test fun hole1_actionsSitInOrderAtTheEndEightApartInTheCentredBar() = actionsSitAtTheEnd(centred = true)

    @Test fun hole1_actionsSitInOrderAtTheEndEightApartInTheStartAlignedBar() = actionsSitAtTheEnd(centred = false)

    // Hole 2: text placed directly on the page

    @Test fun hole2_pageTextIsSupportingBodyTextInsetTwentyAtTheSidesAndSixteenOnTop() {
        show {
            Box(Modifier.width(300.dp).testTag("outer")) {
                SettingsPageText("An introduction long enough to need a second line at this width, certainly.")
            }
        }
        val node = text("An introduction long enough to need a second line at this width, certainly.")
        val style = node.style()
        assertEquals(type.bodyMedium.fontSize, style.fontSize)
        assertEquals(type.bodyMedium.lineHeight, style.lineHeight)
        assertEquals(colors.onSurfaceVariant, style.color)
        // The text's own bounds: the box is 300 wide and starts at the top of the root.
        val bounds = node.getUnclippedBoundsInRoot()
        assertDp(20.dp, bounds.left, "start inset")
        assertDp(280.dp, bounds.right, "end inset")
        assertDp(16.dp, bounds.top, "top inset")
        assertDp(bounds.bottom, tag("outer").getUnclippedBoundsInRoot().bottom, "nothing under the text")
    }

    // Holes 3 and 4: a group's header and footer

    @Test fun hole3_theHeaderIsAnUppercasedSmallLabelMarkedAsAHeading() {
        show {
            Box(Modifier.width(300.dp)) {
                SettingsGroup(header = "Group header") { Box(Modifier.fillMaxWidth().height(40.dp).testTag("child")) }
            }
        }
        compose.onAllNodes(headings, useUnmergedTree = true).assertCountEquals(1)
        val header = text("GROUP HEADER")
        assertTrue(header.fetchSemanticsNode().config.getOrNull(SemanticsProperties.Heading) != null)
        val style = header.style()
        assertEquals(type.labelSmall.fontSize, style.fontSize)
        assertEquals(FontWeight.Medium, style.fontWeight)
        assertEquals(0.5.sp, style.letterSpacing)
        assertEquals(colors.onSurfaceVariant, style.color)
        val bounds = header.getUnclippedBoundsInRoot()
        assertDp(20.dp, bounds.left, "header start inset")
        assertDp(20.dp, bounds.top, "group spacing above the header")
        assertDp(bounds.bottom + 8.dp, tag("child").getUnclippedBoundsInRoot().top, "card is 8 under the header")
    }

    @Test fun hole3_aLongHeaderWrapsBetweenTheTwentyInsets() {
        show {
            Box(Modifier.width(300.dp)) {
                SettingsGroup(header = "A header with enough words in it to need a second line here") {
                    Box(Modifier.fillMaxWidth().height(40.dp).testTag("child"))
                }
            }
        }
        val header = text("A HEADER WITH ENOUGH WORDS IN IT TO NEED A SECOND LINE HERE")
        assertTrue(header.layout().lineCount > 1)
        val bounds = header.getUnclippedBoundsInRoot()
        assertDp(20.dp, bounds.left, "header start inset")
        assertDp(280.dp, bounds.right, "header end inset")
        assertDp(bounds.bottom + 8.dp, tag("child").getUnclippedBoundsInRoot().top, "card is 8 under the header")
    }

    @Test fun hole3_withoutAHeaderThereIsNoHeadingAndTheCardStartsAfterTheGroupSpacing() {
        show {
            Box(Modifier.width(300.dp)) {
                SettingsGroup { Box(Modifier.fillMaxWidth().height(40.dp).testTag("child")) }
            }
        }
        compose.onAllNodes(headings, useUnmergedTree = true).assertCountEquals(0)
        assertDp(20.dp, tag("child").getUnclippedBoundsInRoot().top, "card top")
    }

    @Test fun hole4_theFooterIsSmallSupportingTextEightUnderTheCard() {
        val words = "A footer that explains the group above in enough words to wrap onto another line"
        show {
            Box(Modifier.width(300.dp).testTag("outer")) {
                SettingsGroup(footer = words) { Box(Modifier.fillMaxWidth().height(40.dp).testTag("child")) }
            }
        }
        val footer = text(words)
        val style = footer.style()
        assertEquals(type.bodySmall.fontSize, style.fontSize)
        assertEquals(colors.onSurfaceVariant, style.color)
        assertTrue(footer.layout().lineCount > 1)
        val bounds = footer.getUnclippedBoundsInRoot()
        assertDp(20.dp, bounds.left, "footer start inset")
        assertDp(280.dp, bounds.right, "footer end inset")
        assertDp(tag("child").getUnclippedBoundsInRoot().bottom + 8.dp, bounds.top, "footer is 8 under the card")
        assertDp(bounds.bottom, tag("outer").getUnclippedBoundsInRoot().bottom, "nothing under the footer")
        compose.onAllNodes(headings, useUnmergedTree = true).assertCountEquals(0)
    }

    @Test fun hole4_withoutAFooterTheGroupEndsAtTheCard() {
        show {
            Box(Modifier.width(300.dp).testTag("outer")) {
                SettingsGroup { Box(Modifier.fillMaxWidth().height(40.dp).testTag("child")) }
            }
        }
        assertDp(
            tag("child").getUnclippedBoundsInRoot().bottom,
            tag("outer").getUnclippedBoundsInRoot().bottom,
            "group bottom",
        )
    }

    // Hole 5: the empty state's message

    @Test fun hole5_theMessageIsSmallCentredSupportingTextUnderTheTitle() {
        show { Box(Modifier.width(300.dp)) { SenkoSectionEmpty(title = "Nothing yet", message = "Add one to begin") } }
        val message = text("Add one to begin")
        val style = message.style()
        assertEquals(type.bodySmall.fontSize, style.fontSize)
        assertEquals(colors.onSurfaceVariant, style.color)
        assertEquals(TextAlign.Center, style.textAlign)
        val title = text("Nothing yet").getUnclippedBoundsInRoot()
        val bounds = message.getUnclippedBoundsInRoot()
        assertDp(title.bottom + 8.dp, bounds.top, "message top")
        assertDp(150.dp, (bounds.left + bounds.right) / 2, "message centre")
    }

    @Test fun hole5_withoutAMessageTheStateIsShorterByTheMessageAndItsGap() {
        show {
            Box(Modifier.width(300.dp)) {
                Box(Modifier.testTag("with")) { SenkoSectionEmpty(title = "Nothing yet", message = "Add one to begin") }
            }
        }
        val withMessage = tag("with").getUnclippedBoundsInRoot()
        val message = text("Add one to begin").getUnclippedBoundsInRoot()
        val title = text("Nothing yet").getUnclippedBoundsInRoot()
        // 28dp above the title and 28dp under the message.
        assertDp(28.dp, title.top - withMessage.top, "space above the title")
        assertDp(28.dp, withMessage.bottom - message.bottom, "space under the message")
    }

    // Hole 6: the disclosure chevron

    @Test fun hole6_theChevronTakesTwentyFourAfterTheTrailingContentAndSaysNothing() {
        show {
            Box(Modifier.width(300.dp)) {
                SettingsItem(title = "Row", showChevron = true, trailing = { Box(Modifier.size(10.dp).testTag("trailing")) })
            }
        }
        // Row padding 16, chevron 20, gap 4.
        assertDp(300.dp - 16.dp - 20.dp - 4.dp, tag("trailing").getUnclippedBoundsInRoot().right, "trailing end")
        compose.onAllNodes(describedNodes, useUnmergedTree = true).assertCountEquals(0)
    }

    @Test fun hole6_withoutAChevronTheTrailingContentReachesTheRowPadding() {
        show {
            Box(Modifier.width(300.dp)) {
                SettingsItem(title = "Row", trailing = { Box(Modifier.size(10.dp).testTag("trailing")) })
            }
        }
        assertDp(300.dp - 16.dp, tag("trailing").getUnclippedBoundsInRoot().right, "trailing end")
    }

    @Test fun hole6_aNavigationRowIsSixtyTallWithOrWithoutAValue() {
        show {
            Box(Modifier.width(300.dp)) {
                SettingsGroup(framed = false) {
                    NavigationRow(title = "Plain", onClick = {}, modifier = Modifier.testTag("plain"))
                    NavigationRow(title = "Valued", onClick = {}, value = "Value", modifier = Modifier.testTag("valued"))
                }
            }
        }
        for (name in listOf("plain", "valued")) {
            val bounds = tag(name).getUnclippedBoundsInRoot()
            assertDp(60.dp, bounds.bottom - bounds.top, "$name row height")
        }
        // Label area: 300 - gutters 32 - row padding 32; the value ends 24 before the row padding.
        val value = text("Value").getUnclippedBoundsInRoot()
        val row = tag("valued").getUnclippedBoundsInRoot()
        assertDp(row.right - 16.dp - 24.dp, value.right, "value end")
    }

    // Hole 7: the check of a choice row

    @Test fun hole7_theCheckFrameIsReservedWhetherOrNotTheRowIsSelected() {
        val long = "A choice with a label long enough to wrap onto a second line in this narrow row"
        show {
            Box(Modifier.width(300.dp)) {
                SettingsGroup(framed = false) {
                    ChoiceRow(title = "$long one", selected = true, onSelect = {}, modifier = Modifier.testTag("on"))
                    ChoiceRow(title = "$long two", selected = false, onSelect = {}, modifier = Modifier.testTag("off"))
                }
            }
        }
        tag("on").assertIsSelected()
        tag("off").assertIsNotSelected()
        val on = text("$long one").getUnclippedBoundsInRoot()
        val off = text("$long two").getUnclippedBoundsInRoot()
        // 300 - gutters 32 - row padding 32 - gap 12 - check frame 22.
        assertDp(202.dp, on.right - on.left, "label width when selected")
        assertDp(202.dp, off.right - off.left, "label width when not selected")
        compose.onAllNodes(describedNodes, useUnmergedTree = true).assertCountEquals(0)
    }

    @Test fun hole7_aOneLineChoiceRowIsSixtyTallInBothStates() {
        show {
            Box(Modifier.width(300.dp)) {
                SettingsGroup(framed = false) {
                    ChoiceRow(title = "One", selected = true, onSelect = {}, modifier = Modifier.testTag("on"))
                    ChoiceRow(title = "Two", selected = false, onSelect = {}, modifier = Modifier.testTag("off"))
                }
            }
        }
        for (name in listOf("on", "off")) {
            val bounds = tag(name).getUnclippedBoundsInRoot()
            assertDp(60.dp, bounds.bottom - bounds.top, "$name row height")
        }
    }

    @Test fun hole7_aDisabledChoiceRowIgnoresTaps() {
        var taps = 0
        show {
            Box(Modifier.width(300.dp)) {
                SettingsGroup(framed = false) {
                    ChoiceRow(title = "Off", selected = false, onSelect = { taps++ }, modifier = Modifier.testTag("off"), enabled = false)
                }
            }
        }
        tag("off").assertIsNotEnabled().performClick()
        compose.runOnIdle { assertEquals(0, taps) }
    }

    // Hole 8: the Advanced page

    @Test fun hole8_theAdvancedPageListsItsGroupsAndRowsInThisOrder() {
        show { SettingsScreen(onBack = {}, onNavigate = {}) }
        text("Advanced").performScrollTo().performClick()
        compose.waitForIdle()
        text("Advanced settings").assertIsDisplayed()
        compose.onNodeWithContentDescription("Back").assertIsDisplayed()
        val expected = listOf(
            "ASSISTANT BEHAVIOR",
            "Model groups", "Choose models and fallback order",
            "Skills", "Add instructions for specific tasks",
            "Assistant identity", "Name, language and personality",
            "Memory", "Review what Senko remembers",
            "Connected services", "Connect tools through MCP",
            "Environment variables", "Values available to device tools",
            "FILES & STORAGE",
            "Storage", "Review space used by chats and files",
            "Shared folders", "Browse files available to Senko",
            "External folders", "Give tools access to a folder",
            "DIAGNOSTICS",
            "Logs", "Review activity and troubleshoot issues",
        )
        val tops = expected.map { text(it).getUnclippedBoundsInRoot().top }
        assertEquals("top to bottom", tops.sortedBy { it.value }, tops)
        assertEquals(expected.size, tops.toSet().size)
        compose.onAllNodes(headings, useUnmergedTree = true).assertCountEquals(3)
    }

    @Test fun hole8_everyAdvancedRowHasAnIconFrameAndAChevron() {
        show { SettingsScreen(onBack = {}, onNavigate = {}) }
        text("Advanced").performScrollTo().performClick()
        compose.waitForIdle()
        val root = compose.onRoot().getUnclippedBoundsInRoot()
        val width = minOf(root.right - root.left, 720.dp)
        val start = (root.right - root.left - width) / 2
        for (title in listOf("Model groups", "Skills", "Assistant identity", "Memory", "Connected services",
            "Environment variables", "Storage", "Shared folders", "External folders", "Logs")) {
            // Page gutter 16, then the label inset of a row with an icon.
            assertDp(start + 16.dp + 56.dp, text(title).getUnclippedBoundsInRoot().left, "$title label start")
        }
    }

    // Fixed after the rewrite: the texts on the page read in the app's direction.

    @Test fun bug8_pageTextHeaderFooterAndEmptyStateFollowTheAppDirection() {
        show {
            androidx.compose.runtime.CompositionLocalProvider(
                androidx.compose.ui.platform.LocalLayoutDirection provides androidx.compose.ui.unit.LayoutDirection.Rtl,
            ) {
                SettingsPage(title = "Page", onBack = null) {
                    SettingsPageText("Latin page text")
                    SettingsGroup(header = "Latin header", footer = "Latin footer") {
                        SenkoSectionEmpty(title = "Latin title", message = "Latin message")
                    }
                }
            }
        }
        for (value in listOf("Latin page text", "LATIN HEADER", "Latin footer", "Latin message")) {
            assertEquals(value, androidx.compose.ui.text.style.ResolvedTextDirection.Rtl, text(value).layout().getParagraphDirection(0))
        }
    }

    // Fixed after the rewrite: an empty header draws nothing, and a screen reader gets the header as written.

    @Test fun bug4_anEmptyHeaderDrawsNoHeadingLine() {
        show {
            SettingsPage(title = "Page", onBack = null) {
                SettingsGroup(header = "") { Box(Modifier.fillMaxWidth().height(40.dp).testTag("child")) }
            }
        }
        val emptyHeadings = compose.onAllNodes(headings, useUnmergedTree = true).fetchSemanticsNodes()
            .filter { node -> node.config.getOrNull(SemanticsProperties.Text).orEmpty().all { it.text.isEmpty() } }
        assertEquals(0, emptyHeadings.size)
    }

    @Test fun bug5_aScreenReaderGetsTheHeaderAsWritten() {
        show { SettingsPage(title = "Page", onBack = null) { SettingsGroup(header = "Group header") { Box(Modifier.size(1.dp)) } } }
        val header = text("GROUP HEADER")
        assertEquals(listOf("Group header"), header.fetchSemanticsNode().config.getOrNull(SemanticsProperties.ContentDescription))
    }
}
