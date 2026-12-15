package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.style.ResolvedTextDirection
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.chat.text.MarkdownBlockParser
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.ValueRow
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * Task 7b tour fixes: markdown lists, quotes and tables lay out in their own direction (an English reply in an Arabic
 * UI reads left to right), and settings rows / prose fields read user content in its own direction.
 */
class RtlTourChatTest {
    @get:Rule val rule = createComposeRule()

    private fun show(direction: LayoutDirection, content: @Composable () -> Unit) {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalLayoutDirection provides direction, LocalDensity provides Density(1f), LocalSenkoPassingNotes provides rememberSenkoPassingNoteState()) {
                    Column(Modifier.requiredWidth(400.dp)) { content() }
                }
            }
        }
        rule.waitForIdle()
    }

    private fun markdown(direction: LayoutDirection, text: String) =
        show(direction) { MarkdownBlockParser.parse(text).forEach { RenderBlock(it) } }

    /** The first node showing exactly [text] (list markers repeat). */
    private fun bounds(text: String): Rect =
        rule.onAllNodesWithText(text, useUnmergedTree = true).fetchSemanticsNodes().first().boundsInRoot

    private fun direction(text: String): ResolvedTextDirection {
        val layouts = mutableListOf<TextLayoutResult>()
        rule.onNodeWithText(text, useUnmergedTree = true).fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action!!(layouts)
        return layouts.first().getParagraphDirection(0)
    }

    @Test fun englishListInRtlPutsItsMarkerOnTheLeft() {
        markdown(LayoutDirection.Rtl, "- Day one\n- Day two\n\n1. Book the ryokan\n2. Buy a pass")
        assertTrue("bullet left of its English item", bounds("•  ").right <= bounds("Day one").left + 1f)
        assertTrue("bullet near the left edge", bounds("•  ").left < 40f)
        assertTrue("number left of its English item", bounds("1.  ").right <= bounds("Book the ryokan").left + 1f)
    }

    @Test fun arabicListInLtrPutsItsMarkerOnTheRight() {
        markdown(LayoutDirection.Ltr, "- اليوم الأول\n- اليوم الثاني")
        assertTrue("bullet right of its Arabic item", bounds("•  ").left >= bounds("اليوم الأول").right - 1f)
        assertTrue("bullet near the right edge", bounds("•  ").right > 360f)
    }

    @Test fun englishQuoteInRtlStartsOnTheLeft() {
        markdown(LayoutDirection.Rtl, "> Tip: carry an umbrella.")
        assertEquals(ResolvedTextDirection.Ltr, direction("Tip: carry an umbrella."))
        assertTrue("quote text after the bar on the left", bounds("Tip: carry an umbrella.").left in 10f..40f)
    }

    @Test fun arabicTableStartsOnTheRightInLtr() {
        markdown(LayoutDirection.Ltr, "| المدينة | Notes |\n|---|---|\n| لشبونة | Sunny |")
        assertTrue("first column on the right", bounds("المدينة").left > bounds("Notes").right)
        assertTrue("rows follow their header", bounds("لشبونة").left > bounds("Sunny").right)
    }

    @Test fun englishTableStartsOnTheLeftInRtl() {
        markdown(LayoutDirection.Rtl, "| City | Notes |\n|---|---|\n| Lisbon | Sunny |")
        assertTrue("first column on the left", bounds("City").right < bounds("Notes").left)
    }

    @Test fun userContentRowReadsInItsOwnDirectionInRtl() {
        show(LayoutDirection.Rtl) {
            Column {
                SettingsItem(title = "## Kyoto weekend", subtitle = "/var/senko/shared", userContent = true)
                ValueRow(title = "الإصدار", value = "v1.2 (beta)", userContent = true)
                ChoiceRow(title = "English (United States)", selected = true, onSelect = {}, userContent = true)
            }
        }
        assertEquals(ResolvedTextDirection.Ltr, direction("/var/senko/shared"))
        assertEquals(ResolvedTextDirection.Ltr, direction("## Kyoto weekend"))
        assertEquals(ResolvedTextDirection.Ltr, direction("v1.2 (beta)"))
        assertEquals(ResolvedTextDirection.Ltr, direction("English (United States)"))
    }

    @Test fun chromeRowStartingWithALatinBrandFollowsTheApp() {
        // A localized Arabic label that starts with a brand must not resolve left-to-right.
        show(LayoutDirection.Rtl) {
            Column {
                SettingsItem(title = "GitHub متصل", subtitle = "API مفتاح")
                ValueRow(title = "النموذج", value = "GitHub نموذج")
            }
        }
        assertEquals(ResolvedTextDirection.Rtl, direction("GitHub متصل"))
        assertEquals(ResolvedTextDirection.Rtl, direction("API مفتاح"))
        assertEquals(ResolvedTextDirection.Rtl, direction("GitHub نموذج"))
    }

    @Test fun proseFieldReadsEnglishLeftToRightInRtl() {
        show(LayoutDirection.Rtl) { TextFieldRow(value = "Don't perform, help.", onValueChange = {}, label = "Instructions", singleLine = false) }
        assertEquals(ResolvedTextDirection.Ltr, direction("Don't perform, help."))
    }
}
