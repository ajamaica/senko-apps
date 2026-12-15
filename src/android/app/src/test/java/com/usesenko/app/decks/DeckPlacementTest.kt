package com.usesenko.app.decks

import org.junit.Assert.*
import org.junit.Test

class DeckPlacementTest {
    private val r = DeckPlacement::Box
    private fun inside(box: DeckPlacement.Box, x: Double, y: Double, w: Double, h: Double) =
        box.x >= x && box.y >= y && box.x + box.w <= x + w && box.y + box.h <= y + h

    @Test fun emptySlideCentersTheObject() {
        assertEquals(r(380.0,210.0,200.0,120.0),DeckPlacement.rect(200.0,120.0,960.0,540.0,emptyList()))
    }
    // DeckCraft's 16:9 title slide: title and subtitle placeholders fill the middle.
    private val title = r(120.0,88.0,720.0,188.0)
    private val subtitle = r(120.0,284.0,720.0,130.0)
    @Test fun textBoxUsesTheFreeBandAboveTheTitle() {
        val box = DeckPlacement.rect(480.0,48.0,960.0,540.0,listOf(title,subtitle))
        assertEquals(480.0,box.w,0.0); assertEquals(48.0,box.h,0.0)
        assertTrue("$box",inside(box,24.0,24.0,912.0,492.0))
        assertFalse("$box",box.intersects(title)); assertFalse("$box",box.intersects(subtitle))
    }
    @Test fun shapeWithoutAFreeSpotOverlapsAsLittleAsPossible() {
        val box = DeckPlacement.rect(200.0,120.0,960.0,540.0,listOf(title,subtitle))
        assertTrue("$box",inside(box,24.0,24.0,912.0,492.0))
        assertFalse("$box",box.intersects(title))
        assertTrue("$box",box.overlap(subtitle) < 0.25 * 200 * 120)
    }
    @Test fun repeatedInsertsDoNotStackOnTheSameSpot() {
        val first = DeckPlacement.rect(200.0,120.0,960.0,540.0,emptyList())
        assertFalse(DeckPlacement.rect(200.0,120.0,960.0,540.0,listOf(first)).intersects(first))
    }
    @Test fun fullSlideFallsBackToACascadeInsideTheSlide() {
        val full = listOf(r(0.0,0.0,960.0,540.0))
        val one = DeckPlacement.rect(200.0,120.0,960.0,540.0,full)
        val two = DeckPlacement.rect(200.0,120.0,960.0,540.0,full + one)
        assertNotEquals(one.x to one.y,two.x to two.y)
        listOf(one,two).forEach { assertTrue("$it",inside(it,0.0,0.0,960.0,540.0)) }
    }
    @Test fun oversizedRequestsAreClampedToTheSlide() {
        assertEquals(r(24.0,24.0,912.0,492.0),DeckPlacement.rect(2000.0,900.0,960.0,540.0,emptyList()))
    }
}
