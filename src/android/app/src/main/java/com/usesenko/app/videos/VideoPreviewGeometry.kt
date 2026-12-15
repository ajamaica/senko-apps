package com.usesenko.app.videos

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round

/**
 * A 2-D affine transform as the adapter's `overlays` op writes it, `[a, b, c, d, tx, ty]`:
 * x' = a·x + c·y + tx, y' = b·x + d·y + ty.
 */
data class VideoAffine(val a: Double, val b: Double, val c: Double, val d: Double, val tx: Double, val ty: Double) {
    /** Reads the 6-number array; anything shorter is the identity. */
    constructor(json: List<Double>) : this(
        at(json, 0, 1.0), at(json, 1, 0.0), at(json, 2, 0.0), at(json, 3, 1.0), at(json, 4, 0.0), at(json, 5, 0.0),
    )

    fun apply(p: Offset): Offset {
        val x = p.x.toDouble()
        val y = p.y.toDouble()
        return Offset((a * x + c * y + tx).toFloat(), (b * x + d * y + ty).toFloat())
    }

    /** The linear part only (no translation), for deltas. */
    fun applyVector(p: Offset): Offset {
        val x = p.x.toDouble()
        val y = p.y.toDouble()
        return Offset((a * x + c * y).toFloat(), (b * x + d * y).toFloat())
    }

    /** Null when the matrix is singular (a zero scale). */
    fun inverted(): VideoAffine? {
        val det = a * d - b * c
        if (abs(det) < 1e-12 || !det.isFinite()) return null
        val ia = d / det
        val ib = -b / det
        val ic = -c / det
        val id = a / det
        return VideoAffine(ia, ib, ic, id, -(ia * tx + ic * ty), -(ib * tx + id * ty))
    }

    companion object {
        val Identity = VideoAffine(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)

        private fun at(json: List<Double>, i: Int, identity: Double) = if (json.size >= 6) json[i] else identity
    }
}

/** On-preview transform handles, in the order [VideoPreviewGeometry.handles] lists them. */
enum class VideoHandle(val wire: String) {
    TopLeft("topLeft"), TopRight("topRight"), BottomRight("bottomRight"), BottomLeft("bottomLeft"), Rotate("rotate"),
}

/** A snap guide line in view space. */
sealed class VideoGuide {
    data class Vertical(val x: Double) : VideoGuide()
    data class Horizontal(val y: Double) : VideoGuide()
}

data class VideoSnap(val delta: Offset, val guides: List<VideoGuide>)

/**
 * Pure preview geometry for on-preview handles: picture fit, view ↔ sequence mapping, hit testing, handle placement,
 * move snapping and the move/scale/rotate values a drag produces. Shared with iOS (VideoPreviewGeometry.swift) through
 * src/shared/videos/ui/preview-geometry-cases.json. View space is dp/px on screen, sequence space is frame pixels, y down,
 * degrees clockwise. Scale and rotation turn about the item's `pivot` (where its anchor lands), never the quad centre.
 * Math runs in Double; Compose's Float types are only the boundary.
 */
object VideoPreviewGeometry {
    const val HIT_SLOP = 22.0
    const val KNOB_DISTANCE = 24.0
    const val MIN_HANDLE_SPACING = 24.0
    const val SNAP_THRESHOLD = 6.0
    const val TITLE_SAFE_INSET = 0.1
    const val RIGHT_ANGLE_SNAP = 3.0
    const val MIN_SCALE = 1.0
    const val MAX_SCALE = 10000.0

    private data class P(val x: Double, val y: Double) {
        operator fun plus(o: P) = P(x + o.x, y + o.y)
        operator fun minus(o: P) = P(x - o.x, y - o.y)
        operator fun times(k: Double) = P(x * k, y * k)
        val length get() = hypot(x, y)
        fun scaledTo(l: Double) = P(x / length * l, y / length * l)
        fun offset() = Offset(x.toFloat(), y.toFloat())
    }

    private fun Offset.p() = P(x.toDouble(), y.toDouble())

    // Picture mapping

    private fun fitScale(view: Size, frame: Size): Double {
        // `> 0` also rejects NaN (Size.Unspecified), so a size that is not laid out yet maps nothing.
        if (!(frame.width > 0f && frame.height > 0f && view.width > 0f && view.height > 0f)) return 0.0
        return min(view.width.toDouble() / frame.width, view.height.toDouble() / frame.height)
    }

    private fun picture(view: Size, frame: Size): DoubleArray {
        val s = fitScale(view, frame)
        if (s <= 0) return doubleArrayOf(0.0, 0.0, 0.0, 0.0)
        val w = frame.width * s
        val h = frame.height * s
        return doubleArrayOf((view.width - w) / 2, (view.height - h) / 2, w, h)
    }

    /** The frame aspect-fit and centred in the view; [Rect.Zero] until both sizes are laid out. */
    fun pictureRect(view: Size, frame: Size): Rect {
        val (x, y, w, h) = picture(view, frame)
        return Rect(x.toFloat(), y.toFloat(), (x + w).toFloat(), (y + h).toFloat())
    }

    fun toView(seq: Offset, view: Size, frame: Size): Offset {
        val s = fitScale(view, frame)
        val r = picture(view, frame)
        return Offset((r[0] + seq.x * s).toFloat(), (r[1] + seq.y * s).toFloat())
    }

    /** Null outside the picture (in the letterbox / pillarbox bars). */
    fun toSequence(p: Offset, view: Size, frame: Size): Offset? {
        val s = fitScale(view, frame)
        val (x, y, w, h) = picture(view, frame)
        if (s <= 0 || p.x < x || p.x > x + w || p.y < y || p.y > y + h) return null
        return Offset(((p.x - x) / s).toFloat(), ((p.y - y) / s).toFloat())
    }

    // Hit testing

    private fun cross(o: P, a: P, b: P) = (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)

    private fun contains(p: P, quad: List<P>): Boolean {
        if (quad.size < 3) return false
        // A collapsed quad (a zero-size item) contains nothing; it is only hit through the slop distance.
        val area = quad.indices.sumOf { val a = quad[it]; val b = quad[(it + 1) % quad.size]; a.x * b.y - b.x * a.y }
        if (abs(area) / 2 <= 1e-9) return false
        var pos = false
        var neg = false
        for (i in quad.indices) {
            val z = cross(quad[i], quad[(i + 1) % quad.size], p)
            if (z > 1e-9) pos = true else if (z < -1e-9) neg = true
        }
        return !(pos && neg)
    }

    private fun distance(p: P, a: P, b: P): Double {
        val dx = b.x - a.x
        val dy = b.y - a.y
        val len2 = dx * dx + dy * dy
        if (len2 <= 0) return (p - a).length
        val t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / len2).coerceIn(0.0, 1.0)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private fun outlineDistance(p: P, quad: List<P>): Double = when {
        quad.isEmpty() -> Double.POSITIVE_INFINITY
        quad.size == 1 -> (p - quad[0]).length
        else -> quad.indices.minOf { distance(p, quad[it], quad[(it + 1) % quad.size]) }
    }

    /**
     * The index of the quad under [p] (quads in view space, top-most first): the first that contains it, else the
     * nearest within [slop]. With [picture], a tap outside it (in the letterbox / pillarbox bars) hits nothing, since the
     * preview clips items there.
     */
    fun hit(p: Offset, quads: List<List<Offset>>, slop: Double = HIT_SLOP, picture: Rect? = null): Int? {
        if (picture != null && !(p.x >= picture.left && p.x <= picture.right && p.y >= picture.top && p.y <= picture.bottom)) return null
        val pt = p.p()
        val ps = quads.map { q -> q.map { it.p() } }
        ps.indexOfFirst { contains(pt, it) }.takeIf { it >= 0 }?.let { return it }
        var best: Int? = null
        var bestDistance = Double.POSITIVE_INFINITY
        ps.forEachIndexed { i, q ->
            val d = outlineDistance(pt, q)
            if (d <= slop && d < bestDistance) {
                best = i
                bestDistance = d
            }
        }
        return best
    }

    // Handles

    /** The four corners (spread when the box is too small to grab) and the rotate knob. */
    fun handles(quad: List<Offset>): Map<VideoHandle, Offset> {
        if (quad.size != 4) return emptyMap()
        val (tl, tr, br, bl) = quad.map { it.p() }
        val c = (tl + tr + br + bl) * 0.25
        var corners = listOf(tl, tr, br, bl)
        val half = MIN_HANDLE_SPACING / 2
        var u = (tr - tl + br - bl) * 0.25
        var v = (bl - tl + br - tr) * 0.25
        if (u.length < half || v.length < half) {
            val lu = u.length
            val lv = v.length
            when {
                lu < 1e-9 && lv < 1e-9 -> { u = P(half, 0.0); v = P(0.0, half) }
                lu < 1e-9 -> { v = v.scaledTo(max(lv, half)); u = P(-v.y, v.x).scaledTo(half) }
                lv < 1e-9 -> { u = u.scaledTo(max(lu, half)); v = P(-u.y, u.x).scaledTo(half) }
                else -> { u = u.scaledTo(max(lu, half)); v = v.scaledTo(max(lv, half)) }
            }
            corners = listOf(c - u - v, c + u - v, c + u + v, c - u + v)
        }
        var closest = Double.POSITIVE_INFINITY
        for (i in 0 until 4) for (j in i + 1 until 4) closest = min(closest, (corners[i] - corners[j]).length)
        if (closest < MIN_HANDLE_SPACING - 1e-9 && closest > 1e-9) {
            val k = MIN_HANDLE_SPACING / closest
            corners = corners.map { c + (it - c) * k }
        }
        val m = (corners[0] + corners[1]) * 0.5
        val e = corners[1] - corners[0]
        var n = if (e.length > 1e-9) P(e.y, -e.x).scaledTo(1.0) else P(0.0, -1.0)
        if (n.x * (m.x - c.x) + n.y * (m.y - c.y) < 0) n = n * -1.0
        return mapOf(
            VideoHandle.TopLeft to corners[0].offset(), VideoHandle.TopRight to corners[1].offset(),
            VideoHandle.BottomRight to corners[2].offset(), VideoHandle.BottomLeft to corners[3].offset(),
            VideoHandle.Rotate to (m + n * KNOB_DISTANCE).offset(),
        )
    }

    /** The nearest handle within [slop], ties in [VideoHandle] declaration order. */
    fun handle(at: Offset, quad: List<Offset>, slop: Double = HIT_SLOP): VideoHandle? {
        val points = handles(quad)
        val p = at.p()
        var best: VideoHandle? = null
        var bestDistance = Double.POSITIVE_INFINITY
        for (h in VideoHandle.entries) {
            val q = points[h] ?: continue
            val d = (p - q.p()).length
            if (d <= slop && d < bestDistance) {
                best = h
                bestDistance = d
            }
        }
        return best
    }

    // Drag values

    private fun bestSnap(points: List<Double>, candidates: List<Double>, threshold: Double): Pair<Double, Double>? {
        var found: Pair<Double, Double>? = null
        for (p in points) for (c in candidates) {
            if (abs(c - p) <= threshold && abs(c - p) < abs(found?.first ?: Double.POSITIVE_INFINITY)) found = (c - p) to c
        }
        return found
    }

    /** Snaps the moved quad's bounding box to the picture's edges and centre lines and the title-safe rect. */
    fun snapMove(quad: List<Offset>, delta: Offset, picture: Rect, threshold: Double = SNAP_THRESHOLD): VideoSnap {
        if (quad.isEmpty()) return VideoSnap(delta, emptyList())
        val xs = quad.map { it.x.toDouble() + delta.x }
        val ys = quad.map { it.y.toDouble() + delta.y }
        val left = picture.left.toDouble()
        val top = picture.top.toDouble()
        val w = picture.width.toDouble()
        val h = picture.height.toDouble()
        val minX = xs.min()
        val maxX = xs.max()
        val minY = ys.min()
        val maxY = ys.max()
        val sx = bestSnap(
            listOf(minX, (minX + maxX) / 2, maxX),
            listOf(left, left + w / 2, left + w, left + w * TITLE_SAFE_INSET, left + w - w * TITLE_SAFE_INSET), threshold,
        )
        val sy = bestSnap(
            listOf(minY, (minY + maxY) / 2, maxY),
            listOf(top, top + h / 2, top + h, top + h * TITLE_SAFE_INSET, top + h - h * TITLE_SAFE_INSET), threshold,
        )
        val guides = buildList {
            sx?.let { add(VideoGuide.Vertical(it.second)) }
            sy?.let { add(VideoGuide.Horizontal(it.second)) }
        }
        return VideoSnap(Offset((delta.x + (sx?.first ?: 0.0)).toFloat(), (delta.y + (sy?.first ?: 0.0)).toFloat()), guides)
    }

    /** Uniform scale about the pivot: `startScale · |now − pivot| / |start − pivot|`, clamped to 1…10000. */
    fun scale(start: Offset, now: Offset, pivot: Offset, startScale: Double): Double {
        val d0 = (start.p() - pivot.p()).length
        val raw = if (d0 > 1e-9) startScale * (now.p() - pivot.p()).length / d0 else startScale
        return raw.coerceIn(MIN_SCALE, MAX_SCALE)
    }

    /**
     * One drag sample's rotation about the pivot, in degrees clockwise, wrapped to [-180, 180) so the atan2 seam never
     * jumps a full turn.
     *
     * Caller contract: at drag start keep `startRotation` and `total = 0`. On every sample add
     * `rotationStep(previous = lastPoint, now = point, pivot)` to `total` (unwrapped, so a drag past a half turn keeps
     * going: 0 + 190 stays 190, never -170), then show and commit `snapRightAngle(startRotation + total)`. Never feed the
     * snapped value back into `total`, or the angle sticks at multiples of 90.
     */
    fun rotationStep(previous: Offset, now: Offset, pivot: Offset): Double {
        val a0 = atan2(previous.y.toDouble() - pivot.y, previous.x.toDouble() - pivot.x)
        val a1 = atan2(now.y.toDouble() - pivot.y, now.x.toDouble() - pivot.x)
        var step = ((a1 - a0) * 180 / PI + 180) % 360
        if (step < 0) step += 360
        return step - 180
    }

    /** Snaps an absolute rotation to the nearest multiple of 90 when within 3°; any other angle is returned unchanged. */
    fun snapRightAngle(angle: Double): Double {
        val right = round(angle / 90) * 90
        return if (abs(angle - right) <= RIGHT_ANGLE_SNAP) right else angle
    }

    /** The item's new `position` (in its parent's space) after a view-space drag. */
    fun moveValue(position: Offset, viewDelta: Offset, parent: VideoAffine, view: Size, frame: Size): Offset {
        val s = fitScale(view, frame)
        val inverse = parent.inverted()
        if (s <= 0 || inverse == null) return position
        val local = inverse.applyVector(Offset((viewDelta.x / s).toFloat(), (viewDelta.y / s).toFloat()))
        return Offset(position.x + local.x, position.y + local.y)
    }
}

// Masks and effect points (V3)

/** A mask's Bézier vertex: [p], and its tangents relative to [p] (FilmCraft's `in` / `out`). iOS twin: VideoMaskVertex. */
data class VideoMaskVertex(val p: Offset, val tIn: Offset, val tOut: Offset) {
    /** The vertex through [m] (tangents through its linear part, so curves map exactly). */
    fun mapped(m: VideoAffine) = VideoMaskVertex(m.apply(p), m.applyVector(tIn), m.applyVector(tOut))

    companion object {
        /** `{"p":[x,y],"in":[dx,dy],"out":[dx,dy]}`; a missing tangent is zero. */
        fun from(json: org.json.JSONObject): VideoMaskVertex {
            fun point(key: String): Offset {
                val a = json.optJSONArray(key) ?: return Offset.Zero
                return if (a.length() >= 2) Offset(a.optDouble(0, 0.0).toFloat(), a.optDouble(1, 0.0).toFloat()) else Offset.Zero
            }
            return VideoMaskVertex(point("p"), point("in"), point("out"))
        }
    }
}

/** What a `masks.moveVertex` drag moves (the engine's `handle`). */
enum class VideoMaskHandle(val wire: String) { Point("point"), In("in"), Out("out") }

/** What a touch on a mask grabs. */
sealed interface VideoMaskHit {
    data class Vertex(val index: Int) : VideoMaskHit
    data class Tangent(val index: Int, val handle: VideoMaskHandle) : VideoMaskHit
    data object Inside : VideoMaskHit
}

/** Mask and effect-point geometry (view space unless noted). iOS twin: the masks extension of VideoPreviewGeometry.swift. */
object VideoMaskGeometry {
    /** A tangent shorter than this (view dp) is not drawn or grabbed: it sits on its vertex. */
    const val MIN_TANGENT = 4.0
    /** Line segments per Bézier segment when testing the inside of a path. */
    private const val FLATTEN_STEPS = 24

    /** Source pixels → view: the clip's `matrix` (source → sequence px), then the picture fit. Null before layout. */
    fun sourceToView(matrix: VideoAffine, view: Size, frame: Size): VideoAffine? {
        val picture = VideoPreviewGeometry.pictureRect(view, frame)
        if (frame.width <= 0f || picture.width <= 0f) return null
        val s = picture.width.toDouble() / frame.width
        return VideoAffine(matrix.a * s, matrix.b * s, matrix.c * s, matrix.d * s, picture.left + matrix.tx * s, picture.top + matrix.ty * s)
    }

    /** The path's cubic segments `[p0, c1, c2, p1]`: segment i runs p[i] → p[i] + out[i] → p[i+1] + in[i+1] → p[i+1]. */
    fun segments(vertices: List<VideoMaskVertex>, closed: Boolean): List<List<Offset>> {
        if (vertices.size < 2) return emptyList()
        val count = if (closed) vertices.size else vertices.size - 1
        return (0 until count).map { i ->
            val a = vertices[i]
            val b = vertices[(i + 1) % vertices.size]
            listOf(a.p, a.p + a.tOut, b.p + b.tIn, b.p)
        }
    }

    /** Whether a tangent is long enough to show. */
    fun showsTangent(t: Offset): Boolean = hypot(t.x.toDouble(), t.y.toDouble()) >= MIN_TANGENT

    private fun bezier(s: List<Offset>, t: Double): Pair<Double, Double> {
        val u = 1 - t
        val a = u * u * u
        val b = 3 * u * u * t
        val c = 3 * u * t * t
        val d = t * t * t
        return (a * s[0].x + b * s[1].x + c * s[2].x + d * s[3].x) to (a * s[0].y + b * s[1].y + c * s[2].y + d * s[3].y)
    }

    /** Non-zero winding over the flattened closed path (the engine fills masks the same way). */
    fun contains(p: Offset, vertices: List<VideoMaskVertex>): Boolean {
        val points = segments(vertices, closed = true).flatMap { s -> (0 until FLATTEN_STEPS).map { bezier(s, it.toDouble() / FLATTEN_STEPS) } }
        if (points.size < 3) return false
        val x = p.x.toDouble()
        val y = p.y.toDouble()
        var winding = 0
        for (i in points.indices) {
            val (x0, y0) = points[i]
            val (x1, y1) = points[(i + 1) % points.size]
            val side = (x1 - x0) * (y - y0) - (x - x0) * (y1 - y0)
            if (y0 <= y) { if (y1 > y && side > 0) winding += 1 }
            else if (y1 <= y && side < 0) winding -= 1
        }
        return winding != 0
    }

    private fun distance(a: Offset, b: Offset) = hypot((a.x - b.x).toDouble(), (a.y - b.y).toDouble())

    /** What a touch at [p] grabs on a mask: the selected vertex's tangent handles, then the vertices, then the inside of
     *  a closed path. Overlaps go to the nearer point; a tie to the tangent. */
    fun hit(p: Offset, vertices: List<VideoMaskVertex>, closed: Boolean, selected: Int?, slop: Double = VideoPreviewGeometry.HIT_SLOP): VideoMaskHit? {
        var tangent: Pair<VideoMaskHit, Double>? = null
        if (selected != null && selected in vertices.indices) {
            val v = vertices[selected]
            for ((handle, t) in listOf(VideoMaskHandle.In to v.tIn, VideoMaskHandle.Out to v.tOut)) {
                if (!showsTangent(t)) continue
                val d = distance(p, v.p + t)
                if (d <= slop && d < (tangent?.second ?: Double.POSITIVE_INFINITY)) tangent = VideoMaskHit.Tangent(selected, handle) to d
            }
        }
        var vertex: Pair<Int, Double>? = null
        vertices.forEachIndexed { i, v ->
            val d = distance(p, v.p)
            if (d <= slop && d < (vertex?.second ?: Double.POSITIVE_INFINITY)) vertex = i to d
        }
        tangent?.let { if (it.second <= (vertex?.second ?: Double.POSITIVE_INFINITY)) return it.first }
        vertex?.let { return VideoMaskHit.Vertex(it.first) }
        if (closed && vertices.size >= 3 && contains(p, vertices)) return VideoMaskHit.Inside
        return null
    }

    /** The point under [p] among [points]: the nearest within [slop]. */
    fun nearest(p: Offset, points: List<Offset>, slop: Double = VideoPreviewGeometry.HIT_SLOP): Int? {
        var best: Int? = null
        var bestDistance = Double.POSITIVE_INFINITY
        points.forEachIndexed { i, q ->
            val d = distance(p, q)
            if (d <= slop && d < bestDistance) { best = i; bestDistance = d }
        }
        return best
    }
}
