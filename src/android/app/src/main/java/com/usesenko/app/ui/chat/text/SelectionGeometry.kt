package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.IntSize

/**
 * The slice of a laid-out text that selection geometry needs. The app adapts a [TextLayoutResult]
 * ([TextLayoutShardLayout]); tests use a fixed grid. [textLength] is the length of the text that was
 * actually laid out, which while streaming can lag the latest text by a recomposition.
 */
interface ShardLayout {
    val textLength: Int
    val lineCount: Int
    fun offsetAt(position: Offset): Int
    fun box(offset: Int): Rect
    fun lineOf(offset: Int): Int
    fun lineStart(line: Int): Int
    fun lineEnd(line: Int): Int
    fun lineTop(line: Int): Float
    fun lineBottom(line: Int): Float
    fun lineRight(line: Int): Float
}

internal class TextLayoutShardLayout(val result: TextLayoutResult) : ShardLayout {
    override val textLength: Int get() = result.layoutInput.text.length
    override val lineCount: Int get() = result.lineCount
    override fun offsetAt(position: Offset): Int = result.getOffsetForPosition(position)
    override fun box(offset: Int): Rect = result.getBoundingBox(offset)
    override fun lineOf(offset: Int): Int = result.getLineForOffset(offset)
    override fun lineStart(line: Int): Int = result.getLineStart(line)
    override fun lineEnd(line: Int): Int = result.getLineEnd(line)
    override fun lineTop(line: Int): Float = result.getLineTop(line)
    override fun lineBottom(line: Int): Float = result.getLineBottom(line)
    override fun lineRight(line: Int): Float = result.getLineRight(line)
}

/** The horizontal extent of the glyphs of one line inside a character range. */
internal data class LineRun(val line: Int, val left: Float, val right: Float)

/**
 * Selection and highlight geometry in a shard's local space, plus the window-space conversions. A shard
 * whose origin is [Offset.Zero] has detached from layout (scrolled out but not yet disposed); anything
 * anchored to it is treated as not on screen.
 */
internal object SelectionGeometry {

    /**
     * Per line, the leftmost and rightmost glyph edges of the characters in [lo, hi), measured glyph by
     * glyph (a run's path bounds can pick up zero-width pieces from neighbouring bidi runs). Zero-width
     * boxes (soft line breaks) are skipped, and so are lines with nothing measurable. Null when the
     * layout's line lookup comes back inverted, which a stale layout can produce mid-stream.
     */
    fun lineRuns(layout: ShardLayout, lo: Int, hi: Int): List<LineRun>? {
        val lines = layout.lineCount
        val firstLine = layout.lineOf(lo).coerceIn(0, lines - 1)
        val lastLine = layout.lineOf((hi - 1).coerceAtLeast(0)).coerceIn(0, lines - 1)
        if (lastLine < firstLine) return null
        val runs = ArrayList<LineRun>(lastLine - firstLine + 1)
        for (line in firstLine..lastLine) {
            val from = if (line == firstLine) lo else layout.lineStart(line)
            val to = minOf(if (line == lastLine) hi else layout.lineEnd(line), layout.textLength)
            var left = Float.POSITIVE_INFINITY
            var right = Float.NEGATIVE_INFINITY
            for (offset in from until to) {
                val b = layout.box(offset)
                if (b.width <= 0f) continue
                left = minOf(left, b.left)
                right = maxOf(right, b.right)
            }
            if (left.isFinite() && right > left) runs += LineRun(line, left, right)
        }
        return runs
    }

    /**
     * Highlight rectangles for the selected part [from, to) of a shard. Every line but the shard's final
     * selected line extends to the line's right edge, so a selection running on into the next shard reads
     * as continuous; the final line stops at its last glyph only when [endsHere].
     */
    fun highlightRects(layout: ShardLayout, from: Int, to: Int, endsHere: Boolean): List<Rect> {
        val max = layout.textLength
        if (max == 0 || layout.lineCount == 0) return emptyList()
        val lo = minOf(from, to).coerceIn(0, max)
        val hi = maxOf(from, to).coerceIn(0, max)
        if (hi <= lo) return emptyList()
        val runs = lineRuns(layout, lo, hi) ?: return emptyList()
        val lastLine = layout.lineOf((hi - 1).coerceAtLeast(0)).coerceIn(0, layout.lineCount - 1)
        return runs.map { run ->
            val right = if (run.line == lastLine && endsHere) run.right else maxOf(run.right, layout.lineRight(run.line))
            Rect(run.left, layout.lineTop(run.line), right, layout.lineBottom(run.line))
        }
    }

    /**
     * The character whose box marks a handle: the first selected character for the start handle, the
     * last selected one for the end handle, clamped into the laid-out text.
     */
    fun handleChar(textLength: Int, offset: Int, start: Boolean): Int {
        val clamped = offset.coerceIn(0, textLength)
        return if (start) clamped.coerceAtMost(textLength - 1).coerceAtLeast(0) else (clamped - 1).coerceIn(0, textLength - 1)
    }

    /**
     * Window point of a handle: the bottom of the endpoint's line, at the left edge of the first selected
     * character (start) or the right edge of the last (end). Null off screen or when the layout throws.
     */
    fun handlePoint(layout: ShardLayout, origin: Offset, offset: Int, start: Boolean): Offset? {
        if (origin == Offset.Zero) return null
        val len = layout.textLength
        if (len <= 0) return null
        val b = runCatching { layout.box(handleChar(len, offset, start)) }.getOrNull() ?: return null
        return Offset(origin.x + if (start) b.left else b.right, origin.y + b.bottom)
    }

    /** Window rect of the character box under a handle; the toolbar follows it during a handle drag. */
    fun handleBox(layout: ShardLayout, origin: Offset, offset: Int, start: Boolean): Rect? {
        if (origin == Offset.Zero) return null
        val len = layout.textLength
        if (len <= 0) return null
        val b = runCatching { layout.box(handleChar(len, offset, start)) }.getOrNull() ?: return null
        return b.translate(origin)
    }

    /** Window rect of the last line of a shard, spanning the shard's full width. */
    fun lastLineRect(layout: ShardLayout, origin: Offset, size: IntSize): Rect? {
        if (layout.textLength <= 0 || layout.lineCount <= 0) return null
        val line = layout.lineCount - 1
        val top = runCatching { layout.lineTop(line) }.getOrNull() ?: return null
        val bottom = runCatching { layout.lineBottom(line) }.getOrNull() ?: return null
        return Rect(origin.x, origin.y + top, origin.x + size.width, origin.y + bottom)
    }

    /**
     * Window rect covering the boxes of the first and last selected characters of [from, to) in a shard
     * (enough to bound a multi-line selection within it). Null when nothing is selected there.
     */
    fun selectedBounds(layout: ShardLayout, origin: Offset, from: Int, to: Int): Rect? {
        val len = layout.textLength
        if (len <= 0) return null
        val lo = minOf(from, to)
        val hi = maxOf(from, to)
        if (hi <= lo || origin == Offset.Zero) return null
        val first = runCatching { layout.box(lo.coerceAtMost(len - 1).coerceAtLeast(0)) }.getOrNull() ?: return null
        val last = runCatching { layout.box((hi - 1).coerceIn(0, len - 1)) }.getOrNull() ?: return null
        return Rect(
            origin.x + minOf(first.left, last.left),
            origin.y + minOf(first.top, last.top),
            origin.x + maxOf(first.right, last.right),
            origin.y + maxOf(first.bottom, last.bottom),
        )
    }

    /** Union of window rects; null when empty or degenerate. */
    fun union(rects: List<Rect>): Rect? {
        if (rects.isEmpty()) return null
        val l = rects.minOf { it.left }
        val t = rects.minOf { it.top }
        val r = rects.maxOf { it.right }
        val b = rects.maxOf { it.bottom }
        if (!l.isFinite() || !r.isFinite() || r <= l || b <= t) return null
        return Rect(l, t, r, b)
    }

    /** Window rect of a shard. */
    fun bounds(origin: Offset, size: IntSize): Rect = Rect(origin, Size(size.width.toFloat(), size.height.toFloat()))

    /**
     * Distance from [point] to a handle's grab centre, which sits half a slop below the anchor (the dot
     * hangs under the text line). [Float.MAX_VALUE] for a handle that is not on screen.
     */
    fun grabDistance(anchor: Offset?, point: Offset, slopPx: Float): Float {
        if (anchor == null) return Float.MAX_VALUE
        return (point - Offset(anchor.x, anchor.y + slopPx / 2f)).getDistance()
    }

    /** Which handle a press grabs: the nearer one (start on a tie) within 1.5 slops, else none. */
    fun grabbedStart(startDistance: Float, endDistance: Float, slopPx: Float): Boolean? {
        val start = startDistance <= endDistance
        val distance = if (start) startDistance else endDistance
        return if (distance <= slopPx * 1.5f) start else null
    }

    /**
     * Picks the shard for a window point among [candidates] (origin, size per shard, in registry order):
     * the first one containing it, else the one whose vertical centre is nearest (first wins a tie), with
     * the point clamped into that shard. Returns the index and the local point; null for no candidates.
     */
    fun nearest(candidates: List<Pair<Offset, IntSize>>, point: Offset): Pair<Int, Offset>? {
        var best: Pair<Int, Offset>? = null
        var bestCentre = 0f
        candidates.forEachIndexed { index, (origin, size) ->
            val rect = bounds(origin, size)
            if (rect.contains(point)) return index to (point - origin)
            val centre = origin.y + size.height / 2f
            if (best == null || kotlin.math.abs(centre - point.y) < kotlin.math.abs(bestCentre - point.y)) {
                val x = point.x.coerceIn(rect.left, rect.right.coerceAtLeast(rect.left))
                val y = point.y.coerceIn(rect.top, rect.bottom.coerceAtLeast(rect.top))
                best = index to Offset(x - origin.x, y - origin.y)
                bestCentre = centre
            }
        }
        return best
    }
}
