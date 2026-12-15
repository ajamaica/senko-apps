package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange

/**
 * What the grid has selected: a [range], its active cell ([row], [col], where typing goes and what the
 * formula bar shows) and whether whole rows, whole columns or the whole sheet were picked from the headers.
 * No Android types (JVM tests). iOS mirror: SheetSelection.swift.
 */
data class SheetSelection(val range: SheetRange, val row: Int, val col: Int, val kind: Kind = Kind.CELLS) {
    enum class Kind { CELLS, ROWS, COLUMNS, ALL }

    val lastRow: Int get() = range.row + range.rows - 1
    val lastCol: Int get() = range.col + range.cols - 1
    val isSingleCell: Boolean get() = range.rows == 1 && range.cols == 1

    fun contains(r: Int, c: Int): Boolean = r in range.row..lastRow && c in range.col..lastCol

    /** The range in A1 ("B2", "A1:C3"), as every command's `range` takes it. */
    val a1: String get() = a1(range)

    /** The active cell in A1. */
    val active: String get() = cellName(row, col)

    /** The selected rows as `home.insertRows` takes them ("2:5"). */
    val rowsSpec: String get() = "${range.row + 1}:${lastRow + 1}"

    /** The selected columns as `home.insertColumns` takes them ("B:D"). */
    val colsSpec: String get() = "${columnName(range.col)}:${columnName(lastCol)}"

    /**
     * Grown to cover every merge it touches (a merge is selected whole, as Excel does), repeated until no merge
     * sticks out. A cell selection whose active cell is inside a merge moves it to the merge's top-left cell.
     */
    fun expanded(merges: List<SheetRange>): SheetSelection {
        if (merges.isEmpty() || kind != Kind.CELLS) return this
        var r = range
        var grew = true
        while (grew) {
            grew = false
            for (m in merges) {
                if (!intersects(r, m) || covers(r, m)) continue
                r = union(r, m)
                grew = true
            }
        }
        val anchor = merges.firstOrNull { it.row <= row && row < it.row + it.rows && it.col <= col && col < it.col + it.cols }
        return copy(range = r, row = anchor?.row ?: row, col = anchor?.col ?: col)
    }

    /**
     * The range a command acts on. Cells are sent as they are. Whole rows, columns or the sheet keep where they
     * start (a copied column C is `C1:…`, so its paste into column E lines up with it, and Fill Down starts
     * from row 1) and are cut only at their far end, to the [used] range's last row and column: a
     * million-row copy would be refused. Nothing used past the start: just the first cell.
     */
    fun commandRange(used: SheetRange?): SheetRange {
        if (kind == Kind.CELLS) return range
        val lastUsedRow = used?.let { it.row + it.rows - 1 } ?: -1
        val lastUsedCol = used?.let { it.col + it.cols - 1 } ?: -1
        val endRow = if (kind == Kind.ROWS) lastRow else minOf(lastRow, lastUsedRow)
        val endCol = if (kind == Kind.COLUMNS) lastCol else minOf(lastCol, lastUsedCol)
        return SheetRange(range.row, range.col, maxOf(1, endRow - range.row + 1), maxOf(1, endCol - range.col + 1))
    }

    /**
     * The range Sort and Filter act on: whole rows, columns or the sheet cut at BOTH ends to the [used] range, so the
     * header row is the first used row (a range from row 1 over blank rows breaks header detection). Cells are sent
     * as they are. Copy, paste, fill and clear keep their start ([commandRange]). Nothing used: [commandRange].
     */
    fun dataRange(used: SheetRange?): SheetRange {
        if (kind == Kind.CELLS || used == null) return commandRange(used)
        val overlap = intersection(range, used) ?: return commandRange(used)
        return overlap
    }

    /**
     * Shift+arrow and Shift-click: the range from the active cell (which stays) to [row], [col], as Excel extends a
     * selection. Whole rows, columns and the sheet become cells first.
     */
    fun extendedTo(row: Int, col: Int): SheetSelection = between(this.row, this.col, row, col, this.row, this.col)

    /**
     * The corner Shift+arrows move: the one opposite the active cell (the bottom-right one while the active cell is
     * the top-left). Cells only.
     */
    val farCorner: Pair<Int, Int>
        get() = (if (row == range.row) lastRow else range.row) to (if (col == range.col) lastCol else range.col)

    companion object {
        fun cell(row: Int, col: Int): SheetSelection = SheetSelection(SheetRange(row, col, 1, 1), row, col)

        /** The rectangle between two corners, active at [activeRow], [activeCol] (default: the first corner). */
        fun between(r1: Int, c1: Int, r2: Int, c2: Int, activeRow: Int = r1, activeCol: Int = c1): SheetSelection {
            val top = clampRow(minOf(r1, r2))
            val left = clampCol(minOf(c1, c2))
            val bottom = clampRow(maxOf(r1, r2))
            val right = clampCol(maxOf(c1, c2))
            return SheetSelection(SheetRange(top, left, bottom - top + 1, right - left + 1), clampRow(activeRow), clampCol(activeCol))
        }

        /** Whole rows [from]..[to] (either order), active in column A of the first one tapped, as Excel does. */
        fun rows(from: Int, to: Int): SheetSelection {
            val top = clampRow(minOf(from, to))
            val bottom = clampRow(maxOf(from, to))
            return SheetSelection(SheetRange(top, 0, bottom - top + 1, SheetAxis.MAX_COLS), clampRow(from), 0, Kind.ROWS)
        }

        /** Whole columns [from]..[to] (either order), active in row 1 of the first one tapped, as Excel does. */
        fun columns(from: Int, to: Int): SheetSelection {
            val left = clampCol(minOf(from, to))
            val right = clampCol(maxOf(from, to))
            return SheetSelection(SheetRange(0, left, SheetAxis.MAX_ROWS, right - left + 1), 0, clampCol(from), Kind.COLUMNS)
        }

        fun all(): SheetSelection = SheetSelection(SheetRange(0, 0, SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS), 0, 0, Kind.ALL)

        fun a1(r: SheetRange): String {
            val first = cellName(r.row, r.col)
            return if (r.rows == 1 && r.cols == 1) first else first + ":" + cellName(r.row + r.rows - 1, r.col + r.cols - 1)
        }

        /**
         * The fill handle's target while dragging to ([row], [col]): the [source] grown down or right, whichever
         * way the finger went further past its edge (Excel fills one direction at a time). Null while the finger
         * is still over the source or went up or left (Part 1 fills down and right only).
         */
        fun fillTarget(source: SheetRange, row: Int, col: Int): SheetRange? {
            val down = row - (source.row + source.rows - 1)
            val right = col - (source.col + source.cols - 1)
            return when {
                down <= 0 && right <= 0 -> null
                down >= right -> SheetRange(source.row, source.col, source.rows + down, source.cols)
                else -> SheetRange(source.row, source.col, source.rows, source.cols + right)
            }?.let { clamp(it) }
        }

        /** Where the selection goes after its rows or columns were deleted: the nearest cell still there. */
        fun afterDelete(sel: SheetSelection): SheetSelection = cell(clampRow(sel.range.row), clampCol(sel.range.col))

        private fun clamp(r: SheetRange): SheetRange {
            val rows = minOf(r.rows, SheetAxis.MAX_ROWS - r.row)
            val cols = minOf(r.cols, SheetAxis.MAX_COLS - r.col)
            return SheetRange(r.row, r.col, rows, cols)
        }

        private fun clampRow(r: Int) = r.coerceIn(0, SheetAxis.MAX_ROWS - 1)
        private fun clampCol(c: Int) = c.coerceIn(0, SheetAxis.MAX_COLS - 1)

        fun intersects(a: SheetRange, b: SheetRange): Boolean =
            a.row < b.row + b.rows && b.row < a.row + a.rows && a.col < b.col + b.cols && b.col < a.col + a.cols

        private fun covers(outer: SheetRange, inner: SheetRange): Boolean =
            inner.row >= outer.row && inner.col >= outer.col &&
                inner.row + inner.rows <= outer.row + outer.rows && inner.col + inner.cols <= outer.col + outer.cols

        private fun union(a: SheetRange, b: SheetRange): SheetRange {
            val top = minOf(a.row, b.row)
            val left = minOf(a.col, b.col)
            val bottom = maxOf(a.row + a.rows, b.row + b.rows)
            val right = maxOf(a.col + a.cols, b.col + b.cols)
            return SheetRange(top, left, bottom - top, right - left)
        }

        fun intersection(a: SheetRange, b: SheetRange): SheetRange? {
            if (!intersects(a, b)) return null
            val top = maxOf(a.row, b.row)
            val left = maxOf(a.col, b.col)
            val bottom = minOf(a.row + a.rows, b.row + b.rows)
            val right = minOf(a.col + a.cols, b.col + b.cols)
            return SheetRange(top, left, bottom - top, right - left)
        }
    }
}
