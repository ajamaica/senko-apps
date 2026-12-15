package com.usesenko.app.office.sheets.charts

import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Picture
import android.graphics.RectF
import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils
import androidx.core.graphics.withSave
import kotlin.math.abs

/**
 * Draws an `SS_CHART_RENDER` display list on an Android [Canvas], by the contract's drawing rules
 * (src/shared/core/include/senko_sheets.h, SS_CHART_RENDER; iOS mirror: SheetsChartPainter.swift):
 * - butt caps, miter joins (limit 10), the nonzero fill rule;
 * - a shape's fill, then its stroke centred on the outline;
 * - a dashed line 4 points on and 3 off whatever its width, starting at its first point;
 * - clips replace each other;
 * - arcs from angle a0 to a1 in radians, 0 at 12 o'clock, clockwise; a line joins the current point to an arc's start;
 * - text always in the system sans (Roboto) at the run's size and weight (400 or 700), never the workbook's family;
 *   the role (title, legend, axis, chart) only says which run it is. Drawn unrotated on its baseline inside the box
 *   [left, left + width] by `textAnchor` (start from left, middle centred, end ending at left + width), then the run
 *   is turned by `rotation` degrees clockwise about (x, y). A real text wider than `width` is scaled down
 *   horizontally to fit, to 80% at most; still too wide at 80%, it keeps 80% and is cut, ellipsis included, to width.
 *
 * The list is in points: [draw] takes a canvas already scaled to points (the chart's top-left at 0, 0). [record] keeps
 * it as a [Picture] so a scroll replays it without parsing or measuring again. Main thread only (shared paints).
 */
class ChartPainter {
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.BUTT
        strokeJoin = Paint.Join.MITER
        strokeMiter = 10f
    }
    // Linear, subpixel metrics: advances are not rounded to whole pixels, so a run measures as the engine's layout expects.
    private val text = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG)
    private val dash = DashPathEffect(floatArrayOf(4f, 3f), 0f)
    private val typefaces = HashMap<Boolean, Typeface>()
    private val rect = RectF()

    /** [display] as a picture in points, [ChartDisplay.width] × [ChartDisplay.height]. */
    fun record(display: ChartDisplay, shortened: String?): Picture {
        val picture = Picture()
        val canvas = picture.beginRecording(display.width.toInt().coerceAtLeast(1) + 1, display.height.toInt().coerceAtLeast(1) + 1)
        try {
            draw(canvas, display, shortened)
        } finally {
            picture.endRecording()
        }
        return picture
    }

    /** Draws [display] on [canvas] (in points); [shortened] is the "Data shortened" note's text when it was cut. */
    fun draw(canvas: Canvas, display: ChartDisplay, shortened: String?) {
        val k = display.scale.coerceIn(1.0, 16.0).f
        var base = canvas.save()
        for (item in display.items) {
            when (item) {
                is ChartDisplay.Item.Clip -> {
                    // Clips replace each other: back to the state before any clip, then the new one.
                    canvas.restoreToCount(base)
                    base = canvas.save()
                    canvas.clipRect(item.x.f, item.y.f, (item.x + item.w).f, (item.y + item.h).f)
                }
                is ChartDisplay.Item.Rect -> {
                    rect.set(item.x.f, item.y.f, (item.x + item.w).f, (item.y + item.h).f)
                    val r = item.radius.f
                    item.fill?.let {
                        fill.color = it
                        if (r > 0f) canvas.drawRoundRect(rect, r, r, fill) else canvas.drawRect(rect, fill)
                    }
                    item.stroke?.let {
                        stroke.color = it.color
                        stroke.strokeWidth = it.width.f
                        stroke.pathEffect = null
                        if (r > 0f) canvas.drawRoundRect(rect, r, r, stroke) else canvas.drawRect(rect, stroke)
                    }
                }
                is ChartDisplay.Item.Line -> {
                    if (item.points.size < 2) continue
                    val path = Path()
                    path.moveTo(item.points[0].first.f, item.points[0].second.f)
                    for (i in 1 until item.points.size) path.lineTo(item.points[i].first.f, item.points[i].second.f)
                    stroke.color = item.color
                    stroke.strokeWidth = item.width.f
                    // 4 on, 3 off in points whatever the width, the phase starting at the first point.
                    stroke.pathEffect = if (item.dash) dash else null
                    canvas.drawPath(path, stroke)
                    stroke.pathEffect = null
                }
                is ChartDisplay.Item.Path -> {
                    val path = path(item.ops)
                    item.fill?.let {
                        fill.color = it
                        canvas.drawPath(path, fill)
                    }
                    item.stroke?.let {
                        stroke.color = it.color
                        stroke.strokeWidth = it.width.f
                        stroke.pathEffect = null
                        canvas.drawPath(path, stroke)
                    }
                }
                is ChartDisplay.Item.Text -> text(canvas, item, k)
            }
        }
        canvas.restoreToCount(base)
        if (shortened != null) note(canvas, display, shortened)
    }

    /** A closed shape: moves, lines and arcs (0 at 12 o'clock, clockwise), the nonzero rule. */
    fun path(ops: List<ChartDisplay.Op>): Path {
        val path = Path().apply { fillType = Path.FillType.WINDING }
        var started = false
        for (op in ops) {
            when (op) {
                is ChartDisplay.Op.Move -> {
                    path.moveTo(op.x.f, op.y.f)
                    started = true
                }
                is ChartDisplay.Op.LineTo -> {
                    if (started) path.lineTo(op.x.f, op.y.f) else path.moveTo(op.x.f, op.y.f)
                    started = true
                }
                is ChartDisplay.Op.Arc -> {
                    rect.set((op.cx - op.r).f, (op.cy - op.r).f, (op.cx + op.r).f, (op.cy + op.r).f)
                    // Android's angles start at 3 o'clock; the contract's at 12, both clockwise (y down).
                    val start = Math.toDegrees(op.a0).toFloat() - 90f
                    val sweep = Math.toDegrees(op.a1 - op.a0).toFloat()
                    if (abs(sweep) >= 359.99f) {
                        // A whole circle: two halves (arcTo treats a full sweep as none). A line joins the current point.
                        path.arcTo(rect, start, sweep / 2f, !started)
                        path.arcTo(rect, start + sweep / 2f, sweep / 2f, false)
                    } else {
                        path.arcTo(rect, start, sweep, !started)
                    }
                    started = true
                }
                ChartDisplay.Op.Close -> {
                    path.close()
                    started = false
                }
            }
        }
        return path
    }

    /** The platform's system sans at weight 400 or 700. */
    private fun typeface(bold: Boolean): Typeface = typefaces.getOrPut(bold) {
        Typeface.create(Typeface.SANS_SERIF, if (bold) Typeface.BOLD else Typeface.NORMAL)
    }

    /** How a text run is drawn: the [label] (the text, or cut with an ellipsis), its horizontal [scaleX] and the [widthPx] it takes. */
    class TextFit(val label: CharSequence, val scaleX: Float, val widthPx: Float, val cut: Boolean)

    /**
     * Fits a run to its box by the contract: measured at its real pixel size (size × [k], the device pixels per point
     * the list was rendered for), scaled down horizontally to fit, to 80% at most; still too wide at 80%, it keeps 80%
     * and is cut with an ellipsis to the box. Measuring at 9 or 14 "pixels" and scaling the result up rounded each
     * glyph's advance, which made real text look 25% wider than the engine's box and cut it (R5e I3).
     */
    fun fit(t: ChartDisplay.Item.Text, k: Float): TextFit {
        text.typeface = typeface(t.bold)
        text.textSize = t.size.f * k
        text.textScaleX = 1f
        val width = t.width.f * k
        var label: CharSequence = t.text
        // Measured unscaled; the horizontal scale is applied by arithmetic (measureText's treatment of it varies).
        var drawn = text.measureText(t.text)
        var scaleX = 1f
        var cut = false
        if (width > 0f && drawn > width) {
            scaleX = maxOf(0.8f, width / drawn)
            if (drawn * scaleX > width + 0.01f) {
                // Still too wide at 80%: keep 80% and cut, ellipsis included, to the box at that scale.
                label = TextUtils.ellipsize(t.text, text, width / scaleX, TextUtils.TruncateAt.END)
                cut = true
                drawn = text.measureText(label, 0, label.length)
            }
            drawn *= scaleX
        }
        text.textScaleX = 1f
        return TextFit(label, scaleX, drawn, cut)
    }

    /** One text run: [fit] to its box, placed in it by its anchor, drawn at its real pixel size under a canvas scaled back to points. */
    private fun text(canvas: Canvas, t: ChartDisplay.Item.Text, k: Float) {
        if (t.text.isEmpty()) return
        val fit = fit(t, k)
        text.textSize = t.size.f * k
        text.color = t.color
        text.textScaleX = fit.scaleX
        // Inside the box by textAnchor, on the engine's width (the real run may be narrower than its box).
        val left = t.left.f * k
        val width = t.width.f * k
        val box = if (width > 0f) width else fit.widthPx
        val x = when (t.anchor) {
            ChartDisplay.Item.Text.Anchor.START -> left
            ChartDisplay.Item.Text.Anchor.MIDDLE -> left + box / 2f - fit.widthPx / 2f
            ChartDisplay.Item.Text.Anchor.END -> left + box - fit.widthPx
        }
        canvas.withSave {
            if (t.rotation != 0.0) rotate(t.rotation.f, t.x.f, t.y.f)
            scale(1f / k, 1f / k)
            drawText(fit.label, 0, fit.label.length, x, t.baseline.f * k, text)
        }
        text.textScaleX = 1f
    }

    /** "Data shortened": a small note at the chart's bottom-right, on a translucent band. */
    private fun note(canvas: Canvas, display: ChartDisplay, label: String) {
        text.typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
        text.textSize = 8f
        text.textScaleX = 1f
        val w = text.measureText(label) + 8f
        val h = 12f
        val x = (display.width.f - w - 4f).coerceAtLeast(0f)
        val y = (display.height.f - h - 4f).coerceAtLeast(0f)
        fill.color = 0xCC404040.toInt()
        rect.set(x, y, x + w, y + h)
        canvas.drawRoundRect(rect, 3f, 3f, fill)
        text.color = 0xFFFFFFFF.toInt()
        canvas.drawText(label, x + 4f, y + 9f, text)
    }

    private val Double.f: Float get() = toFloat()
}
