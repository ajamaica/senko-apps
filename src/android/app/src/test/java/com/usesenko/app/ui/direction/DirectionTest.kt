package com.usesenko.app.ui.direction

import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import org.junit.Assert.assertEquals
import org.junit.Test

class DirectionTest {
    @Test
    fun readingDeltaFlipsInRtl() {
        assertEquals(-10f, readingDelta(10f, LayoutDirection.Rtl), 0f)
    }

    @Test
    fun readingDeltaKeepsLtr() {
        assertEquals(10f, readingDelta(10f, LayoutDirection.Ltr), 0f)
    }

    @Test
    fun readingDeltaZero() {
        assertEquals(0f, readingDelta(0f, LayoutDirection.Rtl), 0f)
    }

    @Test
    fun withContentDirectionSetsContent() {
        assertEquals(TextDirection.Content, TextStyle().withContentDirection().textDirection)
    }

    @Test
    fun startsOnRightOnlyInRtl() {
        assertEquals(true, LayoutDirection.Rtl.startsOnRight)
        assertEquals(false, LayoutDirection.Ltr.startsOnRight)
    }

    @Test
    fun startAlignedLeftKeepsTheInsetOnTheStartEdge() {
        // A 30-wide span 10 from the start of a 100-wide box: left 10 in LTR, 60 (ending 10 from the right) in RTL.
        assertEquals(10f, startAlignedLeft(10f, 30f, 100f, LayoutDirection.Ltr), 0f)
        assertEquals(60f, startAlignedLeft(10f, 30f, 100f, LayoutDirection.Rtl), 0f)
    }

    @Test
    fun numberedListGlyphUsesMaterialsRtlGlyph() {
        // Mirroring would flip the digits, so RTL takes Material's own right-to-left drawing.
        assertEquals("Outlined.FormatListNumberedRtl", numberedListGlyph(LayoutDirection.Rtl).name)
        assertEquals("Outlined.FormatListNumbered", numberedListGlyph(LayoutDirection.Ltr).name)
    }

    @Test
    fun leftToRightForcesLtrText() {
        assertEquals(TextDirection.Ltr, TextStyle().leftToRight().textDirection)
    }

    @Test
    fun syntaxKeyboardsTypeLeftToRight() {
        for (type in listOf(KeyboardType.Uri, KeyboardType.Email, KeyboardType.Phone, KeyboardType.Number, KeyboardType.NumberPassword, KeyboardType.Decimal)) {
            assertEquals(type.toString(), true, type.typesLeftToRight())
        }
        for (type in listOf(KeyboardType.Text, KeyboardType.Ascii, KeyboardType.Password)) {
            assertEquals(type.toString(), false, type.typesLeftToRight())
        }
    }

    private fun directions(text: String, fallback: LayoutDirection) = contentDirectedParagraphs(text, fallback).let { shown ->
        shown.paragraphStyles.map { it.item.textDirection to shown.text.substring(it.start, it.end) }
    }

    @Test
    fun paragraphsTakeTheirOwnDirection() {
        assertEquals(
            listOf(TextDirection.Rtl to "مرحبا", TextDirection.Ltr to "hello"),
            directions("مرحبا\nhello", LayoutDirection.Ltr),
        )
    }

    @Test
    fun neutralParagraphInheritsThePreviousStrongOne() {
        assertEquals(
            listOf(TextDirection.Rtl, TextDirection.Rtl, TextDirection.Ltr, TextDirection.Ltr),
            directions("مرحبا\n123\nhello\n42", LayoutDirection.Ltr).map { it.first },
        )
    }

    @Test
    fun leadingNeutralParagraphFallsBackToTheAppDirection() {
        assertEquals(listOf(TextDirection.Rtl, TextDirection.Ltr), directions("123\nhello", LayoutDirection.Rtl).map { it.first })
    }

    @Test
    fun emptyParagraphsKeepTheirLine() {
        assertEquals(
            listOf(TextDirection.Ltr to "hello", TextDirection.Ltr to "\u200B", TextDirection.Rtl to "مرحبا", TextDirection.Rtl to "\u200B"),
            directions("hello\n\nمرحبا\n", LayoutDirection.Ltr),
        )
    }

    @Test
    fun emptyTextIsOneEmptyParagraph() {
        assertEquals(listOf(TextDirection.Ltr to "\u200B"), directions("", LayoutDirection.Ltr))
    }
}
