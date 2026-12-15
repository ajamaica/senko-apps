package com.usesenko.app.ui.camera

import org.junit.Assert.*
import org.junit.Test
import java.util.Locale

class CameraARRulerTest {
    private fun v(x: Float, y: Float, z: Float = 0f) = Vec3(x, y, z)

    @Test fun buildsSnappedPolylines() {
        var ruler = CameraARRuler().add(v(0f, 0f))
        assertEquals(v(0f, 0f), ruler.activeEnd)
        ruler = ruler.add(v(0.3f, 0f))
        ruler = ruler.add(v(0.3f, 0.004f)) // A second tap on the same spot is ignored.
        ruler = ruler.add(v(0.3f, 0.4f))
        assertEquals(2, ruler.segmentCount)
        assertEquals(0.7, CameraARRuler.length(ruler.lines[0]), 0.0001)
        ruler = ruler.finishLine()
        assertNull(ruler.activeEnd)
        ruler = ruler.add(v(0.005f, 0.005f)) // Snaps onto the first line's start.
        assertEquals(listOf(v(0f, 0f)), ruler.lines[1])
        ruler = ruler.finishLine()
        assertEquals("A single point is not a measurement", 1, ruler.lines.size)
        ruler = ruler.undo()
        assertEquals(v(0.3f, 0f), ruler.activeEnd)
        ruler = ruler.add(v(Float.NaN, 0f))
        assertEquals(1, ruler.segmentCount)
        ruler = ruler.reset()
        assertTrue(ruler.isEmpty)
        assertNull(ruler.summary(metric = true))
    }

    @Test fun formatsForLocaleAndSystem() {
        val us = Locale.US
        assertEquals("23.4 cm", CameraARRuler.format(0.234, metric = true, locale = us))
        assertEquals("1.50 m", CameraARRuler.format(1.5, metric = true, locale = us))
        assertEquals("10.0 in", CameraARRuler.format(0.254, metric = false, locale = us))
        assertEquals("5.00 ft", CameraARRuler.format(1.524, metric = false, locale = us))
        val ruler = listOf(v(0f, 0f), v(0.1f, 0f), v(0.1f, 0.2f)).fold(CameraARRuler()) { r, point -> r.add(point) }
        assertEquals("Line 1: 10.0 cm + 20.0 cm = 30.0 cm", ruler.summary(metric = true, locale = us))
        assertEquals("23,4 cm", CameraARRuler.format(0.234, metric = true, locale = Locale.GERMANY))
    }
}
