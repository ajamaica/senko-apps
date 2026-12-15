package com.usesenko.app.decks

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong

/**
 * Where a new text box or shape goes: the spot that covers the least of what is already on the slide
 * (placeholders included), closest to the slide centre. A slide covered everywhere falls back to a
 * cascade from the centre so repeated inserts stay visible. Mirrors DeckPlacement.swift; slide points.
 */
object DeckPlacement {
    private const val MARGIN = 24.0
    private const val STEP = 24.0
    private const val GAP = 8.0

    data class Box(val x: Double, val y: Double, val w: Double, val h: Double) {
        fun overlap(o: Box): Double = max(0.0, min(x + w, o.x + o.w) - max(x, o.x)) * max(0.0, min(y + h, o.y + o.h) - max(y, o.y))
        fun intersects(o: Box) = overlap(o) > 0.0
    }

    fun rect(width: Double, height: Double, slideWidth: Double, slideHeight: Double, occupied: List<Box>): Box {
        val w = min(width, slideWidth - 2 * MARGIN)
        val h = min(height, slideHeight - 2 * MARGIN)
        val cx = ((slideWidth - w) / 2).roundToLong().toDouble()
        val cy = ((slideHeight - h) / 2).roundToLong().toDouble()
        // Steps out from the centre plus both edges, so narrow bands beside placeholders are reachable.
        fun offsets(centre: Double, length: Double, total: Double): List<Double> {
            val low = MARGIN
            val high = total - MARGIN - length
            if (high <= low) return listOf(max(0.0, centre))
            val count = ceil((high - low) / STEP).toInt()
            return ((-count..count).map { centre + it * STEP }.filter { it in low..high } + listOf(low, high)).distinct()
        }
        val blocked = occupied.map { Box(it.x - GAP, it.y - GAP, it.w + 2 * GAP, it.h + 2 * GAP) }
        val best = offsets(cy, h, slideHeight).flatMap { y -> offsets(cx, w, slideWidth).map { Box(it, y, w, h) } }
            .minWithOrNull(compareBy<Box>({ c -> blocked.sumOf { c.overlap(it) } }, { (it.x - cx) * (it.x - cx) + (it.y - cy) * (it.y - cy) }, { it.y }, { it.x }))
        if (best != null && blocked.sumOf { best.overlap(it) } < w * h) return best
        val shift = (occupied.size % 6) * STEP
        return Box(min(cx + shift, slideWidth - w), min(cy + shift, slideHeight - h), w, h)
    }

    /** Boxes of every object on the current slide, from the engine state's `slide.shapes[].box`. */
    fun occupied(state: JSONObject): List<Box> {
        val shapes = state.optJSONObject("slide")?.optJSONArray("shapes") ?: return emptyList()
        return (0 until shapes.length()).mapNotNull { i ->
            val box = shapes.optJSONObject(i)?.optJSONArray("box")
            if (box == null || box.length() != 4) null else Box(box.optDouble(0), box.optDouble(1), box.optDouble(2), box.optDouble(3))
        }
    }

    /** The `rect` parameter for an insert command on the current slide. */
    fun parameter(width: Double, height: Double, state: JSONObject): JSONArray {
        val size = state.optJSONObject("document")?.optJSONArray("slideSize")
        val sw = size?.optDouble(0)?.takeIf { it > 0 } ?: 960.0
        val sh = size?.optDouble(1)?.takeIf { it > 0 } ?: 540.0
        val box = rect(width, height, sw, sh, occupied(state))
        return JSONArray(listOf(box.x, box.y, box.w, box.h))
    }
}
