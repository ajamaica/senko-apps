package com.usesenko.app.sandbox.offload

import kotlin.math.atan2
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Framework-free maths behind `android-sensors` (kept out of the handler so JVM tests can run it).
 * The rotation helpers reproduce `SensorManager.getRotationMatrixFromVector`, `getRotationMatrix` and
 * the azimuth of `getOrientation`.
 */
internal object SensorMath {
    /** Standard sea-level pressure, `SensorManager.PRESSURE_STANDARD_ATMOSPHERE`. */
    const val STANDARD_PRESSURE_HPA = 1013.25

    /** Altitude in metres for [hpa] under the standard atmosphere (same formula as `SensorManager.getAltitude`). */
    fun pressureAltitude(hpa: Double, seaLevelHpa: Double = STANDARD_PRESSURE_HPA): Double =
        44330.0 * (1.0 - (hpa / seaLevelHpa).pow(1.0 / 5.255))

    /** 3×3 row-major rotation matrix from a rotation vector `[x, y, z(, w)]`. */
    fun rotationMatrixFromVector(v: FloatArray): DoubleArray {
        val q1 = v[0].toDouble()
        val q2 = v[1].toDouble()
        val q3 = v[2].toDouble()
        val q0 = if (v.size >= 4) v[3].toDouble() else (1 - q1 * q1 - q2 * q2 - q3 * q3).let { if (it > 0) sqrt(it) else 0.0 }
        val sq1 = 2 * q1 * q1
        val sq2 = 2 * q2 * q2
        val sq3 = 2 * q3 * q3
        val q1q2 = 2 * q1 * q2
        val q3q0 = 2 * q3 * q0
        val q1q3 = 2 * q1 * q3
        val q2q0 = 2 * q2 * q0
        val q2q3 = 2 * q2 * q3
        val q1q0 = 2 * q1 * q0
        return doubleArrayOf(
            1 - sq2 - sq3, q1q2 - q3q0, q1q3 + q2q0,
            q1q2 + q3q0, 1 - sq1 - sq3, q2q3 - q1q0,
            q1q3 - q2q0, q2q3 + q1q0, 1 - sq1 - sq2,
        )
    }

    /**
     * Rotation matrix from gravity (up vector, m/s²) and the magnetic field (µT), or null when the
     * two are nearly parallel or the phone is in free fall (no usable heading).
     */
    fun rotationMatrix(gravity: DoubleArray, magnetic: DoubleArray): DoubleArray? {
        val (ax, ay, az) = Triple(gravity[0], gravity[1], gravity[2])
        val (ex, ey, ez) = Triple(magnetic[0], magnetic[1], magnetic[2])
        val normA = sqrt(ax * ax + ay * ay + az * az)
        if (normA < 0.1 * 9.81) return null
        var hx = ey * az - ez * ay
        var hy = ez * ax - ex * az
        var hz = ex * ay - ey * ax
        val normH = sqrt(hx * hx + hy * hy + hz * hz)
        if (normH < 0.1) return null
        hx /= normH; hy /= normH; hz /= normH
        val nx = ax / normA
        val ny = ay / normA
        val nz = az / normA
        val mx = ny * hz - nz * hy
        val my = nz * hx - nx * hz
        val mz = nx * hy - ny * hx
        return doubleArrayOf(hx, hy, hz, mx, my, mz, nx, ny, nz)
    }

    /** Magnetic heading of the phone's top edge in [0, 360) from a rotation matrix (`getOrientation` azimuth). */
    fun headingDegrees(r: DoubleArray): Double {
        val deg = Math.toDegrees(atan2(r[1], r[4]))
        return ((deg % 360) + 360) % 360
    }

    /** Running mean and root-mean-square deviation of 3-axis samples. */
    class VectorStats {
        var count = 0
            private set
        private val sum = DoubleArray(3)
        private val sumSq = DoubleArray(3)

        fun add(x: Double, y: Double, z: Double) {
            count++
            sum[0] += x; sum[1] += y; sum[2] += z
            sumSq[0] += x * x; sumSq[1] += y * y; sumSq[2] += z * z
        }

        /** Component-wise mean; null without samples. */
        fun mean(): DoubleArray? = if (count == 0) null else DoubleArray(3) { sum[it] / count }

        /** RMS of the sample magnitudes: sqrt(mean(|v|²)). */
        fun rmsMagnitude(): Double? = if (count == 0) null else sqrt((sumSq[0] + sumSq[1] + sumSq[2]) / count)

        /** RMS distance of the samples from their mean (the moving part of a raw accelerometer signal). */
        fun rmsDeviation(): Double? {
            val m = mean() ?: return null
            val variance = (0 until 3).sumOf { sumSq[it] / count - m[it] * m[it] }
            return sqrt(variance.coerceAtLeast(0.0))
        }
    }
}
