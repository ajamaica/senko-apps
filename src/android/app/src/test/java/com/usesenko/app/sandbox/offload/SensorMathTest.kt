package com.usesenko.app.sandbox.offload

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

class SensorMathTest {
    private fun zRotation(deg: Double): FloatArray {
        val half = Math.toRadians(deg) / 2
        return floatArrayOf(0f, 0f, sin(half).toFloat(), cos(half).toFloat())
    }

    @Test fun identityRotationPointsNorth() {
        assertEquals(0.0, SensorMath.headingDegrees(SensorMath.rotationMatrixFromVector(floatArrayOf(0f, 0f, 0f))), 1e-9)
    }

    @Test fun counterClockwiseTurnPointsWest() {
        // Turning the phone 90° counter-clockwise (seen from above) points its top edge west.
        assertEquals(270.0, SensorMath.headingDegrees(SensorMath.rotationMatrixFromVector(zRotation(90.0))), 1e-4)
        assertEquals(90.0, SensorMath.headingDegrees(SensorMath.rotationMatrixFromVector(zRotation(-90.0))), 1e-4)
        assertEquals(180.0, SensorMath.headingDegrees(SensorMath.rotationMatrixFromVector(zRotation(180.0))), 1e-4)
    }

    @Test fun missingScalarComponentIsDerived() {
        val v = zRotation(-45.0)
        val withW = SensorMath.headingDegrees(SensorMath.rotationMatrixFromVector(v))
        val withoutW = SensorMath.headingDegrees(SensorMath.rotationMatrixFromVector(v.copyOf(3)))
        assertEquals(withW, withoutW, 1e-4)
        assertEquals(45.0, withW, 1e-4)
    }

    @Test fun gravityAndMagneticField() {
        // Flat, face up; the field points north (+y) and down into the ground.
        val flatNorth = SensorMath.rotationMatrix(doubleArrayOf(0.0, 0.0, 9.81), doubleArrayOf(0.0, 22.0, -40.0))
        assertEquals(0.0, SensorMath.headingDegrees(flatNorth!!), 1e-9)
        // Same field seen from a phone whose top edge points east: north is now to its left (-x).
        val flatEast = SensorMath.rotationMatrix(doubleArrayOf(0.0, 0.0, 9.81), doubleArrayOf(-22.0, 0.0, -40.0))
        assertEquals(90.0, SensorMath.headingDegrees(flatEast!!), 1e-9)
        assertNull("free fall", SensorMath.rotationMatrix(doubleArrayOf(0.0, 0.0, 0.1), doubleArrayOf(0.0, 22.0, -40.0)))
        assertNull("parallel", SensorMath.rotationMatrix(doubleArrayOf(0.0, 0.0, 9.81), doubleArrayOf(0.0, 0.0, -40.0)))
    }

    @Test fun pressureAltitude() {
        assertEquals(0.0, SensorMath.pressureAltitude(1013.25), 1e-9)
        assertEquals(110.9, SensorMath.pressureAltitude(1000.0), 0.1)
        // Standard-atmosphere altitude, not true altitude: 781.4 hPa reads ~2,139 m.
        assertEquals(2138.6, SensorMath.pressureAltitude(781.4), 0.1)
    }

    @Test fun vectorStats() {
        val s = SensorMath.VectorStats()
        assertNull(s.mean())
        assertNull(s.rmsMagnitude())
        s.add(0.0, 0.0, 9.0)
        s.add(0.0, 0.0, 11.0)
        assertEquals(10.0, s.mean()!![2], 1e-9)
        assertEquals(1.0, s.rmsDeviation()!!, 1e-9)
        assertEquals(sqrt((81.0 + 121.0) / 2), s.rmsMagnitude()!!, 1e-9)
        assertNotNull(s.count)
    }
}
