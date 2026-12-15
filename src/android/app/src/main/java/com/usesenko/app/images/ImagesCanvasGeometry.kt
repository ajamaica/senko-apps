package com.usesenko.app.images

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

data class ImagesPoint(val x: Double, val y: Double)

/** Axis-aligned rect in document pixels; layers rotate about their own centre. */
data class ImagesRect(val x: Double, val y: Double, val w: Double, val h: Double) {
    val maxX get() = x + w
    val maxY get() = y + h
    val midX get() = x + w / 2
    val midY get() = y + h / 2
    fun offset(dx: Double, dy: Double) = copy(x = x + dx, y = y + dy)
    fun contains(px: Double, py: Double) = px >= x && px <= maxX && py >= y && py <= maxY
}

/** Transform-box handles; declaration order is the order [ImagesCanvasGeometry.handles] returns them in. */
enum class ImagesHandle(val wire: String, internal val ax: Double, internal val ay: Double) {
    TopLeft("topLeft", -1.0, -1.0), Top("top", 0.0, -1.0), TopRight("topRight", 1.0, -1.0), Right("right", 1.0, 0.0),
    BottomRight("bottomRight", 1.0, 1.0), Bottom("bottom", 0.0, 1.0), BottomLeft("bottomLeft", -1.0, 1.0),
    Left("left", -1.0, 0.0), Rotate("rotate", 0.0, 0.0);

    internal val isCorner get() = this == TopLeft || this == TopRight || this == BottomRight || this == BottomLeft
}

/** A snap guide line in document pixels. Vertical lines sit at x = position and run from y [from] to [to]. */
data class ImagesGuide(val vertical: Boolean, val position: Double, val from: Double, val to: Double)

data class ImagesSnap(val dx: Double, val dy: Double, val guides: List<ImagesGuide>)

data class ImagesDrag(val rect: ImagesRect, val angle: Double)

/**
 * Pure canvas geometry shared (via src/shared/images/ui/canvas-geometry-cases.json) with iOS.
 * Document pixels, y down, degrees clockwise about the rect centre; `scale` = screen points per document pixel.
 */
object ImagesCanvasGeometry {
    const val MIN_EDGE_HANDLE_SIDE = 16.0
    const val KNOB_DISTANCE = 24.0
    const val HIT_SLOP = 22.0

    private fun rotate(p: ImagesPoint, degrees: Double, c: ImagesPoint): ImagesPoint {
        val r = degrees * PI / 180
        val s = sin(r)
        val k = cos(r)
        val dx = p.x - c.x
        val dy = p.y - c.y
        return ImagesPoint(c.x + dx * k - dy * s, c.y + dx * s + dy * k)
    }

    fun handles(rect: ImagesRect, angle: Double, scale: Double): List<Pair<ImagesHandle, ImagesPoint>> {
        val sc = if (scale > 0) scale else 1.0
        val c = ImagesPoint(rect.midX, rect.midY)
        val showEdges = min(rect.w, rect.h) * sc >= MIN_EDGE_HANDLE_SIDE
        return ImagesHandle.entries.mapNotNull { h ->
            if (!h.isCorner && h != ImagesHandle.Rotate && !showEdges) return@mapNotNull null
            val local = if (h == ImagesHandle.Rotate) {
                ImagesPoint(rect.midX, rect.y - KNOB_DISTANCE / sc)
            } else {
                ImagesPoint(rect.midX + h.ax * rect.w / 2, rect.midY + h.ay * rect.h / 2)
            }
            h to rotate(local, angle, c)
        }
    }

    fun hit(p: ImagesPoint, rect: ImagesRect, angle: Double, scale: Double): ImagesHandle? {
        val sc = if (scale > 0) scale else 1.0
        val slop = HIT_SLOP / sc
        val local = rotate(p, -angle, ImagesPoint(rect.midX, rect.midY))
        val eps = 1e-9
        val inside = local.x >= rect.x - eps && local.x <= rect.maxX + eps && local.y >= rect.y - eps && local.y <= rect.maxY + eps
        val limit = if (inside) min(slop / 2, min(rect.w, rect.h) / 4) else slop
        fun priority(h: ImagesHandle) = if (h == ImagesHandle.Rotate) 0 else if (h.isCorner) 1 else 2
        var best: ImagesHandle? = null
        var bestD = 0.0
        for ((h, q) in handles(rect, angle, sc)) {
            val d = hypot(p.x - q.x, p.y - q.y)
            if (d > limit) continue
            val b = best
            if (b == null || d < bestD - eps || (abs(d - bestD) <= eps && priority(h) < priority(b))) {
                best = h
                bestD = d
            }
        }
        return best
    }

    /** Whether [p] is inside [rect] turned [angle] degrees about its centre. iOS twin: ImagesCanvasGeometry.contains. */
    fun contains(rect: ImagesRect, angle: Double, p: ImagesPoint): Boolean {
        val local = rotate(p, -angle, ImagesPoint(rect.midX, rect.midY))
        return rect.contains(local.x, local.y)
    }

    /** [handle] null = move. */
    fun drag(handle: ImagesHandle?, from: ImagesPoint, to: ImagesPoint, rect: ImagesRect, angle: Double, lockAspect: Boolean): ImagesDrag {
        val c = ImagesPoint(rect.midX, rect.midY)
        if (handle == null) return ImagesDrag(rect.offset(to.x - from.x, to.y - from.y), angle)
        if (handle == ImagesHandle.Rotate) {
            val a0 = atan2(from.y - c.y, from.x - c.x)
            val a1 = atan2(to.y - c.y, to.x - c.x)
            return ImagesDrag(rect, angle + (a1 - a0) * 180 / PI)
        }
        val lf = rotate(from, -angle, c)
        val lt = rotate(to, -angle, c)
        val dx = lt.x - lf.x
        val dy = lt.y - lf.y
        val w = max(rect.w, 1e-9)
        val h = max(rect.h, 1e-9)
        var nw = if (handle.ax == 0.0) w else max(1.0, w + handle.ax * dx)
        var nh = if (handle.ay == 0.0) h else max(1.0, h + handle.ay * dy)
        if (handle.isCorner && lockAspect) {
            val sw = nw / w
            val sh = nh / h
            val s = max(max(if (abs(ln(sw)) >= abs(ln(sh))) sw else sh, 1 / w), 1 / h)
            nw = w * s
            nh = h * s
        }
        val minX = if (handle.ax > 0) rect.x else if (handle.ax < 0) rect.maxX - nw else rect.x
        val minY = if (handle.ay > 0) rect.y else if (handle.ay < 0) rect.maxY - nh else rect.y
        val world = rotate(ImagesPoint(minX + nw / 2, minY + nh / 2), angle, c)
        return ImagesDrag(ImagesRect(world.x - nw / 2, world.y - nh / 2, nw, nh), angle)
    }

    private class Candidate(val pos: Double, val from: Double, val to: Double)

    fun snap(rect: ImagesRect, canvasW: Double, canvasH: Double, others: List<ImagesRect>, scale: Double, threshold: Double = 6.0): ImagesSnap {
        val sc = if (scale > 0) scale else 1.0
        val limit = threshold / sc
        val xs = mutableListOf(Candidate(0.0, 0.0, canvasH), Candidate(canvasW / 2, 0.0, canvasH), Candidate(canvasW, 0.0, canvasH))
        val ys = mutableListOf(Candidate(0.0, 0.0, canvasW), Candidate(canvasH / 2, 0.0, canvasW), Candidate(canvasH, 0.0, canvasW))
        for (o in others) {
            for (x in listOf(o.x, o.midX, o.maxX)) xs += Candidate(x, o.y, o.maxY)
            for (y in listOf(o.y, o.midY, o.maxY)) ys += Candidate(y, o.x, o.maxX)
        }
        fun best(points: List<Double>, cands: List<Candidate>): Pair<Double, Candidate>? {
            var out: Pair<Double, Candidate>? = null
            var bestDiff = Double.POSITIVE_INFINITY
            for (p in points) for (cand in cands) {
                val d = abs(cand.pos - p)
                if (d <= limit && d < bestDiff) {
                    bestDiff = d
                    out = (cand.pos - p) to cand
                }
            }
            return out
        }
        val bx = best(listOf(rect.x, rect.midX, rect.maxX), xs)
        val by = best(listOf(rect.y, rect.midY, rect.maxY), ys)
        val dx = bx?.first ?: 0.0
        val dy = by?.first ?: 0.0
        val moved = rect.offset(dx, dy)
        val guides = mutableListOf<ImagesGuide>()
        bx?.let { guides += ImagesGuide(true, it.second.pos, min(moved.y, it.second.from), max(moved.maxY, it.second.to)) }
        by?.let { guides += ImagesGuide(false, it.second.pos, min(moved.x, it.second.from), max(moved.maxX, it.second.to)) }
        return ImagesSnap(dx, dy, guides)
    }

    fun crop(rect: ImagesRect, canvasW: Double, canvasH: Double, aspect: Double?, angle: Double, slide: Boolean = false): ImagesRect {
        if ((aspect == null || aspect <= 0) && angle == 0.0 && !slide) {
            // Free crop on an unrotated canvas: clip each axis to the canvas, never rescale.
            fun clip(lo: Double, hi: Double, limit: Double): Pair<Double, Double> {
                val size = max(1.0, min(hi, limit) - max(lo, 0.0))
                return max(0.0, min(max(lo, 0.0), limit - size)) to size
            }
            val (x, w) = clip(rect.x, rect.maxX, canvasW)
            val (y, h) = clip(rect.y, rect.maxY, canvasH)
            return ImagesRect(x, y, w, h)
        }
        var w = max(1.0, rect.w)
        var h = max(1.0, rect.h)
        val centre = ImagesPoint(rect.midX, rect.midY)
        if (aspect != null && aspect > 0) {
            if (w / h > aspect) w = h * aspect else h = w / aspect
            val up = max(max(1.0, 1 / w), 1 / h)
            w *= up
            h *= up
        }
        val r = angle * PI / 180
        val k = abs(cos(r))
        val s = abs(sin(r))
        var hx = (w * k + h * s) / 2
        var hy = (w * s + h * k) / 2
        val shrink = min(min(1.0, (canvasW / 2) / hx), (canvasH / 2) / hy)
        w *= shrink; h *= shrink; hx *= shrink; hy *= shrink
        val cx = min(max(centre.x, hx), canvasW - hx)
        val cy = min(max(centre.y, hy), canvasH - hy)
        return ImagesRect(cx - w / 2, cy - h / 2, w, h)
    }

    /** Same 6-number order as [ImageTransformTarget.matrix] (what `edit.transform` expects). */
    fun matrix(from: ImagesRect, to: ImagesRect, angle: Double): List<Double> {
        val sx = to.w / max(from.w, 1e-9)
        val sy = to.h / max(from.h, 1e-9)
        return ImageTransformTarget.matrix(to.midX - from.midX, to.midY - from.midY, sx, sy, angle, VectorPoint(from.midX, from.midY))
    }
}
