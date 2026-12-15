import Foundation

/// One screen: a grid of cells, its cursor, scroll region and scrollback.
///
/// The emulator owns a primary buffer (with scrollback) and an alternate one
/// (without). Rows and columns are 0-based.
final class TerminalBuffer {
    /// Cursor position and pen saved by `ESC 7`, `CSI s` and mode 1048/1049.
    struct SavedCursor {
        var row: Int
        var col: Int
        var style: TerminalStyle
    }

    private(set) var cols: Int
    private(set) var rows: Int
    var grid: [[TerminalCell]]

    var cursorRow = 0
    var cursorCol = 0
    /// Set when a character was written in the last column; the next printed
    /// character wraps first (with auto-wrap on).
    var wrapPending = false

    /// Scroll region, inclusive.
    private(set) var scrollTop = 0
    private(set) var scrollBottom: Int

    var savedCursor: SavedCursor?

    /// Lines scrolled off the top of the region, oldest first. Each keeps the
    /// width it had when it was saved.
    private(set) var scrollback: [[TerminalCell]] = []
    let maxScrollback: Int
    /// Counts lines dropped from the front of `scrollback`; the renderer uses
    /// it to detect trims. Reset to 0 when scrollback is cleared.
    private(set) var scrollbackHeadIndex = 0
    /// Bumped whenever scrollback is cleared, so the renderer can tell a
    /// cleared-and-refilled scrollback from one that only grew.
    private(set) var scrollbackGeneration = 0

    init(cols: Int, rows: Int, maxScrollback: Int) {
        // At least one cell, so the cursor always has a valid position.
        let cols = max(cols, 1)
        let rows = max(rows, 1)
        self.cols = cols
        self.rows = rows
        self.maxScrollback = max(maxScrollback, 0)
        self.scrollBottom = rows - 1
        self.grid = Array(repeating: Self.blankRow(cols), count: rows)
    }

    static func blankRow(_ cols: Int) -> [TerminalCell] {
        Array(repeating: .blank, count: cols)
    }

    // MARK: Cursor

    func moveCursor(row: Int, col: Int) {
        cursorRow = min(max(row, 0), rows - 1)
        cursorCol = min(max(col, 0), cols - 1)
        wrapPending = false
    }

    func setScrollRegion(top: Int, bottom: Int) {
        scrollTop = top
        scrollBottom = bottom
    }

    func resetScrollRegion() {
        scrollTop = 0
        scrollBottom = rows - 1
    }

    var cursorInScrollRegion: Bool {
        cursorRow >= scrollTop && cursorRow <= scrollBottom
    }

    // MARK: Index

    /// LF / IND: scroll at the bottom margin, else move down if possible.
    func index() {
        wrapPending = false
        if cursorRow == scrollBottom {
            scrollUp(1)
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
    }

    /// RI: scroll at the top margin, else move up if possible.
    func reverseIndex() {
        wrapPending = false
        if cursorRow == scrollTop {
            scrollDown(1)
        } else if cursorRow > 0 {
            cursorRow -= 1
        }
    }

    // MARK: Scrolling

    /// Removes the region's top `count` lines (appending them to scrollback)
    /// and adds blank lines at its bottom.
    func scrollUp(_ count: Int) {
        let n = min(count, scrollBottom - scrollTop + 1)
        guard n > 0 else { return }
        for _ in 0..<n {
            let line = grid.remove(at: scrollTop)
            appendScrollback(line)
            grid.insert(Self.blankRow(cols), at: scrollBottom)
        }
    }

    /// Removes the region's bottom `count` lines and adds blank lines at its top.
    func scrollDown(_ count: Int) {
        let n = min(count, scrollBottom - scrollTop + 1)
        guard n > 0 else { return }
        for _ in 0..<n {
            grid.remove(at: scrollBottom)
            grid.insert(Self.blankRow(cols), at: scrollTop)
        }
    }

    private func appendScrollback(_ line: [TerminalCell]) {
        guard maxScrollback > 0 else { return }
        scrollback.append(line)
        if scrollback.count > maxScrollback {
            scrollback.removeFirst(scrollback.count - maxScrollback)
            scrollbackHeadIndex += 1
        }
    }

    func clearScrollback() {
        scrollback.removeAll()
        scrollbackHeadIndex = 0
        scrollbackGeneration &+= 1
    }

    // MARK: Lines

    /// IL: inserts blank lines at the cursor row, inside the region only.
    func insertLines(_ count: Int) {
        guard cursorInScrollRegion else { return }
        let n = min(count, scrollBottom - cursorRow + 1)
        for _ in 0..<n {
            grid.remove(at: scrollBottom)
            grid.insert(Self.blankRow(cols), at: cursorRow)
        }
    }

    /// DL: deletes lines at the cursor row, inside the region only.
    func deleteLines(_ count: Int) {
        guard cursorInScrollRegion else { return }
        let n = min(count, scrollBottom - cursorRow + 1)
        for _ in 0..<n {
            grid.remove(at: cursorRow)
            grid.insert(Self.blankRow(cols), at: scrollBottom)
        }
    }

    // MARK: Cells

    /// Blanks `cols` [from, to) of `row`, clamped to the line.
    func erase(row: Int, from: Int, to: Int) {
        let start = max(0, from)
        let end = min(cols, to)
        guard start < end else { return }
        for col in start..<end { grid[row][col] = .blank }
    }

    func eraseRows(_ range: Range<Int>) {
        for row in range where row >= 0 && row < rows {
            grid[row] = Self.blankRow(cols)
        }
    }

    /// ICH: inserts blanks at the cursor; cells pushed past the edge are lost.
    func insertCells(_ count: Int) {
        let n = min(count, cols - cursorCol)
        guard n > 0 else { return }
        var line = grid[cursorRow]
        line.insert(contentsOf: Array(repeating: TerminalCell.blank, count: n), at: cursorCol)
        line.removeLast(n)
        grid[cursorRow] = line
    }

    /// DCH: deletes cells at the cursor, shifting the rest left.
    func deleteCells(_ count: Int) {
        let n = min(count, cols - cursorCol)
        guard n > 0 else { return }
        var line = grid[cursorRow]
        line.removeSubrange(cursorCol..<(cursorCol + n))
        line.append(contentsOf: Array(repeating: TerminalCell.blank, count: n))
        grid[cursorRow] = line
    }

    // MARK: Whole buffer

    func clearScreen() {
        grid = Array(repeating: Self.blankRow(cols), count: rows)
    }

    /// Keeps the top-left overlap; no reflow, rows below the new height are lost.
    func resize(cols requestedCols: Int, rows requestedRows: Int) {
        let newCols = max(requestedCols, 1)
        let newRows = max(requestedRows, 1)
        var newGrid: [[TerminalCell]] = []
        newGrid.reserveCapacity(newRows)
        for row in 0..<newRows {
            if row < rows {
                var line = grid[row]
                if newCols < cols {
                    line.removeLast(cols - newCols)
                } else if newCols > cols {
                    line.append(contentsOf: Array(repeating: TerminalCell.blank, count: newCols - cols))
                }
                newGrid.append(line)
            } else {
                newGrid.append(Self.blankRow(newCols))
            }
        }
        grid = newGrid
        cols = newCols
        rows = newRows
        resetScrollRegion()
        cursorRow = min(cursorRow, rows - 1)
        cursorCol = min(cursorCol, cols - 1)
        wrapPending = false
    }
}
