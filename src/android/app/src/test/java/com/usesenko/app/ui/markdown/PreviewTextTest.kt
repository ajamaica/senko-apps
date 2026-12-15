package com.usesenko.app.ui.markdown

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import com.usesenko.app.ui.chat.text.MarkdownColors
import org.junit.Assert.*
import org.junit.Test

class PreviewTextTest {
    private val colors = MarkdownColors(Color.Black, Color.Green, Color.Gray, Color.Blue, Color.Yellow,
        Color.Magenta, Color.Gray, Color.Gray, Color.Gray, Color.Gray)
    private val listener = LinkInteractionListener { }
    @Test fun sharedEmphasisAndLinksBecomeNativeAnnotations() {
        val text = PreviewText.annotate("**Bold** [web](https://example.test) [mail](mailto:a@example.test)", colors, 16.sp, listener)
        assertEquals("Bold web mail", text.text)
        assertEquals(listOf("https://example.test", "mailto:a@example.test"), text.getLinkAnnotations(0, text.length).map { (it.item as LinkAnnotation.Url).url })
        assertTrue(text.spanStyles.any { it.item.fontWeight == FontWeight.Bold && text.text.substring(it.start, it.end) == "Bold" })
        assertTrue(text.getLinkAnnotations(0, text.length).all { it.item.linkInteractionListener === listener })
    }
    @Test fun inlineCodeHasItsOwnBackgroundAndTracksCallerFontSize() {
        val small = PreviewText.annotate("`literal **code**`", colors, 10.sp, listener)
        val large = PreviewText.annotate("`literal **code**`", colors, 20.sp, listener)
        assertEquals(" literal **code** ", small.text)
        assertEquals(8.5.sp, small.spanStyles.last().item.fontSize)
        assertEquals(17.sp, large.spanStyles.last().item.fontSize)
        assertEquals(Color.Yellow, large.spanStyles.last().item.background)
        assertEquals(TextUnit.Unspecified, PreviewText.annotate("`x`", colors, TextUnit.Unspecified, listener).spanStyles.last().item.fontSize)
    }
    @Test fun paletteChangesRebuildLinkAndCodeColors() {
        val text = PreviewText.annotate("[web](https://example.test) `code`", colors.copy(link = Color.Red, inlineCodeBg = Color.Cyan), 14.sp, listener)
        assertTrue(text.spanStyles.any { it.item.color == Color.Red })
        assertEquals(Color.Cyan, text.spanStyles.last().item.background)
    }
    @Test fun formulasKeepUnicodeOrderAndDropUnknownSentinels() {
        val id = "\uFFFCMATH7\uFFFC"
        val missing = "\uFFFCMATH8\uFFFC"
        val spans = mapOf(id to MarkdownParser.MathSpan(id, "x^2", false))
        assertEquals(listOf(PreviewText.Piece("你好 "), PreviewText.Piece("x^2", true), PreviewText.Piece(" tail")),
            PreviewText.pieces("你好 $id${missing} tail", spans))
        assertTrue(PreviewText.pieces(missing, spans).isEmpty())
        assertEquals(listOf(PreviewText.Piece("plain")), PreviewText.pieces("plain", emptyMap()))
    }
}
