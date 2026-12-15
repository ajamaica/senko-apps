package com.usesenko.app.ui.components

import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import org.junit.Assert.assertEquals
import org.junit.Test

class MenuPlacementTest {
    private val window = IntSize(1000, 2000)
    private val menu = IntSize(300, 400)
    private val anchor = IntRect(left = 400, top = 500, right = 600, bottom = 560)

    private fun place(
        alignEnd: Boolean = false,
        direction: LayoutDirection = LayoutDirection.Ltr,
        displacement: IntOffset = IntOffset.Zero,
        anchorBounds: IntRect = anchor,
        content: IntSize = menu,
        windowSize: IntSize = window,
        placement: SenkoMenuPlacement = SenkoMenuPlacement.Anchored,
        margin: Int = 0,
    ) = MenuPlacement(displacement, alignEnd, placement, margin).calculatePosition(anchorBounds, windowSize, direction, content)

    @Test fun startAlignmentFollowsTheLayoutDirection() {
        assertEquals(400, place().x)
        assertEquals(300, place(direction = LayoutDirection.Rtl).x)
    }

    @Test fun endAlignmentFollowsTheLayoutDirection() {
        assertEquals(300, place(alignEnd = true).x)
        assertEquals(400, place(alignEnd = true, direction = LayoutDirection.Rtl).x)
    }

    @Test fun displacementMovesTheMenuAwayFromTheAnchor() {
        val placed = place(displacement = IntOffset(20, 30))
        assertEquals(IntOffset(420, 590), placed)
    }

    @Test fun opensBelowWhenItFitsExactly() {
        val anchorAtFit = IntRect(400, 1500, 600, 1600)
        assertEquals(1600, place(anchorBounds = anchorAtFit).y)
    }

    @Test fun flipsAboveTheAnchorWhenOnlyThatFits() {
        val low = IntRect(400, 1700, 600, 1760)
        assertEquals(1300, place(anchorBounds = low).y)
        assertEquals(1270, place(anchorBounds = low, displacement = IntOffset(0, 30)).y)
    }

    @Test fun menuThatFitsNeitherSideStaysInsideTheWindow() {
        val tall = IntSize(300, 1500)
        val middle = IntRect(400, 900, 600, 960)
        assertEquals(500, place(anchorBounds = middle, content = tall).y)
    }

    @Test fun menuTallerThanTheWindowStartsAtTheTop() {
        assertEquals(0, place(content = IntSize(300, 2600)).y)
    }

    @Test fun horizontalPositionIsClampedToTheWindow() {
        val edge = IntRect(900, 500, 990, 560)
        assertEquals(700, place(anchorBounds = edge).x)
        val leftEdge = IntRect(10, 500, 100, 560)
        assertEquals(0, place(alignEnd = true, anchorBounds = leftEdge).x)
        assertEquals(0, place(content = IntSize(1400, 400)).x)
    }

    @Test fun theSideDisplacementMirrorsInRightToLeft() {
        // A submenu beside its row: toward the row's end in both directions.
        assertEquals(500, place(displacement = IntOffset(100, 0)).x)
        assertEquals(200, place(direction = LayoutDirection.Rtl, displacement = IntOffset(100, 0)).x)
    }

    @Test fun aSubmenuFlippedAboveEndsAtItsRowsBottom() {
        // Arrange ▸: shifted up by the row's height (60) to start at the row's top; opened above, its bottom meets the
        // row's bottom (Material's rule), in both directions.
        val row = IntRect(400, 1700, 600, 1760)
        val up = IntOffset(200, -60)
        assertEquals(IntOffset(600, 1360), place(anchorBounds = row, displacement = up))
        // Right-to-left: beside the row's left edge (its end there), the menu's right edge at 400.
        assertEquals(IntOffset(100, 1360), place(anchorBounds = row, displacement = up, direction = LayoutDirection.Rtl))
        // Opened below, it starts at the row's top.
        assertEquals(500, place(anchorBounds = anchor, displacement = IntOffset(200, -60)).y)
    }

    @Test fun insideMarginCentresOnAPressNearTheMiddleOfAShortWindow() {
        // A press point (no size) in an 850 tall window, the menu 500 tall, margin 100: neither below (900 > 750) nor above
        // (−100 < 100) fits inside the margin, so the menu centres on the press; the anchored rule clamps it to the foot.
        val press = IntRect(400, 400, 400, 400)
        val short = IntSize(1000, 850)
        val tall = IntSize(300, 500)
        assertEquals(150, place(anchorBounds = press, content = tall, windowSize = short, placement = SenkoMenuPlacement.InsideMargin, margin = 100).y)
        assertEquals(350, place(anchorBounds = press, content = tall, windowSize = short).y)
    }

    @Test fun insideMarginKeepsBelowThenAboveFirst() {
        val near = IntRect(400, 300, 400, 300)
        assertEquals(300, place(anchorBounds = near, placement = SenkoMenuPlacement.InsideMargin, margin = 100).y)
        val low = IntRect(400, 1700, 400, 1700)
        assertEquals(1300, place(anchorBounds = low, placement = SenkoMenuPlacement.InsideMargin, margin = 100).y)
    }

    @Test fun insideMarginFallsToTheWindowsFootNearTheBottom() {
        // Near the bottom of a short window: below, above and centred all cross a margin; the foot (900 − 300 − 100) fits.
        val press = IntRect(400, 700, 400, 700)
        val short = IntSize(1000, 900)
        val menu = IntSize(300, 300)
        // above = 400 fits (>= 100, 700 <= 800): Material keeps above first.
        assertEquals(400, place(anchorBounds = press, content = menu, windowSize = short, placement = SenkoMenuPlacement.InsideMargin, margin = 100).y)
        val tall = IntSize(300, 650)
        // below 700+650 > 800, above 50 < 100, centred 375+650 > 800, foot 900−650−100 = 150 fits.
        assertEquals(150, place(anchorBounds = press, content = tall, windowSize = short, placement = SenkoMenuPlacement.InsideMargin, margin = 100).y)
    }
}
