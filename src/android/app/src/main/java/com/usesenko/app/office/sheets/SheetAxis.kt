package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetSizeRun

/**
 * One axis of a sheet (rows or columns) in points: where each line starts and which line holds
 * an offset, from `SS_LAYOUT`'s sparse runs over a default size. Both lookups are a binary search
 * over the runs, so a 1,048,576-row sheet costs nothing until it has thousands of custom sizes.
 * Hidden lines are 0 points. Offsets are Doubles: a million rows at 400% overflow a Float's precision.
 */
class SheetAxis(val defaultSize: Double, runs: List<SheetSizeRun>, val count: Int) {
    private val starts: IntArray
    private val ends: IntArray
    private val sizes: DoubleArray

    /** The offset where each run starts. */
    private val offsets: DoubleArray

    init {
        // Sorted, clipped to the axis and without overlaps (the engine never sends overlaps; this keeps the search sound).
        val clean = runs.filter { it.count > 0 && it.start in 0 until count }.sortedBy { it.start }
        val kept = ArrayList<SheetSizeRun>(clean.size)
        var next = 0
        for (run in clean) {
            val start = maxOf(run.start, next)
            val end = minOf(run.start + run.count, count)
            if (end <= start) continue
            kept += SheetSizeRun(start, end - start, run.size, run.hidden)
            next = end
        }
        starts = IntArray(kept.size) { kept[it].start }
        ends = IntArray(kept.size) { kept[it].start + kept[it].count }
        sizes = DoubleArray(kept.size) { if (kept[it].hidden) 0.0 else maxOf(0.0, kept[it].size) }
        offsets = DoubleArray(kept.size)
        var offset = 0.0
        var line = 0
        for (i in kept.indices) {
            offset += (starts[i] - line) * defaultSize
            offsets[i] = offset
            offset += (ends[i] - starts[i]) * sizes[i]
            line = ends[i]
        }
    }

    /** The whole axis, in points. */
    val total: Double get() = offset(count)

    /** The last run starting at or before [index], or -1. */
    private fun runAtOrBefore(index: Int): Int {
        var lo = 0
        var hi = starts.size - 1
        var found = -1
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            if (starts[mid] <= index) {
                found = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return found
    }

    /** Where line [index] starts (0 ≤ index ≤ count). */
    fun offset(index: Int): Double {
        val i = index.coerceIn(0, count)
        val k = runAtOrBefore(i)
        if (k < 0) return i * defaultSize
        if (i < ends[k]) return offsets[k] + (i - starts[k]) * sizes[k]
        return offsets[k] + (ends[k] - starts[k]) * sizes[k] + (i - ends[k]) * defaultSize
    }

    fun size(index: Int): Double {
        val k = runAtOrBefore(index)
        return if (k >= 0 && index < ends[k]) sizes[k] else defaultSize
    }

    /** The line under [position] (clamped to the axis); a hidden line is never returned while a shown one holds it. */
    fun indexAt(position: Double): Int {
        if (position <= 0) return firstShown(0)
        if (position >= total) return lastShown()
        // The last run starting at or before position.
        var lo = 0
        var hi = offsets.size - 1
        var k = -1
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            if (offsets[mid] <= position) {
                k = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        val index = if (k < 0) {
            (position / defaultSize).toInt()
        } else {
            val runEnd = offsets[k] + (ends[k] - starts[k]) * sizes[k]
            if (position < runEnd && sizes[k] > 0) starts[k] + ((position - offsets[k]) / sizes[k]).toInt()
            else ends[k] + ((position - runEnd) / defaultSize).toInt()
        }
        return firstShown(index.coerceIn(0, count - 1))
    }

    /** [index], or the next line that isn't hidden (the last line when none is). */
    private fun firstShown(index: Int): Int {
        var i = index
        while (i < count - 1 && size(i) <= 0.0) {
            val k = runAtOrBefore(i)
            i = if (k >= 0 && i < ends[k]) ends[k] else i + 1
        }
        return i.coerceAtMost(count - 1)
    }

    private fun lastShown(): Int {
        var i = count - 1
        while (i > 0 && size(i) <= 0.0) i--
        return i
    }

    /** The next shown line after [index] in [step]'s direction (±1), or [index] at the edge. */
    fun step(index: Int, step: Int): Int {
        var i = index + step
        while (i in 0 until count) {
            if (size(i) > 0.0) return i
            i += step
        }
        return index
    }

    companion object {
        const val MAX_ROWS = 1_048_576
        const val MAX_COLS = 16_384
    }
}
