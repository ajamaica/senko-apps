package com.usesenko.app.office.sheets

import kotlin.math.hypot
import android.graphics.Canvas
import androidx.core.graphics.withSave
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.PathEffect
import android.graphics.Picture
import android.text.TextUtils
import com.usesenko.app.office.sheets.charts.SheetChart
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.util.LruCache
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetStyle
import com.usesenko.app.office.sheets.core.SheetViewport

/** The grid's chrome colours (the cells use the file's own colours on white). ARGB. */
data class SheetChrome(
    val header: Int,
    val headerText: Int,
    val headerLine: Int,
    val selectedHeader: Int,
    val selectedHeaderText: Int,
    val selection: Int,
    val frozenLine: Int,
    /** The tint over a selected range (not its active cell), and the handles' fill and ring. */
    val rangeTint: Int = 0x1FAF451F,
    val handleRing: Int = 0xFFFFFFFF.toInt(),
    /** The cells' colours: the file's on white, or the dark-mode mapping (SheetPalette). */
    val palette: SheetPalette = SheetPalette(false, SheetPalette.WHITE, SheetPalette.BLACK, SheetPalette.LIGHT_GRIDLINE),
)

/**
 * Draws one frame of the grid on an Android [Canvas] with only the visible cells: fills, gridlines,
 * text in each cell's font, colour, alignment, wrap and rotation, borders, merges, the frozen panes
 * with their separator, the row and column headers and the selection. Holds per-grid caches (paints,
 * typefaces, wrapped text layouts), so make one per grid and draw on the main thread.
 */
class SheetPainter(private val density: Float) {
    private val fill = Paint()
    private val line = Paint().apply { style = Paint.Style.STROKE }
    private val text = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val headerText = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val typefaces = HashMap<String, Typeface>()

    /** Each drawn style's typeface, by identity: a frame never builds a key string per cell. */
    private val styleTypefaces = java.util.IdentityHashMap<SheetStyle.Font, Typeface>()
    private var defaultTypeface: Pair<String, Typeface>? = null
    private val metrics = Paint.FontMetrics()
    private val layouts = LruCache<String, StaticLayout>(256)

    /** The cells one pane draws, reused frame to frame (drawing is on the main thread only). */
    private val drawn = ArrayList<DrawCell>()
    private val dashes = HashMap<String, PathEffect>()

    /** The fill preview's dashes, and the marching ants' at each step of their march: made once, not per frame. */
    private val previewDash = DashPathEffect(floatArrayOf(4f * density, 3f * density), 0f)
    private val antsDash = Array(ANTS_STEPS) { step ->
        val dash = 4f * density
        DashPathEffect(floatArrayOf(dash, dash), step * 2f * dash / ANTS_STEPS)
    }

    /**
     * Everything one frame draws from. [rtl] mirrors the canvas; text is flipped back. [selection] is outlined, and
     * tinted except its [active] cell; [handles] draws its two round handles ([filling]: the bottom-right one is
     * the square fill handle); [fillPreview] is the dashed fill target; [copied] gets the marching ants at [antsPhase].
     */
    data class Frame(
        val geometry: SheetGeometry,
        val cells: SheetCells,
        val fontFamily: String,
        val fontSize: Double,
        val showGridlines: Boolean,
        val rtl: Boolean,
        val selection: SheetRange,
        val chrome: SheetChrome,
        val headerTextSize: Float,
        val active: SheetRange? = null,
        val handles: Boolean = false,
        /** A mouse or trackpad: one small square fill handle at the bottom-right corner instead of the round handles. */
        val pointerHandle: Boolean = false,
        /** The cell (or merge) under the pointer, lightly highlighted. */
        val hover: SheetRange? = null,
        /** A header border being dragged: the line where it will go. */
        val guide: Guide? = null,
        val filling: Boolean = false,
        val fillPreview: SheetRange? = null,
        val copied: SheetRange? = null,
        val antsPhase: Float = 0f,
        /** R5 wave 2: the sheet's charts, drawn above the cells at their anchors. */
        val charts: List<ChartDraw> = emptyList(),
        /** The auditing arrows (Trace Precedents, Dependents and Error), drawn above the cells. */
        val trace: List<SheetTools.Arrow> = emptyList(),
    )

    /**
     * One chart to draw: [chart] (its anchor), [picture] (its display list recorded in points; null while it renders),
     * whether it is [selected] (outline and handles), and for a chart GridCraft skipped, [title] and [message].
     */
    class ChartDraw(val chart: SheetChart, val picture: Picture?, val selected: Boolean, val title: String? = null, val message: String? = null)

    /** A resize guide: a vertical line at x = [at] (a column border) or a horizontal one at y = [at] (a row border). */
    data class Guide(val vertical: Boolean, val at: Float)

    fun draw(canvas: Canvas, f: Frame) {
        val g = f.geometry
        canvas.save()
        if (f.rtl) canvas.scale(-1f, 1f, g.width / 2f, 0f)
        val visibleRows = g.visibleRows
        val visibleCols = g.visibleCols
        val frozenRows = 0 until g.frozenRows
        val frozenCols = 0 until g.frozenCols
        // Panes, scrolling first; each is clipped so cells never spill into another pane or the headers.
        // Each pane draws with its own mapping (SheetGeometry.forPane), so what crosses the freeze lines up.
        pane(canvas, f.copy(geometry = g.forPane(false, false)), visibleRows, visibleCols, g.paneX, g.paneY, g.width, g.height)
        if (g.frozenRows > 0) pane(canvas, f.copy(geometry = g.forPane(true, false)), frozenRows, visibleCols, g.paneX, g.headerHeight, g.width, g.paneY)
        if (g.frozenCols > 0) pane(canvas, f.copy(geometry = g.forPane(false, true)), visibleRows, frozenCols, g.headerWidth, g.paneY, g.paneX, g.height)
        if (g.frozenRows > 0 && g.frozenCols > 0) {
            pane(canvas, f.copy(geometry = g.forPane(true, true)), frozenRows, frozenCols, g.headerWidth, g.headerHeight, g.paneX, g.paneY)
        }
        headers(canvas, f, visibleRows, visibleCols)
        // The frozen panes' separators.
        line.pathEffect = null
        line.color = f.chrome.frozenLine
        line.strokeWidth = 1.5f * density
        if (g.frozenCols > 0) canvas.drawLine(g.paneX, g.headerHeight, g.paneX, g.height, line)
        if (g.frozenRows > 0) canvas.drawLine(g.headerWidth, g.paneY, g.width, g.paneY, line)
        canvas.restore()
    }

    private fun pane(canvas: Canvas, f: Frame, rows: IntRange, cols: IntRange, left: Float, top: Float, right: Float, bottom: Float) {
        if (rows.isEmpty() || cols.isEmpty() || right <= left || bottom <= top) return
        val g = f.geometry
        canvas.save()
        canvas.clipRect(left, top, right, bottom)
        fill.color = f.chrome.palette.background
        canvas.drawRect(left, top, right, bottom, fill)
        if (f.showGridlines) {
            line.pathEffect = null
            line.color = f.chrome.palette.gridline
            line.strokeWidth = 1f
            for (c in cols) {
                val x = g.colX(c) + g.colWidth(c)
                canvas.drawLine(x, top, x, bottom, line)
            }
            for (r in rows) {
                val y = g.rowY(r) + g.rowHeight(r)
                canvas.drawLine(left, y, right, y, line)
            }
        }
        // Merges hide the gridlines inside them.
        for (m in f.cells.merges) {
            if (!intersects(m, rows, cols)) continue
            val rect = g.rect(m)
            fill.color = f.chrome.palette.background
            canvas.drawRect(rect[0] + 0.5f, rect[1] + 0.5f, rect[2] - 0.5f, rect[3] - 0.5f, fill)
        }
        // The pane's own cells, row by row (R5: looked up by place, never by walking every loaded cell), then the
        // top-left cells of merges that reach into the pane from outside it.
        val drawn = drawn
        drawn.clear()
        val anyMerges = f.cells.merges.isNotEmpty()
        for (r in rows) {
            for (c in cols) {
                val cell = f.cells.at(r, c) ?: continue
                // A cell covered by a merge (not its top-left one) is drawn by the merge.
                if (anyMerges && f.cells.mergeByAnchor[SheetCells.key(r, c)] == null && f.cells.mergeAt(r, c) != null) continue
                drawn += cell
            }
        }
        if (anyMerges) {
            for (m in f.cells.merges) {
                if (!intersects(m, rows, cols) || (m.row in rows && m.col in cols)) continue
                f.cells.at(m.row, m.col)?.let { drawn += it }
            }
        }
        for (cell in drawn) {
            val color = cell.style?.fill ?: continue
            val merge = if (anyMerges) f.cells.mergeByAnchor[SheetCells.key(cell.row, cell.col)] else null
            val rect = if (merge != null) g.rect(merge) else g.rect(cell.row, cell.col)
            fill.color = color.argb
            canvas.drawRect(rect[0], rect[1], rect[2], rect[3], fill)
        }
        for (cell in drawn) drawText(canvas, f, cell, cols)
        for (cell in drawn) drawBorders(canvas, f, cell)
        // The cell under the pointer.
        f.hover?.takeIf { intersects(it, rows, cols) }?.let { hover ->
            val rect = g.rect(hover)
            fill.color = f.chrome.rangeTint
            canvas.drawRect(rect[0], rect[1], rect[2], rect[3], fill)
        }
        // The selection: a tint over a range but its active cell, then the outline.
        if (intersects(f.selection, rows, cols)) {
            val rect = g.rect(f.selection)
            val active = f.active
            if (active != null && active != f.selection) {
                fill.color = f.chrome.rangeTint
                val a = g.rect(active)
                canvas.save()
                canvas.clipOutRect(a[0], a[1], a[2], a[3])
                canvas.drawRect(rect[0], rect[1], rect[2], rect[3], fill)
                canvas.restore()
            }
            line.pathEffect = null
            line.color = f.chrome.selection
            line.strokeWidth = 2f * density
            canvas.drawRect(rect[0] + density, rect[1] + density, rect[2] - density, rect[3] - density, line)
        }
        // The fill target while the fill handle is dragged: dashed.
        f.fillPreview?.takeIf { intersects(it, rows, cols) }?.let { target ->
            val rect = g.rect(target)
            line.color = f.chrome.selection
            line.strokeWidth = 1.5f * density
            line.pathEffect = previewDash
            canvas.drawRect(rect[0] + density, rect[1] + density, rect[2] - density, rect[3] - density, line)
            line.pathEffect = null
        }
        // R5 wave 2: the charts, above the cells, each clipped to this pane like the cells (so they freeze and scroll).
        for (c in f.charts) chart(canvas, f, c, left, top, right, bottom)
        for (arrow in f.trace) arrow(canvas, f, arrow, rows, cols)
        // The copy marker: marching ants until the paste or a new edit.
        f.copied?.takeIf { intersects(it, rows, cols) }?.let { copied ->
            val rect = g.rect(copied)
            line.strokeWidth = 2f * density
            line.color = f.chrome.handleRing
            line.pathEffect = null
            canvas.drawRect(rect[0] + density, rect[1] + density, rect[2] - density, rect[3] - density, line)
            line.color = f.chrome.selection
            line.pathEffect = antsDash[((f.antsPhase * ANTS_STEPS).toInt()).coerceIn(0, ANTS_STEPS - 1)]
            canvas.drawRect(rect[0] + density, rect[1] + density, rect[2] - density, rect[3] - density, line)
            line.pathEffect = null
        }
        canvas.restore()
    }

    /**
     * One auditing arrow in one pane: a dot in the first cell of the cells a formula reads (a block of them is
     * outlined), a line to the middle of the cell that reads them, and a head there. Excel's colours: blue; red from an
     * error's source.
     */
    private fun arrow(canvas: Canvas, f: Frame, arrow: SheetTools.Arrow, rows: IntRange, cols: IntRange) {
        val g = f.geometry
        val to = SheetRange(arrow.toRow, arrow.toCol, 1, 1)
        if (!intersects(arrow.from, rows, cols) && !intersects(to, rows, cols)) return
        // style: exception (Document and canvas content: Excel's tracer arrows are blue, and red from an error, on any theme)
        val color = if (arrow.kind == SheetTools.Arrow.Kind.ERROR) 0xFFD9362B.toInt() else 0xFF2F6FDE.toInt()
        val start = g.rect(arrow.from.row, arrow.from.col)
        val end = g.rect(arrow.toRow, arrow.toCol)
        val x0 = (start[0] + start[2]) / 2f
        val y0 = (start[1] + start[3]) / 2f
        val x1 = (end[0] + end[2]) / 2f
        val y1 = (end[1] + end[3]) / 2f
        line.pathEffect = null
        line.color = color
        line.strokeWidth = 1.5f * density
        val smooth = line.isAntiAlias
        line.isAntiAlias = true
        if (arrow.from.rows > 1 || arrow.from.cols > 1) {
            val block = g.rect(arrow.from)
            canvas.drawRect(block[0] + density, block[1] + density, block[2] - density, block[3] - density, line)
        }
        canvas.drawLine(x0, y0, x1, y1, line)
        fill.color = color
        val wasSmooth = fill.isAntiAlias
        fill.isAntiAlias = true
        canvas.drawCircle(x0, y0, 3f * density, fill)
        val length = hypot(x1 - x0, y1 - y0)
        if (length > 1f) {
            val ux = (x1 - x0) / length
            val uy = (y1 - y0) / length
            val head = 8f * density
            val half = 3.5f * density
            arrowHead.rewind()
            arrowHead.moveTo(x1, y1)
            arrowHead.lineTo(x1 - ux * head - uy * half, y1 - uy * head + ux * half)
            arrowHead.lineTo(x1 - ux * head + uy * half, y1 - uy * head - ux * half)
            arrowHead.close()
            canvas.drawPath(arrowHead, fill)
        }
        fill.isAntiAlias = wasSmooth
        line.isAntiAlias = smooth
    }

    private val arrowHead = android.graphics.Path()

    /**
     * One chart in one pane ([left], [top], [right], [bottom] its clip). A chart that doesn't meet the pane is skipped
     * (R5e I4): on a hardware canvas a recorded picture replays every operation whatever the clip, so the work of a
     * chart nobody can see is never done.
     */
    private fun chart(canvas: Canvas, f: Frame, c: ChartDraw, left: Float, top: Float, right: Float, bottom: Float) {
        val g = f.geometry
        val r = chartRect(g, c.chart)
        // The selection's outline and handles reach a few dp past the chart's edge.
        val margin = 8f * density
        if (r[2] + margin < left || r[0] - margin > right || r[3] + margin < top || r[1] - margin > bottom) return
        canvas.withSave {
            // A right-to-left sheet mirrors the whole canvas: the chart's own content is turned back to read normally.
            if (f.rtl) canvas.scale(-1f, 1f, (r[0] + r[2]) / 2f, 0f)
            val picture = c.picture
            if (picture != null && !c.chart.unsupported) {
                canvas.translate(r[0], r[1])
                canvas.scale(g.scale.toFloat(), g.scale.toFloat())
                canvas.drawPicture(picture)
            } else {
                // Not drawn yet, or a chart GridCraft skipped: a quiet placeholder with its title and why.
                fill.color = f.chrome.palette.background
                canvas.drawRect(r[0], r[1], r[2], r[3], fill)
                line.pathEffect = null
                line.color = f.chrome.headerLine
                line.strokeWidth = 1f * density
                canvas.drawRect(r[0], r[1], r[2], r[3], line)
                if (c.chart.unsupported) {
                    headerText.color = f.chrome.headerText
                    headerText.textSize = f.headerTextSize * 1.1f
                    headerText.isFakeBoldText = true
                    val cx = (r[0] + r[2]) / 2f
                    val cy = (r[1] + r[3]) / 2f
                    c.title?.let { canvas.drawText(TextUtils.ellipsize(it, headerText, r[2] - r[0] - 8f * density, TextUtils.TruncateAt.END).toString(), cx, cy - headerText.textSize * 0.6f, headerText) }
                    headerText.isFakeBoldText = false
                    headerText.textSize = f.headerTextSize
                    c.message?.let { canvas.drawText(TextUtils.ellipsize(it, headerText, r[2] - r[0] - 8f * density, TextUtils.TruncateAt.END).toString(), cx, cy + headerText.textSize * 1.2f, headerText) }
                }
            }
        }
        if (c.selected) {
            line.pathEffect = null
            line.color = f.chrome.selection
            line.strokeWidth = 2f * density
            canvas.drawRect(r[0], r[1], r[2], r[3], line)
            val radius = 4f * density
            fill.color = f.chrome.selection
            for (x in floatArrayOf(r[0], (r[0] + r[2]) / 2f, r[2])) {
                for (y in floatArrayOf(r[1], (r[1] + r[3]) / 2f, r[3])) {
                    if (x == (r[0] + r[2]) / 2f && y == (r[1] + r[3]) / 2f) continue
                    canvas.drawCircle(x, y, radius, fill)
                }
            }
        }
    }

    private fun intersects(r: SheetRange, rows: IntRange, cols: IntRange): Boolean =
        r.row <= rows.last && r.row + r.rows - 1 >= rows.first && r.col <= cols.last && r.col + r.cols - 1 >= cols.first

    // Text

    private fun typeface(family: String, bold: Boolean, italic: Boolean): Typeface {
        val key = "$family|$bold|$italic"
        return typefaces.getOrPut(key) {
            val style = when {
                bold && italic -> Typeface.BOLD_ITALIC
                bold -> Typeface.BOLD
                italic -> Typeface.ITALIC
                else -> Typeface.NORMAL
            }
            Typeface.create(Typeface.create(fontFor(family), Typeface.NORMAL), style)
        }
    }

    /** Office font names to the closest Android family; anything else is tried by name (falls back to sans). */
    private fun fontFor(family: String): String = when (family.lowercase()) {
        "times new roman", "cambria", "georgia", "garamond", "book antiqua", "palatino linotype" -> "serif"
        "courier new", "consolas", "lucida console", "courier" -> "monospace"
        else -> "sans-serif"
    }

    private fun drawText(canvas: Canvas, f: Frame, cell: DrawCell, paneCols: IntRange) {
        val c = cell.cell
        if (c.text.isEmpty()) return
        val g = f.geometry
        val s = g.scale
        val style = cell.style
        val font = style?.font
        val align = style?.align
        val merge = f.cells.mergeByAnchor[SheetCells.key(cell.row, cell.col)]
        val rect = if (merge != null) g.rect(merge) else g.rect(cell.row, cell.col)
        var left = rect[0]
        var right = rect[2]
        val top = rect[1]
        val bottom = rect[3]
        if (right - left < 1f || bottom - top < 1f) return
        text.typeface = when {
            font != null -> styleTypefaces[font] ?: typeface(font.family ?: f.fontFamily, font.bold, font.italic).also {
                // Each tile read brings new Font objects: bounded, so a long session doesn't grow it forever.
                if (styleTypefaces.size >= MAX_STYLE_TYPEFACES) styleTypefaces.clear()
                styleTypefaces[font] = it
            }
            defaultTypeface?.first == f.fontFamily -> defaultTypeface!!.second
            else -> typeface(f.fontFamily, false, false).also { defaultTypeface = f.fontFamily to it }
        }
        text.textSize = ((font?.size ?: f.fontSize) * s).toFloat().coerceAtLeast(1f)
        text.color = f.chrome.palette.text(c.color?.let(::namedColor) ?: font?.color?.argb, filled = style?.fill != null)
        text.isUnderlineText = font?.underline != null
        text.isStrikeThruText = font?.strike == true
        val pad = (2.0 * s).toFloat()
        val indent = ((align?.indent ?: 0) * 9.0 * s).toFloat()
        val wrap = align?.wrap == true || align?.horizontal == SheetStyle.Horizontal.JUSTIFY || align?.vertical == SheetStyle.Vertical.JUSTIFY
        val rotation = align?.rotation ?: 0
        var label = c.text
        // A number format's repeat fill (`*c`) fills the cell's width with its character.
        c.fill?.let { repeat ->
            val room = (right - left) - 2 * pad - text.measureText(label)
            val one = text.measureText(repeat.char)
            if (one > 0f && room > 0f) {
                val n = (room / one).toInt().coerceAtMost(2_000)
                val at = repeat.index.coerceIn(0, label.length)
                label = label.substring(0, at) + repeat.char.repeat(n) + label.substring(at)
            }
        }
        canvas.save()
        if (align?.stacked == true) {
            clip(canvas, f, left, top, right, bottom)
            drawStacked(canvas, f, label, left, top, right, bottom, pad)
            canvas.restore()
            return
        }
        if (rotation != 0) {
            clip(canvas, f, left, top, right, bottom)
            val cx = (left + right) / 2f
            val cy = (top + bottom) / 2f
            flipText(canvas, f, cx)
            canvas.rotate(-rotation.toFloat(), cx, cy)
            val w = text.measureText(label)
            val m = text.getFontMetrics(metrics).let { metrics }
            canvas.drawText(label, cx - w / 2f, cy - (m.ascent + m.descent) / 2f, text)
            canvas.restore()
            return
        }
        if (wrap) {
            clip(canvas, f, left, top, right, bottom)
            val width = (right - left - 2 * pad - indent).toInt().coerceAtLeast(1)
            val alignment = when (align?.horizontal) {
                SheetStyle.Horizontal.CENTER, SheetStyle.Horizontal.CENTER_CONTINUOUS, SheetStyle.Horizontal.DISTRIBUTED -> Layout.Alignment.ALIGN_CENTER
                SheetStyle.Horizontal.RIGHT -> Layout.Alignment.ALIGN_OPPOSITE
                else -> Layout.Alignment.ALIGN_NORMAL
            }
            val key = "${text.typeface.hashCode()}|${text.textSize}|${text.color}|${text.flags}|$width|$alignment|$label"
            val layout = layouts.get(key) ?: StaticLayout.Builder.obtain(label, 0, label.length, TextPaint(text), width)
                .setAlignment(alignment).setIncludePad(false).build().also { layouts.put(key, it) }
            val h = layout.height.toFloat()
            val y = when (align?.vertical) {
                SheetStyle.Vertical.TOP -> top + pad
                SheetStyle.Vertical.CENTER, SheetStyle.Vertical.DISTRIBUTED, SheetStyle.Vertical.JUSTIFY -> (top + bottom - h) / 2f
                else -> bottom - pad - h
            }
            flipText(canvas, f, (left + right) / 2f)
            canvas.translate(left + pad + indent, maxOf(top, y))
            layout.draw(canvas)
            canvas.restore()
            return
        }
        // One line. Shrink to fit, when the style asks.
        var w = text.measureText(label)
        val room = right - left - 2 * pad - indent
        if (align?.shrink == true && w > room && room > 0f) {
            text.textSize = text.textSize * room / w
            w = text.measureText(label)
        }
        val h = align?.horizontal
        // Left-aligned text (not numbers) runs on over empty cells to its right, as in Excel.
        if (h == null && c.kind == SheetViewport.Kind.TEXT && merge == null && w > room) {
            var next = cell.col + 1
            var edge = right
            val last = minOf(paneCols.last + 1, cell.col + MAX_OVERFLOW_COLS)
            while (next <= last && edge - left - 2 * pad < w) {
                val neighbour = f.cells.at(cell.row, next)
                if (neighbour != null && neighbour.cell.text.isNotEmpty()) break
                edge += g.colWidth(next)
                next++
            }
            right = edge
        }
        val x = when (h) {
            SheetStyle.Horizontal.RIGHT -> right - pad - w - indent
            SheetStyle.Horizontal.CENTER, SheetStyle.Horizontal.CENTER_CONTINUOUS, SheetStyle.Horizontal.DISTRIBUTED -> (left + right - w) / 2f
            else -> left + pad + indent
        }
        val m = text.getFontMetrics(metrics).let { metrics }
        val baseline = when (align?.vertical) {
            SheetStyle.Vertical.TOP -> top + pad - m.ascent
            SheetStyle.Vertical.CENTER, SheetStyle.Vertical.JUSTIFY, SheetStyle.Vertical.DISTRIBUTED -> (top + bottom) / 2f - (m.ascent + m.descent) / 2f
            else -> bottom - pad - m.descent
        }
        // Text that fits needs no clip (most cells): fewer canvas operations per frame.
        if (x < left || x + w > right || text.textSize > bottom - top) clip(canvas, f, left, top, right, bottom)
        flipText(canvas, f, x + w / 2f)
        if (h == SheetStyle.Horizontal.FILL && w > 0f) {
            // Fill repeats the content across the cell.
            var at = left + pad
            while (at + w <= right - pad + 0.5f) {
                canvas.drawText(label, at, baseline, text)
                at += w
            }
        } else {
            canvas.drawText(label, x, baseline, text)
        }
        if (font?.underline == SheetStyle.Underline.DOUBLE) {
            line.pathEffect = null
            line.color = text.color
            line.strokeWidth = maxOf(1f, text.textSize / 18f)
            val y = baseline + text.textSize / 6f
            canvas.drawLine(x, y, x + w, y, line)
        }
        canvas.restore()
    }

    private fun clip(canvas: Canvas, f: Frame, left: Float, top: Float, right: Float, bottom: Float) {
        canvas.clipRect(left, top, right, bottom)
    }

    /** Text on a mirrored (right-to-left) canvas is flipped back around [cx], so it reads normally. */
    private fun flipText(canvas: Canvas, f: Frame, cx: Float) {
        if (f.rtl) canvas.scale(-1f, 1f, cx, 0f)
    }

    private fun drawStacked(canvas: Canvas, f: Frame, label: String, left: Float, top: Float, right: Float, bottom: Float, pad: Float) {
        val m = text.getFontMetrics(metrics).let { metrics }
        val lineHeight = m.descent - m.ascent
        var y = top + pad - m.ascent
        val cx = (left + right) / 2f
        flipText(canvas, f, cx)
        var i = 0
        while (i < label.length && y < bottom + lineHeight) {
            val end = label.offsetByCodePoints(i, 1)
            val ch = label.substring(i, end)
            canvas.drawText(ch, cx - text.measureText(ch) / 2f, y, text)
            y += lineHeight
            i = end
        }
    }

    // Borders

    private fun drawBorders(canvas: Canvas, f: Frame, cell: DrawCell) {
        val borders = cell.style?.borders ?: return
        val g = f.geometry
        val merge = f.cells.mergeByAnchor[SheetCells.key(cell.row, cell.col)]
        val r = if (merge != null) g.rect(merge) else g.rect(cell.row, cell.col)
        val p = f.chrome.palette
        val filled = cell.style?.fill != null
        val lastRow = merge?.let { it.row + it.rows - 1 } ?: cell.row
        val lastCol = merge?.let { it.col + it.cols - 1 } ?: cell.col
        // Dark mode: a border next to a filled cell (this one or the one across the side) keeps its file colour.
        fun nextToFill(row: Int, col: Int) = filled || (p.dark && filledAt(f.cells, row, col))
        borders.top?.let { side(canvas, g.scale, it, p.border(it.color?.argb, nextToFill(cell.row - 1, cell.col)), r[0], r[1], r[2], r[1], horizontal = true) }
        borders.bottom?.let { side(canvas, g.scale, it, p.border(it.color?.argb, nextToFill(lastRow + 1, cell.col)), r[0], r[3], r[2], r[3], horizontal = true) }
        borders.left?.let { side(canvas, g.scale, it, p.border(it.color?.argb, nextToFill(cell.row, cell.col - 1)), r[0], r[1], r[0], r[3], horizontal = false) }
        borders.right?.let { side(canvas, g.scale, it, p.border(it.color?.argb, nextToFill(cell.row, lastCol + 1)), r[2], r[1], r[2], r[3], horizontal = false) }
    }

    /** Whether the cell (or the merge holding it) has a fill. */
    private fun filledAt(cells: SheetCells, row: Int, col: Int): Boolean {
        if (row < 0 || col < 0) return false
        val anchor = cells.mergeAt(row, col)
        val cell = if (anchor != null) cells.at(anchor.row, anchor.col) else cells.at(row, col)
        return cell?.style?.fill != null
    }

    private fun side(canvas: Canvas, scale: Double, border: SheetStyle.Border, color: Int, x0: Float, y0: Float, x1: Float, y1: Float, horizontal: Boolean) {
        val style = border.style
        val points = when (style) {
            SheetStyle.BorderStyle.HAIR -> 0.5
            SheetStyle.BorderStyle.THIN, SheetStyle.BorderStyle.DASHED, SheetStyle.BorderStyle.DOTTED,
            SheetStyle.BorderStyle.DASH_DOT, SheetStyle.BorderStyle.DASH_DOT_DOT -> 0.75
            SheetStyle.BorderStyle.THICK -> 2.25
            SheetStyle.BorderStyle.DOUBLE -> 0.75
            else -> 1.5
        }
        line.color = color
        line.strokeWidth = maxOf(1f, (points * scale).toFloat())
        line.pathEffect = dash(style, scale)
        if (style == SheetStyle.BorderStyle.DOUBLE) {
            val gap = maxOf(1.5f, (1.0 * scale).toFloat())
            if (horizontal) {
                canvas.drawLine(x0, y0 - gap, x1, y1 - gap, line)
                canvas.drawLine(x0, y0 + gap, x1, y1 + gap, line)
            } else {
                canvas.drawLine(x0 - gap, y0, x1 - gap, y1, line)
                canvas.drawLine(x0 + gap, y0, x1 + gap, y1, line)
            }
        } else {
            canvas.drawLine(x0, y0, x1, y1, line)
        }
        line.pathEffect = null
    }

    private fun dash(style: SheetStyle.BorderStyle, scale: Double): PathEffect? {
        val pattern = when (style) {
            SheetStyle.BorderStyle.DASHED, SheetStyle.BorderStyle.MEDIUM_DASHED -> floatArrayOf(3f, 1.5f)
            SheetStyle.BorderStyle.DOTTED -> floatArrayOf(0.75f, 0.75f)
            SheetStyle.BorderStyle.HAIR -> floatArrayOf(0.5f, 0.5f)
            SheetStyle.BorderStyle.DASH_DOT, SheetStyle.BorderStyle.MEDIUM_DASH_DOT, SheetStyle.BorderStyle.SLANT_DASH_DOT ->
                floatArrayOf(3f, 1f, 1f, 1f)
            SheetStyle.BorderStyle.DASH_DOT_DOT, SheetStyle.BorderStyle.MEDIUM_DASH_DOT_DOT -> floatArrayOf(3f, 1f, 1f, 1f, 1f, 1f)
            else -> return null
        }
        val px = scale.toFloat().coerceAtLeast(1f)
        val key = "${style.name}|$px"
        return dashes.getOrPut(key) { DashPathEffect(FloatArray(pattern.size) { pattern[it] * px }, 0f) }
    }

    // Headers

    private fun headers(canvas: Canvas, f: Frame, visibleRows: IntRange, visibleCols: IntRange) {
        val g = f.geometry
        val c = f.chrome
        val sel = f.selection
        headerText.textSize = f.headerTextSize
        val m = headerText.getFontMetrics(metrics).let { metrics }
        line.pathEffect = null
        line.strokeWidth = 1f
        // Column headers.
        canvas.save()
        canvas.clipRect(g.headerWidth, 0f, g.width, g.headerHeight)
        fill.color = c.header
        canvas.drawRect(g.headerWidth, 0f, g.width, g.headerHeight, fill)
        val cols = (0 until g.frozenCols) + visibleCols
        for (col in cols) {
            val x = g.colX(col)
            val w = g.colWidth(col)
            if (w <= 0f) continue
            if (col < g.frozenCols || x + w > g.paneX) {
                canvas.save()
                if (col >= g.frozenCols) canvas.clipRect(g.paneX, 0f, g.width, g.headerHeight)
                val selected = col in sel.col until sel.col + sel.cols
                if (selected) {
                    fill.color = c.selectedHeader
                    canvas.drawRect(x, 0f, x + w, g.headerHeight, fill)
                }
                headerText.color = if (selected) c.selectedHeaderText else c.headerText
                headerText.isFakeBoldText = selected
                canvas.save()
                flipText(canvas, f, x + w / 2f)
                canvas.drawText(columnName(col), x + w / 2f, g.headerHeight / 2f - (m.ascent + m.descent) / 2f, headerText)
                canvas.restore()
                line.color = c.headerLine
                canvas.drawLine(x + w, 0f, x + w, g.headerHeight, line)
                canvas.restore()
            }
        }
        canvas.restore()
        // Row headers.
        canvas.save()
        canvas.clipRect(0f, g.headerHeight, g.headerWidth, g.height)
        fill.color = c.header
        canvas.drawRect(0f, g.headerHeight, g.headerWidth, g.height, fill)
        val rows = (0 until g.frozenRows) + visibleRows
        for (row in rows) {
            val y = g.rowY(row)
            val h = g.rowHeight(row)
            if (h <= 0f) continue
            if (row < g.frozenRows || y + h > g.paneY) {
                canvas.save()
                if (row >= g.frozenRows) canvas.clipRect(0f, g.paneY, g.headerWidth, g.height)
                val selected = row in sel.row until sel.row + sel.rows
                if (selected) {
                    fill.color = c.selectedHeader
                    canvas.drawRect(0f, y, g.headerWidth, y + h, fill)
                }
                headerText.color = if (selected) c.selectedHeaderText else c.headerText
                headerText.isFakeBoldText = selected
                canvas.save()
                flipText(canvas, f, g.headerWidth / 2f)
                canvas.drawText((row + 1).toString(), g.headerWidth / 2f, y + h / 2f - (m.ascent + m.descent) / 2f, headerText)
                canvas.restore()
                line.color = c.headerLine
                canvas.drawLine(0f, y + h, g.headerWidth, y + h, line)
                canvas.restore()
            }
        }
        canvas.restore()
        // The corner and the headers' edges.
        fill.color = c.header
        canvas.drawRect(0f, 0f, g.headerWidth, g.headerHeight, fill)
        line.color = c.headerLine
        canvas.drawLine(g.headerWidth, 0f, g.headerWidth, g.height, line)
        canvas.drawLine(0f, g.headerHeight, g.width, g.headerHeight, line)
        // A selected chart owns the handles; a cell handle under any chart is left out, as Excel keeps cells under charts (R5e M12).
        if (f.handles && f.charts.none { it.selected }) handles(canvas, f)
        f.guide?.let { guide ->
            line.pathEffect = previewDash
            line.color = f.chrome.selection
            line.strokeWidth = 1.5f * density
            if (guide.vertical) canvas.drawLine(guide.at, 0f, guide.at, g.height, line) else canvas.drawLine(0f, guide.at, g.width, guide.at, line)
            line.pathEffect = null
        }
    }

    /**
     * The selection's two round handles, at its top-left and bottom-right corners, over the cells (never over
     * the headers); in fill mode the bottom-right one is a square, the fill handle. Placed by [handlePoints].
     */
    private fun handles(canvas: Canvas, f: Frame) {
        val g = f.geometry
        val (start, end) = handlePoints(g, f.selection)
        val radius = HANDLE_RADIUS_DP * density
        fun covered(point: FloatArray): Boolean {
            val pane = g.paneAt(point[0], point[1]) ?: return false
            return f.charts.any { c ->
                val r = chartRect(pane.geometry, c.chart)
                point[0] >= r[0] && point[0] <= r[2] && point[1] >= r[1] && point[1] <= r[3]
            }
        }
        canvas.save()
        canvas.clipRect(g.headerWidth, g.headerHeight, g.width, g.height)
        line.pathEffect = null
        line.strokeWidth = 2f * density
        if (f.pointerHandle) {
            if (covered(end)) {
                canvas.restore()
                return
            }
            // Excel's fill handle: a small square on the corner, ringed so it shows on any fill.
            val half = POINTER_HANDLE_RADIUS_DP * density
            fill.color = f.chrome.selection
            line.color = f.chrome.handleRing
            line.strokeWidth = 1f * density
            canvas.drawRect(end[0] - half, end[1] - half, end[0] + half, end[1] + half, line)
            canvas.drawRect(end[0] - half, end[1] - half, end[0] + half, end[1] + half, fill)
            canvas.restore()
            return
        }
        for ((i, point) in listOf(start, end).withIndex()) {
            if (covered(point)) continue
            fill.color = f.chrome.selection
            line.color = f.chrome.handleRing
            if (i == 1 && f.filling) {
                val half = radius * 1.1f
                canvas.drawRect(point[0] - half, point[1] - half, point[0] + half, point[1] + half, fill)
                canvas.drawRect(point[0] - half, point[1] - half, point[0] + half, point[1] + half, line)
            } else if (!f.filling) {
                canvas.drawCircle(point[0], point[1], radius, fill)
                canvas.drawCircle(point[0], point[1], radius, line)
            }
        }
        canvas.restore()
    }

    companion object {

        /** Fonts remembered by identity before the map starts again (the typefaces themselves stay cached by name). */
        private const val MAX_STYLE_TYPEFACES = 512

        /** How far text may run on over empty cells. */
        private const val MAX_OVERFLOW_COLS = 32

        /** A number format's colour (`[Red]`, `[Color 10]`), as ARGB, or null when unknown. */
        fun namedColor(name: String): Int? {
            val lower = name.lowercase()
            NAMED[lower]?.let { return it }
            if (lower.startsWith("color")) {
                val n = lower.removePrefix("color").trim().toIntOrNull() ?: return null
                return PALETTE.getOrNull(n - 1)?.let { it or (0xFF shl 24) }
            }
            return null
        }

        private val NAMED = mapOf(
            "black" to 0xFF000000.toInt(), "blue" to 0xFF0000FF.toInt(), "cyan" to 0xFF00FFFF.toInt(),
            "green" to 0xFF00FF00.toInt(), "magenta" to 0xFFFF00FF.toInt(), "red" to 0xFFFF0000.toInt(),
            "white" to 0xFFFFFFFF.toInt(), "yellow" to 0xFFFFFF00.toInt(),
        )

        /** Excel's default 56-colour palette, for `[Color n]`. */
        private val PALETTE = intArrayOf(
            0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF,
            0x800000, 0x008000, 0x000080, 0x808000, 0x800080, 0x008080, 0xC0C0C0, 0x808080,
            0x9999FF, 0x993366, 0xFFFFCC, 0xCCFFFF, 0x660066, 0xFF8080, 0x0066CC, 0xCCCCFF,
            0x000080, 0xFF00FF, 0xFFFF00, 0x00FFFF, 0x800080, 0x800000, 0x008080, 0x0000FF,
            0x00CCFF, 0xCCFFFF, 0xCCFFCC, 0xFFFF99, 0x99CCFF, 0xFF99CC, 0xCC99FF, 0xFFCC99,
            0x3366FF, 0x33CCCC, 0x99CC00, 0xFFCC00, 0xFF9900, 0xFF6600, 0x666699, 0x969696,
            0x003366, 0x339966, 0x003300, 0x333300, 0x993300, 0x993366, 0x333399, 0x333333,
        )
    }
}


/** The handles' drawn radius; a touch within [HANDLE_TOUCH_DP] of one picks it. */
const val HANDLE_RADIUS_DP = 7f
const val HANDLE_TOUCH_DP = 24f

/** The pointer's square fill handle, half its side. */
const val POINTER_HANDLE_RADIUS_DP = 3f

/**
 * Where a selection's handles sit, in left-to-right pixels: its top-left and bottom-right corners, each placed
 * by the pane its cell is in (a range across the freeze has a corner in each).
 */
fun handlePoints(g: SheetGeometry, range: SheetRange): Pair<FloatArray, FloatArray> {
    val lastRow = range.row + range.rows - 1
    val lastCol = range.col + range.cols - 1
    val start = floatArrayOf(g.colX(range.col), g.rowY(range.row))
    val end = floatArrayOf(g.colX(lastCol) + g.colWidth(lastCol), g.rowY(lastRow) + g.rowHeight(lastRow))
    return start to end
}

/** Steps of one march of the copy marker's ants (a cached dash effect each). */
private const val ANTS_STEPS = 16

/** Where [chart] sits in [g]'s mapping (a pane's, or by index): left, top, right, bottom, in left-to-right pixels. */
fun chartRect(g: SheetGeometry, chart: SheetChart): FloatArray {
    val a = chart.anchor
    val left = g.colX(a.col) + (a.dx * g.scale).toFloat()
    val top = g.rowY(a.row) + (a.dy * g.scale).toFloat()
    return floatArrayOf(left, top, left + (a.width * g.scale).toFloat(), top + (a.height * g.scale).toFloat())
}
