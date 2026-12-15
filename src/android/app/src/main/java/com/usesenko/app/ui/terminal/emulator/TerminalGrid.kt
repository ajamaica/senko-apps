package com.usesenko.app.ui.terminal.emulator

/** Mutable cell storage shared by the primary and alternate terminal pages. */
class TerminalBuffer(var cols: Int, var rows: Int, val maxScrollback: Int = 2000) {
    var grid: Array<Array<TerminalCell>> = Array(rows) { blankRow() }
        private set
    val scrollback = ArrayDeque<Array<TerminalCell>>()
    var scrollbackEnabled = true
    var cursorCol = 0
    var cursorRow = 0
    var wrapPending = false
    var scrollTop = 0
    var scrollBottom = rows - 1
    private var savedColumn = 0
    private var savedRow = 0
    private var savedStyle = CursorStyle()

    private fun blankRow() = Array(cols) { TerminalCell.BLANK }

    fun moveCursorTo(col: Int, row: Int) {
        cursorCol = col.coerceIn(0, cols - 1)
        cursorRow = row.coerceIn(0, rows - 1)
        wrapPending = false
    }
    fun moveCursorToColumn(col: Int) = moveCursorTo(col, cursorRow)
    fun moveCursorUp(n: Int) { cursorRow = (cursorRow - n).coerceAtLeast(scrollTop); wrapPending = false }
    fun moveCursorDown(n: Int) { cursorRow = (cursorRow + n).coerceAtMost(scrollBottom); wrapPending = false }
    fun moveCursorForward(n: Int) { cursorCol = (cursorCol + n).coerceAtMost(cols - 1); wrapPending = false }
    fun moveCursorBackward(n: Int) { cursorCol = (cursorCol - n).coerceAtLeast(0); wrapPending = false }

    fun saveCursor(style: CursorStyle) {
        savedColumn = cursorCol
        savedRow = cursorRow
        savedStyle = style.copy()
    }
    fun restoreCursor(): CursorStyle {
        moveCursorTo(savedColumn, savedRow)
        return savedStyle.copy()
    }

    fun writeChar(codePoint: Int, style: CursorStyle, autoWrap: Boolean) {
        if (wrapPending && autoWrap) {
            carriageReturn()
            lineFeed()
        }
        val width = characterWidth(codePoint)
        if (width == 2 && cursorCol == cols - 1) {
            if (autoWrap) {
                carriageReturn()
                lineFeed()
            } else cursorCol = (cols - 2).coerceAtLeast(0)
        }
        grid[cursorRow][cursorCol] = style.makeCell(codePoint, width)
        if (width == 2 && cursorCol + 1 < cols) {
            grid[cursorRow][cursorCol + 1] = style.makeCell(32).copy(isWideTrailer = true)
        }
        val next = cursorCol + width
        wrapPending = next >= cols
        cursorCol = next.coerceAtMost(cols - 1)
    }

    fun carriageReturn() = moveCursorTo(0, cursorRow)
    fun lineFeed() {
        if (cursorRow == scrollBottom) scrollUp(1) else cursorRow = (cursorRow + 1).coerceAtMost(rows - 1)
        wrapPending = false
    }
    fun reverseIndex() {
        if (cursorRow == scrollTop) scrollDown(1) else cursorRow = (cursorRow - 1).coerceAtLeast(0)
        wrapPending = false
    }

    fun scrollUp(n: Int) {
        repeat(n.coerceAtLeast(0)) {
            if (scrollbackEnabled) {
                scrollback.addLast(grid[scrollTop])
                while (scrollback.size > maxScrollback) scrollback.removeFirst()
            }
            for (row in scrollTop until scrollBottom) grid[row] = grid[row + 1]
            grid[scrollBottom] = blankRow()
        }
    }
    fun scrollDown(n: Int) {
        repeat(n.coerceAtLeast(0)) {
            for (row in scrollBottom downTo scrollTop + 1) grid[row] = grid[row - 1]
            grid[scrollTop] = blankRow()
        }
    }

    private fun clear(row: Int, first: Int, end: Int) {
        for (col in first until end) grid[row][col] = TerminalCell.BLANK
    }
    fun eraseInDisplay(mode: Int) {
        when (mode) {
            0 -> { clear(cursorRow, cursorCol, cols); for (row in cursorRow + 1 until rows) grid[row] = blankRow() }
            1 -> { for (row in 0 until cursorRow) grid[row] = blankRow(); clear(cursorRow, 0, cursorCol + 1) }
            2, 3 -> { for (row in 0 until rows) grid[row] = blankRow(); if (mode == 3) scrollback.clear() }
        }
    }
    fun eraseInLine(mode: Int) {
        when (mode) {
            0 -> clear(cursorRow, cursorCol, cols)
            1 -> clear(cursorRow, 0, cursorCol + 1)
            2 -> clear(cursorRow, 0, cols)
        }
    }
    fun eraseCharacters(n: Int) = clear(cursorRow, cursorCol, (cursorCol + n).coerceAtMost(cols))

    fun insertLines(n: Int) {
        if (cursorRow !in scrollTop..scrollBottom) return
        repeat(n.coerceAtLeast(0).coerceAtMost(scrollBottom - cursorRow + 1)) {
            for (row in scrollBottom downTo cursorRow + 1) grid[row] = grid[row - 1]
            grid[cursorRow] = blankRow()
        }
    }
    fun deleteLines(n: Int) {
        if (cursorRow !in scrollTop..scrollBottom) return
        repeat(n.coerceAtLeast(0).coerceAtMost(scrollBottom - cursorRow + 1)) {
            for (row in cursorRow until scrollBottom) grid[row] = grid[row + 1]
            grid[scrollBottom] = blankRow()
        }
    }
    fun insertCharacters(n: Int) {
        val count = n.coerceIn(0, cols - cursorCol)
        val row = grid[cursorRow]
        for (col in cols - 1 downTo cursorCol + count) row[col] = row[col - count]
        clear(cursorRow, cursorCol, cursorCol + count)
    }
    fun deleteCharacters(n: Int) {
        val count = n.coerceIn(0, cols - cursorCol)
        val row = grid[cursorRow]
        for (col in cursorCol until cols - count) row[col] = row[col + count]
        clear(cursorRow, cols - count, cols)
    }

    fun setScrollRegion(top: Int, bottom: Int) {
        val first = (top - 1).coerceIn(0, rows - 1)
        val last = (bottom - 1).coerceIn(0, rows - 1)
        if (first < last) { scrollTop = first; scrollBottom = last }
    }
    fun resize(newCols: Int, newRows: Int) {
        val previous = grid
        cols = newCols
        rows = newRows
        grid = Array(rows) { row -> Array(cols) { col -> previous.getOrNull(row)?.getOrNull(col) ?: TerminalCell.BLANK } }
        scrollTop = 0
        scrollBottom = rows - 1
        moveCursorTo(cursorCol, cursorRow)
    }
    fun tabForward() = moveCursorToColumn(((cursorCol / 8) + 1) * 8)

    companion object {
        // Exact public width intervals observed across all Unicode scalar positions.
        private val doubleWidth = arrayOf(
            4352..4447, 9001..9002, 9728..10175, 11008..11263, 11904..12350,
            12352..13247, 13312..19903, 19968..42191, 44032..55215, 63744..64255,
            65040..65135, 65281..65376, 65504..65510, 126976..129791, 131072..262143,
        )
        fun characterWidth(cp: Int): Int = if (doubleWidth.any { cp in it }) 2 else 1
    }
}
