package com.usesenko.app.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OverlayPositionTest {
    @Test fun capturedOffscreenPositionsBecomeReachable() {
        assertEquals(140 to 524, OverlayPosition.constrain(279, 593, 320, 568, 180, 44))
        assertEquals(0 to 0, OverlayPosition.constrain(-40, -46, 320, 568, 180, 44))
        assertEquals(50 to 252, OverlayPosition.constrain(50, 450, 640, 296, 320, 44))
    }

    @Test fun interiorCoordinatesSurviveContentGrowthAndResize() {
        assertEquals(50 to 340, OverlayPosition.constrain(50, 340, 320, 568, 180, 57))
        assertEquals(50 to 239, OverlayPosition.constrain(50, 340, 640, 296, 320, 57))
        assertEquals(0 to 0, OverlayPosition.constrain(Int.MAX_VALUE, Int.MIN_VALUE, 100, 40, 180, 57))
    }

    @Test fun dragBoundsAlwaysContainMeasuredWindow() {
        val random = java.util.Random(7107)
        repeat(10000) {
            val width = 1 + random.nextInt(2000); val height = 1 + random.nextInt(2000)
            val windowWidth = 1 + random.nextInt(width); val windowHeight = 1 + random.nextInt(height)
            val (x, y) = OverlayPosition.constrain(random.nextInt(), random.nextInt(), width, height, windowWidth, windowHeight)
            assertTrue(x >= 0 && y >= 0 && x + windowWidth <= width && y + windowHeight <= height)
        }
    }
}
