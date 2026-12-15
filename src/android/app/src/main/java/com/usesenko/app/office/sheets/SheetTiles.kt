package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetStyle
import com.usesenko.app.office.sheets.core.SheetViewport

/** A cell as the grid draws it: its `SS_VIEWPORT` entry with the style already looked up. */
class DrawCell(val cell: SheetViewport.Cell, val style: SheetStyle?) {
    val row: Int get() = cell.row
    val col: Int get() = cell.col
}

/**
 * The cells the grid has read, in tiles of [TILE_ROWS] × [TILE_COLS] (1,024 cells, a tenth of
 * `SS_VIEWPORT`'s limit), least recently used first out past [capacity]. A tile read at an older
 * revision stays drawable until its fresh copy arrives, so an edit never flashes the sheet blank.
 * No Android types (JVM tests). Not thread-safe: the model touches it on the main thread only.
 */
class SheetTiles(private val capacity: Int = 64) {
    data class Key(val sheet: Int, val tileRow: Int, val tileCol: Int) {
        val row: Int get() = tileRow * TILE_ROWS
        val col: Int get() = tileCol * TILE_COLS

        fun request(rowLimit: Int, colLimit: Int) = SheetViewport.Request(
            sheet = sheet, row = row, col = col,
            rows = minOf(TILE_ROWS, rowLimit - row), cols = minOf(TILE_COLS, colLimit - col),
        )
    }

    /**
     * One read: its cells and merges, and [area], the rectangle it covers. Its cells are also kept by place (row-major
     * over [area]), so a lookup is an index, not a map of boxed keys (R5, large sheets).
     */
    class Tile(val revision: Long, val cells: List<DrawCell>, val merges: List<SheetRange>, val area: SheetRange) {
        private val grid: Array<DrawCell?> = arrayOfNulls<DrawCell>(maxOf(0, area.rows) * maxOf(0, area.cols)).also { grid ->
            for (cell in cells) {
                val r = cell.row - area.row
                val c = cell.col - area.col
                if (r in 0 until area.rows && c in 0 until area.cols) grid[r * area.cols + c] = cell
            }
        }

        /**
         * The cells `SS_VIEWPORT` returned outside [area]: the top-left cells of merges the area cuts (spec §6, "plus the
         * top-left cell of a merge cut by the rectangle"). A handful at most; [SheetCells] finds them when their own tile
         * isn't loaded, so a big merge never draws or reads blank (R5c review I1).
         */
        val outside: List<DrawCell> = cells.filter { it.row - area.row !in 0 until area.rows || it.col - area.col !in 0 until area.cols }

        /** The cell at [row], [col] of the sheet, or null when it is empty or outside [area]. */
        fun at(row: Int, col: Int): DrawCell? {
            val r = row - area.row
            val c = col - area.col
            if (r < 0 || c < 0 || r >= area.rows || c >= area.cols) return null
            return grid[r * area.cols + c]
        }
    }

    private val tiles = object : LinkedHashMap<Key, Tile>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Key, Tile>): Boolean = size > capacity
    }

    /** Bumped on every change, so a snapshot knows when to rebuild. */
    var generation = 0L
        private set

    val size: Int get() = tiles.size

    /** The tiles covering [rows] × [cols] of [sheet], in reading order. */
    fun keys(sheet: Int, rows: IntRange, cols: IntRange): List<Key> {
        if (rows.isEmpty() || cols.isEmpty()) return emptyList()
        val out = ArrayList<Key>()
        for (tr in rows.first / TILE_ROWS..rows.last / TILE_ROWS) {
            for (tc in cols.first / TILE_COLS..cols.last / TILE_COLS) out += Key(sheet, tr, tc)
        }
        return out
    }

    /** Whether [key] needs a read at [revision]: absent, or read at another revision. */
    fun needs(key: Key, revision: Long): Boolean = tiles[key]?.revision != revision

    fun put(key: Key, revision: Long, viewport: SheetViewport) {
        val cells = viewport.cells.map { DrawCell(it, viewport.styleOf(it)) }
        val request = key.request(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS)
        tiles[key] = Tile(revision, cells, viewport.merges, SheetRange(request.row, request.col, request.rows, request.cols))
        generation++
    }

    fun tile(key: Key): Tile? = tiles[key]

    /** Forgets every tile (another sheet's layout, a reload). */
    fun clear() {
        tiles.clear()
        generation++
    }

    companion object {
        const val TILE_ROWS = 64
        const val TILE_COLS = 16
    }
}

/**
 * The cells and merges of a set of tiles, keyed for the grid's lookups (a neighbour's emptiness for text overflow, a
 * merge's top-left cell). Rebuilt only when the tiles or the window change, never per frame. R5 (large sheets): a cell
 * is found through its tile ([SheetTiles.Tile.at]), so a rebuild costs the tiles, not every cell they hold (it used to
 * copy some 12,000 cells into a map of boxed keys each time a tile arrived or the window crossed a tile).
 */
class SheetCells private constructor(
    private val tiles: Map<Long, SheetTiles.Tile>,
    /** Merge top-left cells a tile's viewport returned outside its area, by key ([SheetTiles.Tile.outside]). */
    private val anchors: Map<Long, DrawCell>,
    val merges: List<SheetRange>,
    /** The loaded rectangles, and each of their cells a merge covers (built once per set of tiles). */
    private val areas: List<SheetRange>,
    private val covered: Map<Long, SheetRange>,
) {
    /** Each merge by its top-left cell's key. */
    val mergeByAnchor: Map<Long, SheetRange> = merges.associateBy { key(it.row, it.col) }

    fun at(row: Int, col: Int): DrawCell? {
        if (row < 0 || col < 0) return null
        val tile = tiles[tileKey(row / SheetTiles.TILE_ROWS, col / SheetTiles.TILE_COLS)]
        // Its own tile, when loaded, is the latest read of the cell; else a merge's top-left cell another tile brought.
        return if (tile != null) tile.at(row, col) else if (anchors.isEmpty()) null else anchors[key(row, col)]
    }

    /** The merge covering the cell, if any: a map lookup inside the loaded tiles (the grid's per-frame case). */
    fun mergeAt(row: Int, col: Int): SheetRange? {
        if (merges.isEmpty()) return null
        covered[key(row, col)]?.let { return it }
        if (areas.any { row in it.row until it.row + it.rows && col in it.col until it.col + it.cols }) return null
        return merges.firstOrNull { row in it.row until it.row + it.rows && col in it.col until it.col + it.cols }
    }

    companion object {
        val EMPTY = SheetCells(emptyMap(), emptyMap(), emptyList(), emptyList(), emptyMap())

        fun key(row: Int, col: Int): Long = row.toLong() * SheetAxis.MAX_COLS + col

        private fun tileKey(tileRow: Int, tileCol: Int): Long = tileRow.toLong() * (SheetAxis.MAX_COLS / SheetTiles.TILE_COLS + 1) + tileCol

        fun of(tiles: List<SheetTiles.Tile>): SheetCells {
            val byTile = HashMap<Long, SheetTiles.Tile>(tiles.size * 2)
            val anchors = HashMap<Long, DrawCell>()
            val merges = LinkedHashSet<SheetRange>()
            for (tile in tiles) {
                byTile[tileKey(tile.area.row / SheetTiles.TILE_ROWS, tile.area.col / SheetTiles.TILE_COLS)] = tile
                for (cell in tile.outside) anchors[key(cell.row, cell.col)] = cell
                merges += tile.merges
            }
            // Each merge's cells within the loaded tiles only: a whole-column merge costs a tile's worth, not a million.
            val covered = HashMap<Long, SheetRange>()
            val areas = tiles.map { it.area }
            for (m in merges) {
                for (a in areas) {
                    val top = maxOf(m.row, a.row)
                    val bottom = minOf(m.row + m.rows, a.row + a.rows)
                    val left = maxOf(m.col, a.col)
                    val right = minOf(m.col + m.cols, a.col + a.cols)
                    for (r in top until bottom) for (c in left until right) covered[key(r, c)] = m
                }
            }
            return SheetCells(byTile, anchors, merges.toList(), areas, covered)
        }
    }
}

/** `A`…`Z`, `AA`…: the column's letters. */
fun columnName(col: Int): String {
    var n = col + 1
    val out = StringBuilder()
    while (n > 0) {
        val rem = (n - 1) % 26
        out.insert(0, ('A' + rem))
        n = (n - 1) / 26
    }
    return out.toString()
}

/** `B3` for row 2, column 1 (0-based). */
fun cellName(row: Int, col: Int): String = columnName(col) + (row + 1)
