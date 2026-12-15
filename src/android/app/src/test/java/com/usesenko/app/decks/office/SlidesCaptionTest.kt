package com.usesenko.app.decks.office

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/**
 * SlidesCaption's fit (S4 Task 9, fix round 1): a labelled tile's caption keeps 6 dp inside its tile; a long word takes
 * the room it needs, first inside the 72 dp tile, then by widening the tile up to 96 dp; only a word wider than that or
 * a third line costs font size, never under 9 dp, and past that it hyphenates; the font stops growing where two lines
 * fill the room. Words here are modelled as [word] dp wide per dp of font.
 */
class SlidesCaptionTest {
    private val room = SlidesCaption.room(SlidesCaption.rowHeight(1f))

    private fun fit(start: Double, word: Double, needs: (Double, Double) -> Int = { _, _ -> 1 }, room: Double = this.room) =
        SlidesCaption.fit(start, room, widest = { font -> word * font }, lines = needs)

    /** S4 critique #21: one fit per caption, language, density and style, shared by every tile; a new key measures again. */
    @Test fun aCaptionIsMeasuredOnceAcrossTiles() {
        SlidesCaption.clearCache()
        var measured = 0
        val key = SlidesCaption.Key("Transition", "en", 2.625f, 1f, 7)
        val first = SlidesCaption.cachedFit(key) { measured++; fit(10.0, word = 4.0) }
        val second = SlidesCaption.cachedFit(key.copy()) { measured++; fit(10.0, word = 9.0) }
        assertEquals(1, measured)
        assertEquals(first, second)
        SlidesCaption.cachedFit(key.copy(locale = "de")) { measured++; fit(10.0, word = 4.0) }
        SlidesCaption.cachedFit(key.copy(fontScale = 2f)) { measured++; fit(10.0, word = 4.0) }
        assertEquals("another language or font scale measures again", 3, measured)
        repeat(SlidesCaption.CACHE_SIZE + 10) { i -> SlidesCaption.cachedFit(key.copy(text = "w$i")) { fit(10.0, word = 4.0) } }
        SlidesCaption.cachedFit(key) { measured++; fit(10.0, word = 4.0) }
        assertEquals("bounded: the oldest fits go", 4, measured)
        SlidesCaption.clearCache()
    }

    @Test fun aShortCaptionKeepsTheInsetTheTileAndItsSize() {
        val f = fit(10.0, word = 4.0)
        assertEquals(10.0, f.font, 0.0)
        assertEquals(SlideRibbon.LABELLED, f.tile, 0.0)
        assertEquals(SlideRibbon.LABELLED - 2 * SlidesCaption.INSET, f.width, 0.0)
        assertFalse(f.hyphenate)
    }

    @Test fun aLongWordTakesTheTilesInnerWidthFirst() {
        val f = fit(10.0, word = 6.4)   // 64 dp at 10
        assertEquals(SlideRibbon.LABELLED, f.tile, 0.0)
        assertEquals(64.0, f.width, 0.0)
        assertEquals(10.0, f.font, 0.0)
    }

    @Test fun aWordWiderThanTheTileWidensTheTileNotShrinksTheFont() {
        val ru = fit(10.0, word = 7.66)   // "Произвольные": 76.6 dp at 10
        assertEquals(10.0, ru.font, 0.0)
        assertEquals("the word plus 2 dp either side", 81.0, ru.tile, 0.0)
        assertEquals(77.0, ru.width, 0.0)
        assertFalse(ru.hyphenate)
        val pl = fit(10.0, word = 8.3)   // "niestandardowe": 83 dp
        assertEquals(10.0, pl.font, 0.0)
        assertEquals(87.0, pl.tile, 0.0)
    }

    @Test fun pastTheWidestTileTheFontShrinksButNeverUnderNine() {
        val f = fit(10.0, word = 9.45)   // "Воспроизведение": 94.5 dp at 10, more than 96 − 4
        assertEquals(9.5, f.font, 0.0)
        assertEquals("89.8 dp at 9.5, plus 2 dp either side", 94.0, f.tile, 0.0)
        assertTrue(9.45 * f.font <= f.width)
        assertFalse(f.hyphenate)
        // At font scale 2 the same word starts larger and still stops at a size it fits, at 9 dp or more.
        val large = fit(20.0, word = 9.45, room = SlidesCaption.room(SlidesCaption.rowHeight(2f)))
        assertTrue("never under the floor: ${large.font}", large.font >= SlidesCaption.MIN_FONT)
        assertFalse(large.hyphenate)
    }

    @Test fun theFloorIsNineAndPastItTheCaptionHyphenates() {
        assertEquals(9.0, SlidesCaption.MIN_FONT, 0.0)
        val f = fit(10.0, word = 12.0)   // 108 dp at 9: wider than the widest tile even at the floor
        assertEquals(SlidesCaption.MIN_FONT, f.font, 0.0)
        assertEquals(SlidesCaption.MAX_TILE, f.tile, 0.0)
        assertTrue(f.hyphenate)
    }

    @Test fun aThirdLineCostsFontSize() {
        val f = fit(10.0, word = 4.0, needs = { font, _ -> if (font > 9.5) 3 else 2 })
        assertEquals(9.5, f.font, 0.0)
    }

    @Test fun theLargestTextStopsWhereTwoLinesFillTheRow() {
        val large = SlidesCaption.room(SlidesCaption.rowHeight(2f))
        assertEquals("64 dp less the padding, the icon and 1 dp for rounding", 35.0, large, 0.0)
        val f = fit(20.0, word = 3.0, room = large)
        assertEquals("two 1.2-line lines in 35 dp", 35.0 / 2.4, f.font, 1e-9)
        // At font scale 1 two lines fit the 56 dp row's room too.
        assertTrue(SlidesCaption.FONT * SlidesCaption.LINE * SlidesCaption.MAX_LINES <= room)
    }

    @Test fun theFontPaddingCostsFontSizeAtTheLargestText() {
        val large = SlidesCaption.room(SlidesCaption.rowHeight(2f))
        // Two lines plus 2.3 dp of font padding, as the theme's style measures them.
        val f = SlidesCaption.fit(20.0, large, widest = { 3.0 * it }, lines = { _, _ -> 2 }, height = { font, _ -> 2 * font * SlidesCaption.LINE + 2.3 })
        assertTrue("fits: ${f.font}", 2 * f.font * SlidesCaption.LINE + 2.3 <= large)
        assertTrue("by no more than a step: ${f.font}", 2 * (f.font + 0.5) * SlidesCaption.LINE + 2.3 > large)
    }

    @Test fun theRowKeepsItsHeights() {
        assertEquals(56.0, SlidesCaption.rowHeight(1f), 0.0)
        assertEquals(56.0, SlidesCaption.rowHeight(1.1f), 0.0)
        assertEquals(64.0, SlidesCaption.rowHeight(1.3f), 0.0)
        assertEquals(64.0, SlidesCaption.rowHeight(2f), 0.0)
    }

    @Test fun piecesAreBetweenLineBreakOpportunities() {
        assertEquals(listOf("Für", "alle", "übernehmen"), SlidesCaption.pieces("Für alle übernehmen", Locale.GERMAN))
        assertEquals(listOf("Другие", "инструменты"), SlidesCaption.pieces("Другие инструменты", Locale.forLanguageTag("ru")))
        assertEquals(listOf("Kopf-", "und", "Fußzeile"), SlidesCaption.pieces("Kopf- und Fußzeile", Locale.GERMAN))
        assertEquals("a hard hyphen inside a word joins it", listOf("Arrière-plan"), SlidesCaption.pieces("Arrière-plan", Locale.FRENCH))
        assertEquals(listOf("Tagapag-ayos", "ng", "Slide"), SlidesCaption.pieces("Tagapag-ayos ng Slide", Locale.forLanguageTag("fil")))
        assertTrue("Japanese breaks between characters", SlidesCaption.pieces("その他のツール", Locale.JAPANESE).size > 1)
    }
}
