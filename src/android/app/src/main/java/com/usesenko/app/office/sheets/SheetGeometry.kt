package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange

/**
 * Where the grid draws each line on screen, in pixels, for one frame: a row header column and a
 * column header row, frozen rows and columns that never scroll, and the scrolling pane after them
 * at [scrollX], [scrollY] (points into the scrolling pane). [scale] is pixels per point (density × zoom).
 * Coordinates are left-to-right; a right-to-left sheet mirrors the whole canvas (see SheetPainter).
 * No Android types (JVM tests).
 */
class SheetGeometry(
    val rows: SheetAxis,
    val cols: SheetAxis,
    val frozenRows: Int,
    val frozenCols: Int,
    val scrollX: Double,
    val scrollY: Double,
    val scale: Double,
    val width: Float,
    val height: Float,
    val headerWidth: Float,
    val headerHeight: Float,
    /** Draw every row (column) with the frozen pane's mapping (true) or the scrolling pane's (false); null: by index. */
    private val paneRowsFrozen: Boolean? = null,
    private val paneColsFrozen: Boolean? = null,
) {
    val frozenWidth: Float = (cols.offset(frozenCols) * scale).toFloat()
    val frozenHeight: Float = (rows.offset(frozenRows) * scale).toFloat()

    /** Where the scrolling pane starts. */
    val paneX: Float = headerWidth + frozenWidth
    val paneY: Float = headerHeight + frozenHeight

    /**
     * This frame as one pane draws it: every line placed by that pane's mapping, so a merge or a selection that
     * crosses the freeze is one rectangle in each pane, clipped there (the R2 parked minor: its outline was drawn
     * in the pane of its top-left cell only, with the far edge in the other pane's coordinates).
     */
    fun forPane(rowsFrozen: Boolean, colsFrozen: Boolean): SheetGeometry = SheetGeometry(
        rows, cols, frozenRows, frozenCols, scrollX, scrollY, scale, width, height, headerWidth, headerHeight, rowsFrozen, colsFrozen,
    )

    /** One pane: its own mapping and the rectangle it draws in (left, top, right, bottom). */
    class Pane(val geometry: SheetGeometry, val left: Float, val top: Float, val right: Float, val bottom: Float) {
        val isEmpty: Boolean get() = right <= left || bottom <= top
    }

    /**
     * The panes that show, in drawing order: scrolling, frozen rows, frozen columns, and the corner where both meet.
     * The same rectangles and mappings SheetPainter draws with, so a hit test and an accessibility node agree with it.
     */
    fun panes(): List<Pane> = buildList {
        add(Pane(forPane(false, false), paneX, paneY, width, height))
        if (frozenRows > 0) add(Pane(forPane(true, false), paneX, headerHeight, width, paneY))
        if (frozenCols > 0) add(Pane(forPane(false, true), headerWidth, paneY, paneX, height))
        if (frozenRows > 0 && frozenCols > 0) add(Pane(forPane(true, true), headerWidth, headerHeight, paneX, paneY))
    }.filterNot { it.isEmpty }

    /** The pane holding the point ([x], [y] in left-to-right pixels), or null over the headers or outside the grid. */
    fun paneAt(x: Float, y: Float): Pane? = panes().firstOrNull { x >= it.left && x < it.right && y >= it.top && y < it.bottom }

    fun colX(col: Int): Float = if (paneColsFrozen ?: (col < frozenCols)) {
        headerWidth + (cols.offset(col) * scale).toFloat()
    } else {
        paneX + ((cols.offset(col) - cols.offset(frozenCols) - scrollX) * scale).toFloat()
    }

    fun rowY(row: Int): Float = if (paneRowsFrozen ?: (row < frozenRows)) {
        headerHeight + (rows.offset(row) * scale).toFloat()
    } else {
        paneY + ((rows.offset(row) - rows.offset(frozenRows) - scrollY) * scale).toFloat()
    }

    fun colWidth(col: Int): Float = (cols.size(col) * scale).toFloat()
    fun rowHeight(row: Int): Float = (rows.size(row) * scale).toFloat()

    /** The scrolling pane's visible columns and rows. */
    val visibleCols: IntRange
        get() {
            val start = cols.offset(frozenCols) + scrollX
            val span = maxOf(0.0, (width - paneX) / scale)
            return maxOf(frozenCols, cols.indexAt(start))..cols.indexAt(start + span)
        }

    val visibleRows: IntRange
        get() {
            val start = rows.offset(frozenRows) + scrollY
            val span = maxOf(0.0, (height - paneY) / scale)
            return maxOf(frozenRows, rows.indexAt(start))..rows.indexAt(start + span)
        }

    /** A cell's (or a merge's) rectangle: left, top, right, bottom. */
    fun rect(range: SheetRange): FloatArray {
        val left = colX(range.col)
        val top = rowY(range.row)
        val lastCol = range.col + range.cols - 1
        val lastRow = range.row + range.rows - 1
        return floatArrayOf(left, top, colX(lastCol) + colWidth(lastCol), rowY(lastRow) + rowHeight(lastRow))
    }

    fun rect(row: Int, col: Int): FloatArray =
        floatArrayOf(colX(col), rowY(row), colX(col) + colWidth(col), rowY(row) + rowHeight(row))

    /**
     * The pane a cell is drawn in (left, top, right, bottom): frozen rows between the column headers and [paneY], scrolled
     * ones from [paneY] to the grid's bottom; columns likewise. Drawing is clipped to it.
     */
    fun paneOf(row: Int, col: Int): FloatArray = floatArrayOf(
        if (col < frozenCols) headerWidth else paneX,
        if (row < frozenRows) headerHeight else paneY,
        if (col < frozenCols) paneX else width,
        if (row < frozenRows) paneY else height,
    )

    /**
     * What shows of a cell or a merge: in each pane it reaches, its rectangle as that pane draws it ([forPane]), clipped
     * to the pane; then the box around those pieces (a merge across the freeze shows as one strip). Null when none of it
     * shows. A cell's accessibility bounds are exactly this (R5c review I2): a row half under the frozen rows or the
     * headers reports only its visible part, and touch exploration finds the cell drawn under the finger.
     */
    fun visible(range: SheetRange): FloatArray? {
        val rowPanes = listOfNotNull(true.takeIf { range.row < frozenRows }, false.takeIf { range.row + range.rows > frozenRows })
        val colPanes = listOfNotNull(true.takeIf { range.col < frozenCols }, false.takeIf { range.col + range.cols > frozenCols })
        var out: FloatArray? = null
        for (rowsFrozen in rowPanes) {
            for (colsFrozen in colPanes) {
                val pane = floatArrayOf(
                    if (colsFrozen) headerWidth else paneX, if (rowsFrozen) headerHeight else paneY,
                    if (colsFrozen) paneX else width, if (rowsFrozen) paneY else height,
                )
                val piece = clip(forPane(rowsFrozen, colsFrozen).rect(range), pane) ?: continue
                out = out?.let { floatArrayOf(minOf(it[0], piece[0]), minOf(it[1], piece[1]), maxOf(it[2], piece[2]), maxOf(it[3], piece[3])) } ?: piece
            }
        }
        return out
    }

    /** What shows of a column's header (its pane's part of the header row), or null. */
    fun visibleColumnHeader(col: Int): FloatArray? {
        val pane = paneOf(0, col)
        return clip(floatArrayOf(colX(col), 0f, colX(col) + colWidth(col), headerHeight), floatArrayOf(pane[0], 0f, pane[2], headerHeight))
    }

    /** What shows of a row's header (its pane's part of the header column), or null. */
    fun visibleRowHeader(row: Int): FloatArray? {
        val pane = paneOf(row, 0)
        return clip(floatArrayOf(0f, rowY(row), headerWidth, rowY(row) + rowHeight(row)), floatArrayOf(0f, pane[1], headerWidth, pane[3]))
    }

    private fun clip(r: FloatArray, to: FloatArray): FloatArray? {
        val out = floatArrayOf(maxOf(r[0], to[0]), maxOf(r[1], to[1]), minOf(r[2], to[2]), minOf(r[3], to[3]))
        return out.takeIf { it[2] > it[0] && it[3] > it[1] }
    }

    /** The cell under a point (left-to-right pixels), or null over the headers. */
    fun cellAt(x: Float, y: Float): Pair<Int, Int>? {
        if (x < headerWidth || y < headerHeight) return null
        return rowAt(y) to colAt(x)
    }

    /** What a point over the headers picks: a column, a row, or the corner (select all). */
    sealed interface Header {
        data class Column(val col: Int) : Header
        data class Row(val row: Int) : Header
        data object Corner : Header
    }

    /** The header under a point (left-to-right pixels), or null over the cells. */
    fun headerAt(x: Float, y: Float): Header? = when {
        x < headerWidth && y < headerHeight -> Header.Corner
        y < headerHeight -> Header.Column(colAt(x))
        x < headerWidth -> Header.Row(rowAt(y))
        else -> null
    }

    /** A header border a pointer can drag: the right edge of a column, or the bottom edge of a row. */
    sealed interface Border {
        data class Column(val col: Int) : Border
        data class Row(val row: Int) : Border
    }

    /**
     * The header border within [slop] pixels of a point over the headers (left-to-right pixels): a column's right
     * edge in the column header row, a row's bottom edge in the row header column. Null elsewhere.
     */
    fun borderAt(x: Float, y: Float, slop: Float): Border? {
        if (y < headerHeight && x >= headerWidth) {
            val col = colAt(x)
            if (colX(col) + colWidth(col) - x <= slop) return Border.Column(col)
            if (x - colX(col) <= slop && x - slop > headerWidth) {
                val before = colAt(colX(col) - 0.5f)
                if (before < col) return Border.Column(before)
            }
            return null
        }
        if (x < headerWidth && y >= headerHeight) {
            val row = rowAt(y)
            if (rowY(row) + rowHeight(row) - y <= slop) return Border.Row(row)
            if (y - rowY(row) <= slop && y - slop > headerHeight) {
                val above = rowAt(rowY(row) - 0.5f)
                if (above < row) return Border.Row(above)
            }
        }
        return null
    }

    /** The column under [x] (a point left of the cells reads as the first column shown). */
    fun colAt(x: Float): Int = if (x < paneX) cols.indexAt(maxOf(0f, x - headerWidth) / scale)
    else cols.indexAt(cols.offset(frozenCols) + scrollX + (x - paneX) / scale)

    /** The row under [y] (a point above the cells reads as the first row shown). */
    fun rowAt(y: Float): Int = if (y < paneY) rows.indexAt(maxOf(0f, y - headerHeight) / scale)
    else rows.indexAt(rows.offset(frozenRows) + scrollY + (y - paneY) / scale)

    /**
     * The scroll (points) that brings a cell fully into the scrolling pane, changing as little as possible.
     * Frozen cells need none.
     */
    fun reveal(row: Int, col: Int): Pair<Double, Double> {
        var x = scrollX
        var y = scrollY
        val paneW = maxOf(0.0, (width - paneX) / scale)
        val paneH = maxOf(0.0, (height - paneY) / scale)
        if (col >= frozenCols) {
            val left = cols.offset(col) - cols.offset(frozenCols)
            val right = left + cols.size(col)
            if (left < x) x = left else if (right > x + paneW) x = minOf(left, right - paneW)
        }
        if (row >= frozenRows) {
            val top = rows.offset(row) - rows.offset(frozenRows)
            val bottom = top + rows.size(row)
            if (top < y) y = top else if (bottom > y + paneH) y = minOf(top, bottom - paneH)
        }
        return maxOf(0.0, x) to maxOf(0.0, y)
    }
}
