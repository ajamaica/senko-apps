package com.usesenko.app.ui.direction

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * Does Compose resolve the text direction per paragraph? Yes: withContentDirection (and the default) gives each
 * paragraph its own first-strong direction and start alignment. A paragraph with no strong letter falls back to the app
 * direction; contentDirectedParagraphs makes it inherit the previous strong paragraph (the iOS rule).
 */
class ContentDirectionLayoutTest {
    @get:Rule val rule = createComposeRule()

    private fun layout(text: AnnotatedString, direction: LayoutDirection): TextLayoutResult {
        var result: TextLayoutResult? = null
        rule.setContent {
            CompositionLocalProvider(LocalLayoutDirection provides direction, LocalDensity provides Density(1f)) {
                Box(Modifier.width(300.dp)) {
                    Text(text, Modifier.fillMaxWidth(), style = TextStyle(fontSize = 16.sp).withContentDirection(), onTextLayout = { result = it })
                }
            }
        }
        rule.waitForIdle()
        return requireNotNull(result)
    }

    private fun TextLayoutResult.startsLeft(line: Int) = getLineLeft(line) < 1f
    private fun TextLayoutResult.endsRight(line: Int) = getLineRight(line) > 299f

    @Test fun arabicThenEnglishInAnLtrApp() {
        val result = layout(AnnotatedString("مرحبا\nhello"), LayoutDirection.Ltr)
        assertTrue("Arabic paragraph aligns right", result.endsRight(0) && !result.startsLeft(0))
        assertTrue("English paragraph aligns left", result.startsLeft(1))
    }

    @Test fun englishThenArabicInAnRtlApp() {
        val result = layout(AnnotatedString("hello\nمرحبا"), LayoutDirection.Rtl)
        assertTrue("English paragraph aligns left", result.startsLeft(0) && !result.endsRight(0))
        assertTrue("Arabic paragraph aligns right", result.endsRight(1))
    }

    @Test fun composeSendsANeutralParagraphToTheAppDirection() {
        val result = layout(AnnotatedString("مرحبا\n123"), LayoutDirection.Ltr)
        assertTrue("digits-only paragraph falls back to LTR (differs from iOS)", result.startsLeft(1))
    }

    @Test fun directedParagraphsLetANeutralParagraphFollowThePreviousOne() {
        val result = layout(contentDirectedParagraphs("مرحبا\n123\nhello", LayoutDirection.Ltr), LayoutDirection.Ltr)
        assertTrue("digits follow the Arabic paragraph", result.endsRight(1) && !result.startsLeft(1))
        assertTrue("English still aligns left", result.startsLeft(2))
        assertEquals(3, result.lineCount)
    }

    @Test fun plainTextWithABlankLineHasFourLines() {
        // The reference for directedParagraphsShowBlankLines: the same text, plain.
        assertEquals(4, layout(AnnotatedString("hello\n\nمرحبا\n123"), LayoutDirection.Ltr).lineCount)
    }

    @Test fun directedParagraphsShowBlankLines() {
        val result = layout(contentDirectedParagraphs("hello\n\nمرحبا\n123", LayoutDirection.Ltr), LayoutDirection.Ltr)
        assertEquals(4, result.lineCount)
        assertTrue("digits after Arabic align right", result.endsRight(3) && !result.startsLeft(3))
    }
}
