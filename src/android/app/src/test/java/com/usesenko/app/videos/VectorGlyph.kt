package com.usesenko.app.videos

import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathNode
import androidx.compose.ui.graphics.vector.VectorGroup
import androidx.compose.ui.graphics.vector.VectorNode
import androidx.compose.ui.graphics.vector.VectorPath
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * A JVM stand-in for drawing an icon: [ImageVector]'s paths flattened to polygons and filled (per path, with its fill rule)
 * on an [n] × [n] grid of sample points. Lets a unit test tell glyphs apart by what they look like, not by their names
 * (Material's outlined `Circle` is the same ring as `RadioButtonUnchecked`).
 */
internal object VectorGlyph {
    fun raster(icon: ImageVector, n: Int = 48): BooleanArray {
        val grid = BooleanArray(n * n)
        fun visit(node: VectorNode) {
            when (node) {
                is VectorGroup -> node.forEach { visit(it) }
                is VectorPath -> if (node.fill != null && node.fillAlpha > 0f) fill(polygons(node.pathData), node.pathFillType, icon, n, grid)
            }
        }
        visit(icon.root)
        return grid
    }

    /** Intersection over union of two rasters: 1 is the same glyph. */
    fun similarity(a: BooleanArray, b: BooleanArray): Double {
        var both = 0; var either = 0
        for (i in a.indices) { if (a[i] && b[i]) both++; if (a[i] || b[i]) either++ }
        return if (either == 0) 1.0 else both.toDouble() / either
    }

    private fun fill(polys: List<List<Pair<Float, Float>>>, rule: PathFillType, icon: ImageVector, n: Int, grid: BooleanArray) {
        for (row in 0 until n) for (col in 0 until n) {
            val x = (col + 0.5f) / n * icon.viewportWidth
            val y = (row + 0.5f) / n * icon.viewportHeight
            var winding = 0
            for (poly in polys) for (i in poly.indices) {
                val (x0, y0) = poly[i]; val (x1, y1) = poly[(i + 1) % poly.size]
                if (y0 <= y) { if (y1 > y && cross(x0, y0, x1, y1, x, y) > 0) winding++ }
                else if (y1 <= y && cross(x0, y0, x1, y1, x, y) < 0) winding--
            }
            val inside = if (rule == PathFillType.EvenOdd) winding % 2 != 0 else winding != 0
            if (inside) grid[row * n + col] = true
        }
    }

    private fun cross(x0: Float, y0: Float, x1: Float, y1: Float, x: Float, y: Float) = (x1 - x0) * (y - y0) - (x - x0) * (y1 - y0)

    /** The path's subpaths as closed polygons (curves and arcs flattened). */
    private fun polygons(nodes: List<PathNode>): List<List<Pair<Float, Float>>> {
        val out = mutableListOf<MutableList<Pair<Float, Float>>>()
        var cur = mutableListOf<Pair<Float, Float>>()
        var x = 0f; var y = 0f; var sx = 0f; var sy = 0f
        var cx = 0f; var cy = 0f // last control point (for reflections)
        var lastCubic = false; var lastQuad = false
        fun start(nx: Float, ny: Float) { if (cur.size > 1) out += cur; cur = mutableListOf(nx to ny); x = nx; y = ny; sx = nx; sy = ny }
        fun line(nx: Float, ny: Float) { cur += nx to ny; x = nx; y = ny }
        fun cubic(x1: Float, y1: Float, x2: Float, y2: Float, x3: Float, y3: Float) {
            val x0 = x; val y0 = y
            for (i in 1..12) {
                val t = i / 12f; val u = 1 - t
                line(u * u * u * x0 + 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t * x3, u * u * u * y0 + 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t * y3)
            }
            cx = x2; cy = y2
        }
        fun quad(x1: Float, y1: Float, x2: Float, y2: Float) {
            val x0 = x; val y0 = y
            for (i in 1..10) { val t = i / 10f; val u = 1 - t; line(u * u * x0 + 2 * u * t * x1 + t * t * x2, u * u * y0 + 2 * u * t * y1 + t * t * y2) }
            cx = x1; cy = y1
        }
        fun arc(rxIn: Float, ryIn: Float, phiDeg: Float, large: Boolean, sweep: Boolean, x2: Float, y2: Float) {
            val x1 = x; val y1 = y
            if (rxIn == 0f || ryIn == 0f || (x1 == x2 && y1 == y2)) { line(x2, y2); return }
            val phi = phiDeg * PI / 180
            val c = cos(phi); val s = sin(phi)
            val dx = (x1 - x2) / 2.0; val dy = (y1 - y2) / 2.0
            val xp = c * dx + s * dy; val yp = -s * dx + c * dy
            var rx = abs(rxIn.toDouble()); var ry = abs(ryIn.toDouble())
            val lambda = xp * xp / (rx * rx) + yp * yp / (ry * ry)
            if (lambda > 1) { rx *= sqrt(lambda); ry *= sqrt(lambda) }
            val num = rx * rx * ry * ry - rx * rx * yp * yp - ry * ry * xp * xp
            val den = rx * rx * yp * yp + ry * ry * xp * xp
            var k = sqrt(maxOf(0.0, num / den)); if (large == sweep) k = -k
            val cxp = k * rx * yp / ry; val cyp = -k * ry * xp / rx
            val ccx = c * cxp - s * cyp + (x1 + x2) / 2.0; val ccy = s * cxp + c * cyp + (y1 + y2) / 2.0
            fun angle(ux: Double, uy: Double, vx: Double, vy: Double): Double {
                val a = acos(((ux * vx + uy * vy) / (sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy))).coerceIn(-1.0, 1.0))
                return if (ux * vy - uy * vx < 0) -a else a
            }
            val t1 = angle(1.0, 0.0, (xp - cxp) / rx, (yp - cyp) / ry)
            var dt = angle((xp - cxp) / rx, (yp - cyp) / ry, (-xp - cxp) / rx, (-yp - cyp) / ry)
            if (!sweep && dt > 0) dt -= 2 * PI else if (sweep && dt < 0) dt += 2 * PI
            for (i in 1..16) {
                val t = t1 + dt * i / 16
                line((c * rx * cos(t) - s * ry * sin(t) + ccx).toFloat(), (s * rx * cos(t) + c * ry * sin(t) + ccy).toFloat())
            }
            line(x2, y2)
        }
        for (node in nodes) {
            var cubicNow = false; var quadNow = false
            when (node) {
                is PathNode.MoveTo -> start(node.x, node.y)
                is PathNode.RelativeMoveTo -> start(x + node.dx, y + node.dy)
                is PathNode.LineTo -> line(node.x, node.y)
                is PathNode.RelativeLineTo -> line(x + node.dx, y + node.dy)
                is PathNode.HorizontalTo -> line(node.x, y)
                is PathNode.RelativeHorizontalTo -> line(x + node.dx, y)
                is PathNode.VerticalTo -> line(x, node.y)
                is PathNode.RelativeVerticalTo -> line(x, y + node.dy)
                is PathNode.CurveTo -> { cubic(node.x1, node.y1, node.x2, node.y2, node.x3, node.y3); cubicNow = true }
                is PathNode.RelativeCurveTo -> { cubic(x + node.dx1, y + node.dy1, x + node.dx2, y + node.dy2, x + node.dx3, y + node.dy3); cubicNow = true }
                is PathNode.ReflectiveCurveTo -> { val (rx, ry) = if (lastCubic) (2 * x - cx) to (2 * y - cy) else x to y; cubic(rx, ry, node.x1, node.y1, node.x2, node.y2); cubicNow = true }
                is PathNode.RelativeReflectiveCurveTo -> { val (rx, ry) = if (lastCubic) (2 * x - cx) to (2 * y - cy) else x to y; cubic(rx, ry, x + node.dx1, y + node.dy1, x + node.dx2, y + node.dy2); cubicNow = true }
                is PathNode.QuadTo -> { quad(node.x1, node.y1, node.x2, node.y2); quadNow = true }
                is PathNode.RelativeQuadTo -> { quad(x + node.dx1, y + node.dy1, x + node.dx2, y + node.dy2); quadNow = true }
                is PathNode.ReflectiveQuadTo -> { val (rx, ry) = if (lastQuad) (2 * x - cx) to (2 * y - cy) else x to y; quad(rx, ry, node.x, node.y); quadNow = true }
                is PathNode.RelativeReflectiveQuadTo -> { val (rx, ry) = if (lastQuad) (2 * x - cx) to (2 * y - cy) else x to y; quad(rx, ry, x + node.dx, y + node.dy); quadNow = true }
                is PathNode.ArcTo -> arc(node.horizontalEllipseRadius, node.verticalEllipseRadius, node.theta, node.isMoreThanHalf, node.isPositiveArc, node.arcStartX, node.arcStartY)
                is PathNode.RelativeArcTo -> arc(node.horizontalEllipseRadius, node.verticalEllipseRadius, node.theta, node.isMoreThanHalf, node.isPositiveArc, x + node.arcStartDx, y + node.arcStartDy)
                PathNode.Close -> { if (cur.size > 1) out += cur; cur = mutableListOf(sx to sy); x = sx; y = sy }
            }
            lastCubic = cubicNow; lastQuad = quadNow
        }
        if (cur.size > 1) out += cur
        return out
    }
}
