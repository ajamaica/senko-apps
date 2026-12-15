package com.usesenko.app.ui.camera

import java.util.Locale
import kotlin.math.max
import kotlin.math.sqrt

/** World-space position in meters. */
internal data class Vec3(val x: Float, val y: Float, val z: Float) {
    val isFinite get() = x.isFinite() && y.isFinite() && z.isFinite()
    fun distance(other: Vec3): Double {
        val dx = (x - other.x).toDouble(); val dy = (y - other.y).toDouble(); val dz = (z - other.z).toDouble()
        return sqrt(dx * dx + dy * dy + dz * dz)
    }
}

/** World-space points grouped into polylines like the Measure app. Immutable so Compose state stays simple. */
internal data class CameraARRuler(
    val lines: List<List<Vec3>> = emptyList(),
    /** Whether the next point extends the last line instead of starting a new one. */
    val isDrawing: Boolean = false,
) {
    val activeEnd: Vec3? get() = if (isDrawing) lines.lastOrNull()?.lastOrNull() else null
    val segmentCount: Int get() = lines.sumOf { max(0, it.size - 1) }
    val isEmpty: Boolean get() = lines.isEmpty()

    fun add(point: Vec3): CameraARRuler {
        if (!point.isFinite) return this
        val snapped = snapped(point)
        val last = lines.lastOrNull()
        if (isDrawing && last != null) {
            // A second tap on the same spot is ignored.
            if (last.last().distance(snapped) < SNAP_DISTANCE) return this
            return copy(lines = lines.dropLast(1) + listOf(last + snapped))
        }
        return copy(lines = lines + listOf(listOf(snapped)), isDrawing = true)
    }

    /** Ends the current line; a single dangling point is discarded. */
    fun finishLine(): CameraARRuler {
        if (!isDrawing) return this
        val trimmed = if ((lines.lastOrNull()?.size ?: 0) < 2) lines.dropLast(1) else lines
        return CameraARRuler(trimmed, isDrawing = false)
    }

    fun undo(): CameraARRuler {
        val line = lines.lastOrNull() ?: return this
        val shorter = line.dropLast(1)
        return if (shorter.isEmpty()) CameraARRuler(lines.dropLast(1), isDrawing = false)
        else CameraARRuler(lines.dropLast(1) + listOf(shorter), isDrawing = true)
    }

    fun reset() = CameraARRuler()

    /** Snaps to an existing endpoint so lines can share corners. */
    fun snapped(point: Vec3): Vec3 {
        val nearest = lines.flatMap { listOf(it.first(), it.last()) }.minByOrNull { it.distance(point) }
        return if (nearest != null && nearest.distance(point) < SNAP_DISTANCE) nearest else point
    }

    /** Plain-language summary for the task draft. */
    fun summary(metric: Boolean, locale: Locale = Locale.getDefault()): String? {
        val measured = lines.filter { it.size > 1 }
        if (measured.isEmpty()) return null
        return measured.mapIndexed { index, line ->
            val total = format(length(line), metric, locale)
            if (line.size <= 2) "Line ${index + 1}: $total"
            else "Line ${index + 1}: ${line.zipWithNext { a, b -> format(a.distance(b), metric, locale) }.joinToString(" + ")} = $total"
        }.joinToString("\n")
    }

    companion object {
        const val SNAP_DISTANCE = 0.015

        fun length(line: List<Vec3>): Double = line.zipWithNext { a, b -> a.distance(b) }.sum()

        /** Centimeters below a meter, else meters; inches below a yard, else feet. */
        fun format(meters: Double, metric: Boolean, locale: Locale = Locale.getDefault()): String = when {
            metric && meters < 1 -> String.format(locale, "%.1f cm", meters * 100)
            metric -> String.format(locale, "%.2f m", meters)
            meters < 0.9144 -> String.format(locale, "%.1f in", meters / 0.0254)
            else -> String.format(locale, "%.2f ft", meters / 0.3048)
        }
    }
}
