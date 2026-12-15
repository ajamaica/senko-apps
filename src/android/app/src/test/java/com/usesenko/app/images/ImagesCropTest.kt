package com.usesenko.app.images

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/** Crop's draft rules (iOS twin: the Crop tests in ImagesTests.swift): pure, no engine. */
class ImagesCropTest {
    private val w = 400
    private val h = 300

    @Test fun theDraftOpensOnTheWholeCanvasAndThereIsNothingToApplyThere() {
        val draft = ImagesCrop.fresh(w, h)
        assertEquals(ImagesRect(0.0, 0.0, 400.0, 300.0), draft.rect)
        assertEquals("free", draft.aspectKey)
        assertFalse(ImagesCrop.dirty(draft, w, h))
        assertFalse(ImagesCrop.canApply(draft, w, h))
    }

    @Test fun squareAspectFramesTheShorterSide() {
        val draft = ImagesCrop.setAspect(ImagesCrop.fresh(w, h), "1x1", w, h)
        assertEquals(1.0, draft.aspect)
        assertEquals(300.0, draft.rect.w, 1e-9); assertEquals(300.0, draft.rect.h, 1e-9)
        assertTrue(ImagesCrop.canApply(draft, w, h))
        // Original is the canvas's own ratio.
        val original = ImagesCrop.setAspect(draft, "original", w, h)
        assertEquals(400.0 / 300.0, original.aspect!!, 1e-9)
        assertEquals("original", original.aspectKey)
        // Free lets go of the ratio.
        assertEquals(null, ImagesCrop.setAspect(original, "free", w, h).aspect)
    }

    @Test fun straightenShrinksTheFrameAndGoingBackToZeroGivesTheSizeBack() {
        val start = ImagesCrop.fresh(w, h)
        val turned = ImagesCrop.setAngle(start, 10.0, w, h)
        assertEquals(10.0, turned.angle, 0.0)
        assertTrue(turned.rect.w < w && turned.rect.h < h)
        assertInside(turned.rect, 10.0)
        val more = ImagesCrop.setAngle(turned, 25.0, w, h)
        assertTrue(more.rect.w < turned.rect.w)
        // Each angle fits from the frame the user last set, not from the shrunk one.
        val back = ImagesCrop.setAngle(more, 0.0, w, h)
        assertEquals(ImagesRect(0.0, 0.0, 400.0, 300.0), back.rect)
        assertFalse(ImagesCrop.dirty(back, w, h))
        // The angle is clamped to ±45.
        assertEquals(45.0, ImagesCrop.setAngle(start, 80.0, w, h).angle, 0.0)
        assertEquals(-45.0, ImagesCrop.setAngle(start, -80.0, w, h).angle, 0.0)
    }

    @Test fun aDragOrAspectPickSetsTheBaseStraightenFitsFrom() {
        val moved = ImagesCrop.setRect(ImagesCrop.fresh(w, h), ImagesRect(50.0, 40.0, 200.0, 100.0), w, h, slide = false)
        assertEquals(moved.rect, moved.base)
        val turned = ImagesCrop.setAngle(moved, 12.0, w, h)
        assertEquals(moved.base, turned.base)
        assertEquals(200.0, turned.rect.w, 1e-6); assertEquals(100.0, turned.rect.h, 1e-6)
        assertInside(turned.rect, 12.0)
    }

    @Test fun applyingAnUnrotatedFrameRoundsBothEdgesAndStaysOnTheCanvas() {
        val draft = ImagesCrop.fresh(w, h).copy(rect = ImagesRect(10.4, 20.6, 100.5, 50.2))
        val f = ImagesCrop.frame(draft, w, h)!!
        assertEquals(10, f.x); assertEquals(21, f.y)
        // 10.4+100.5 = 110.9 -> 111, 20.6+50.2 = 70.8 -> 71
        assertEquals(101, f.width); assertEquals(50, f.height)
        val edge = ImagesCrop.fresh(w, h).copy(rect = ImagesRect(399.6, 299.7, 5.0, 5.0))
        val e = ImagesCrop.frame(edge, w, h)!!
        assertTrue(e.x + e.width <= w && e.y + e.height <= h && e.width >= 1 && e.height >= 1)
        assertEquals(0.0, e.angle, 0.0)
    }

    @Test fun aRoundedStraightenedFrameNeverLeavesTheCanvas() {
        // The pre-rounding frame is inside; rounding may push a corner out, so the centre is re-clamped.
        var checked = 0
        for (angle in listOf(-45.0, -33.3, -10.0, -0.1, 0.1, 3.7, 10.0, 22.5, 44.9, 45.0)) {
            for (rect in listOf(ImagesRect(0.0, 0.0, 400.0, 300.0), ImagesRect(250.0, 180.0, 160.0, 140.0), ImagesRect(-5.0, -5.0, 333.3, 111.1),
                ImagesRect(120.2, 80.7, 99.9, 99.9), ImagesRect(300.0, 0.0, 100.0, 300.0))) {
                for (aspect in listOf(null, 1.0, 16.0 / 9)) {
                    val key = if (aspect == null) "free" else if (aspect == 1.0) "1x1" else "16x9"
                    var draft = ImagesCrop.setAspect(ImagesCrop.fresh(w, h), key, w, h)
                    draft = ImagesCrop.setRect(draft, rect, w, h, slide = false)
                    draft = ImagesCrop.setAngle(draft, angle, w, h)
                    val f = ImagesCrop.frame(draft, w, h)
                    assertNotNull("angle $angle rect $rect", f)
                    f!!
                    assertTrue(f.width >= 1 && f.height >= 1)
                    assertInside(ImagesRect(f.x.toDouble(), f.y.toDouble(), f.width.toDouble(), f.height.toDouble()), angle, tolerance = -ImagesCrop.MARGIN + 1e-6, message = "angle $angle rect $rect aspect $aspect")
                    checked++
                }
            }
        }
        assertTrue(checked > 100)
    }

    @Test fun nothingToApplyForTheUntouchedCanvasOrAnEmptyFrame() {
        assertEquals(null, ImagesCrop.frame(ImagesCrop.fresh(w, h), w, h))
    }

    @Test fun aShrunkStraightenedFrameKeepsItsAspect() {
        for ((key, ratio) in listOf("16x9" to 16.0 / 9, "3x2" to 1.5, "4x3" to 4.0 / 3)) {
            for (angle in listOf(5.0, 17.3, -30.0, 44.0)) {
                var d = ImagesCrop.setAspect(ImagesCrop.fresh(w, h), key, w, h)
                d = ImagesCrop.setAngle(d, angle, w, h)
                val f = ImagesCrop.frame(d, w, h)!!
                // Within a pixel of the ratio on the short side (rounding), never the drift of shrinking both sides.
                assertEquals("$key $angle", ratio, f.width.toDouble() / f.height, ratio / minOf(f.width, f.height) * 1.5)
            }
        }
    }

    private fun assertInside(rect: ImagesRect, angle: Double, tolerance: Double = 1e-6, message: String = "") {
        for (p in moveCorners(rect, angle)) {
            assertTrue("$message corner ${p.x},${p.y}", p.x >= -tolerance && p.x <= w + tolerance && p.y >= -tolerance && p.y <= h + tolerance)
        }
    }

    private fun moveCorners(rect: ImagesRect, angle: Double): List<ImagesPoint> {
        val r = Math.toRadians(angle); val c = cos(r); val s = sin(r)
        return listOf(rect.x to rect.y, rect.maxX to rect.y, rect.maxX to rect.maxY, rect.x to rect.maxY).map { (x, y) ->
            val dx = x - rect.midX; val dy = y - rect.midY
            ImagesPoint(rect.midX + dx * c - dy * s, rect.midY + dx * s + dy * c)
        }
    }
}
