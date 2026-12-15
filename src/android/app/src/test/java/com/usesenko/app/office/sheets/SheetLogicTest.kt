package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetSizeRun
import com.usesenko.app.office.sheets.core.SheetViewport
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The Sheets screen's file rules, geometry and tile cache. */
class SheetLogicTest {
    @Test fun sheetFilesAreXlsxXlsmAndCsvInAnyCase() {
        assertEquals("xlsx", SheetFiles.extension("Budget.XLSX"))
        assertEquals("xlsm", SheetFiles.extension("Macros.xlsm"))
        assertEquals("csv", SheetFiles.extension("data.Csv"))
        assertNull(SheetFiles.extension("Report.docx"))
        assertEquals("R5 wave 2: .xls opens too", "xls", SheetFiles.extension("old.xls"))
        assertNull(SheetFiles.extension("old.ods"))
        assertNull(SheetFiles.extension(".xlsx"))
        assertNull(SheetFiles.extension("xlsx"))
    }

    @Test fun savesKeepTheFilesFormat() {
        assertEquals("xlsx", SheetFiles.saveFormat(File("a/Budget.xlsx")))
        assertEquals("xlsm", SheetFiles.saveFormat(File("a/Macros.XLSM")))
        assertEquals("csv", SheetFiles.saveFormat(File("a/data.csv")))
        assertEquals(SheetFiles.CSV_MIME, SheetFiles.mime(File("data.csv")))
        assertEquals("xlsx", SheetFiles.extensionForMime(SheetFiles.XLSX_MIME))
        assertEquals("csv", SheetFiles.extensionForMime("text/comma-separated-values"))
        assertNull(SheetFiles.extensionForMime("application/pdf"))
    }

    /** U-3: warnings no longer make a file read-only; only another window having it open does. */
    @Test fun onlyAFileOpenElsewhereIsReadOnly() {
        assertNull(SheetFiles.readOnly())
        assertEquals(SheetFiles.ReadOnly.OPEN_ELSEWHERE, SheetFiles.readOnly(openElsewhere = true))
    }

    @Test fun columnAndCellNames() {
        assertEquals("A", columnName(0))
        assertEquals("Z", columnName(25))
        assertEquals("AA", columnName(26))
        assertEquals("XFD", columnName(16_383))
        assertEquals("B3", cellName(2, 1))
    }

    @Test fun anAxisWithoutRunsIsUniform() {
        val axis = SheetAxis(15.0, emptyList(), SheetAxis.MAX_ROWS)
        assertEquals(0.0, axis.offset(0), 0.0)
        assertEquals(150.0, axis.offset(10), 0.0)
        assertEquals(15.0 * SheetAxis.MAX_ROWS, axis.total, 0.0)
        assertEquals(10, axis.indexAt(150.0))
        assertEquals(9, axis.indexAt(149.9))
        assertEquals(SheetAxis.MAX_ROWS - 1, axis.indexAt(1e12))
        assertEquals(0, axis.indexAt(-5.0))
    }

    @Test fun runsChangeSizesAndHiddenLinesTakeNoSpace() {
        // Rows 2-3 are 30 points, row 5 is hidden.
        val axis = SheetAxis(15.0, listOf(SheetSizeRun(2, 2, 30.0), SheetSizeRun(5, 1, 40.0, hidden = true)), 100)
        assertEquals(30.0, axis.offset(2), 0.0)
        assertEquals(60.0, axis.offset(3), 0.0)
        assertEquals(90.0, axis.offset(4), 0.0)
        assertEquals(105.0, axis.offset(5), 0.0)
        assertEquals(105.0, axis.offset(6), 0.0)
        assertEquals(0.0, axis.size(5), 0.0)
        assertEquals(2, axis.indexAt(30.0))
        assertEquals(3, axis.indexAt(89.0))
        assertEquals(4, axis.indexAt(90.0))
        // 105 is where hidden row 5 and row 6 both start: the shown one wins.
        assertEquals(6, axis.indexAt(105.0))
        assertEquals(6, axis.step(4, 1))
        assertEquals(4, axis.step(6, -1))
        assertEquals(0, axis.step(0, -1))
    }

    /** A million rows with a few custom ones still answer by binary search, exactly. */
    @Test fun aLargeAxisAnswersEveryLookupConsistently() {
        val runs = (0 until 5_000).map { SheetSizeRun(it * 200, 3, 20.0 + it % 7) }
        val axis = SheetAxis(15.0, runs, SheetAxis.MAX_ROWS)
        for (index in listOf(0, 1, 199, 200, 202, 203, 999_999, SheetAxis.MAX_ROWS - 1)) {
            assertEquals("row $index", index, axis.indexAt(axis.offset(index) + 0.01))
        }
    }

    @Test fun geometryHitsCellsInFrozenAndScrollingPanes() {
        val rows = SheetAxis(20.0, emptyList(), SheetAxis.MAX_ROWS)
        val cols = SheetAxis(50.0, emptyList(), SheetAxis.MAX_COLS)
        // One frozen row and column; scrolled 100 points right and 200 down; 1 px per point; 40 x 20 px headers.
        val g = SheetGeometry(rows, cols, 1, 1, 100.0, 200.0, 1.0, 400f, 600f, 40f, 20f)
        assertEquals(90f, g.paneX)
        assertEquals(40f, g.paneY)
        assertEquals(0 to 0, g.cellAt(41f, 21f))
        // Just past the frozen column: column 1 + 100 points of scroll = column 3.
        assertEquals(11 to 3, g.cellAt(91f, 41f))
        assertNull(g.cellAt(10f, 100f))
        assertEquals(3..9, g.visibleCols)
        assertEquals(11..39, g.visibleRows)
        // Revealing row 1 scrolls back to the top; a frozen cell needs no scroll.
        assertEquals(100.0 to 0.0, g.reveal(1, 3))
        assertEquals(100.0 to 200.0, g.reveal(0, 0))
        assertEquals(floatArrayOf(90f, 40f, 140f, 60f).toList(), g.rect(11, 3).toList())
    }

    private fun viewport(row: Int, col: Int, text: String, merges: List<SheetRange> = emptyList()) = SheetViewport(
        sheet = 0, name = "Sheet1",
        cells = listOf(SheetViewport.Cell(row, col, text, SheetViewport.Kind.TEXT, false, null, null, null)),
        styles = emptyList(), rowHeights = emptyList(), colWidths = emptyList(), merges = merges, frozen = null,
    )

    @Test fun tilesAreReadOncePerRevisionAndTheOldestGoFirst() {
        val tiles = SheetTiles(capacity = 2)
        val keys = tiles.keys(0, 0..70, 0..20)
        assertEquals(listOf(SheetTiles.Key(0, 0, 0), SheetTiles.Key(0, 0, 1), SheetTiles.Key(0, 1, 0), SheetTiles.Key(0, 1, 1)), keys)
        val a = keys[0]
        assertTrue(tiles.needs(a, 1))
        tiles.put(a, 1, viewport(0, 0, "a"))
        assertFalse(tiles.needs(a, 1))
        // A newer revision needs a fresh read, but the old tile stays drawable meanwhile.
        assertTrue(tiles.needs(a, 2))
        assertEquals("a", tiles.tile(a)?.cells?.single()?.cell?.text)
        tiles.put(keys[1], 1, viewport(0, 16, "b"))
        tiles.put(keys[2], 1, viewport(64, 0, "c"))
        assertNull("least recently used tile dropped", tiles.tile(a))
        assertEquals(64, keys[2].request(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS).row)
        assertEquals(16, SheetTiles.Key(0, 0, 1023).request(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS).cols)
        assertEquals(0, SheetTiles.Key(0, 0, 1024).request(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS).cols)
    }

    @Test fun cellsFindMergesByAnyCellAndByTopLeft() {
        val merge = SheetRange(1, 1, 2, 3)
        val cells = SheetCells.of(listOf(SheetTiles.Tile(1, listOf(DrawCell(viewport(1, 1, "Title").cells[0], null)), listOf(merge), SheetRange(0, 0, 64, 16))))
        assertEquals("Title", cells.at(1, 1)?.cell?.text)
        assertEquals(merge, cells.mergeAt(2, 3))
        assertNull(cells.mergeAt(3, 1))
        assertEquals(merge, cells.mergeByAnchor[SheetCells.key(1, 1)])
        // Outside the loaded tiles the lookup still finds the merge (a selection there).
        val big = SheetRange(100, 0, 10, 2)
        val far = SheetCells.of(listOf(SheetTiles.Tile(1, emptyList(), listOf(big), SheetRange(0, 0, 64, 16))))
        assertEquals(big, far.mergeAt(105, 1))
        assertNull(far.mergeAt(5, 1))
    }

    /** R5 (large sheets): cells are found through their tile, in any of several tiles, and nowhere outside them. */
    @Test fun cellsAreFoundThroughTheirTile() {
        val tiles = SheetTiles()
        val keys = tiles.keys(0, 0..130, 0..20)
        tiles.put(keys.first { it.tileRow == 0 && it.tileCol == 0 }, 1, viewport(3, 5, "a"))
        tiles.put(keys.first { it.tileRow == 2 && it.tileCol == 1 }, 1, viewport(130, 17, "c"))
        val cells = SheetCells.of(keys.mapNotNull { tiles.tile(it) })
        assertEquals("a", cells.at(3, 5)?.cell?.text)
        assertEquals("c", cells.at(130, 17)?.cell?.text)
        assertNull(cells.at(3, 6))
        assertNull("a tile that wasn't read", cells.at(70, 2))
        assertNull(cells.at(-1, 0))
        assertNull(SheetCells.EMPTY.at(3, 5))
    }

    /**
     * R5c review I1: a viewport returns the top-left cell of a merge it cuts, outside the requested area. When that cell's
     * own tile isn't loaded (a frozen title merged across 40 columns, scrolled right), it is still found.
     */
    @Test fun aMergesTopLeftCellIsFoundFromAnotherTile() {
        val title = SheetRange(0, 0, 1, 40)
        val tiles = SheetTiles()
        // Tile (0, 2) covers columns 32 to 47; its viewport also carries A1, the merge's top-left cell.
        val key = SheetTiles.Key(0, 0, 2)
        val viewport = viewport(0, 0, "Quarterly report", merges = listOf(title))
        tiles.put(key, 1, viewport)
        val cells = SheetCells.of(listOf(tiles.tile(key)!!))
        assertEquals("Quarterly report", cells.at(0, 0)?.cell?.text)
        assertEquals(title, cells.mergeAt(0, 35))
        // Once A1's own tile is loaded, its read wins.
        val own = SheetTiles.Key(0, 0, 0)
        tiles.put(own, 2, viewport(0, 0, "Quarterly report (new)", merges = listOf(title)))
        assertEquals("Quarterly report (new)", SheetCells.of(listOf(tiles.tile(own)!!, tiles.tile(key)!!)).at(0, 0)?.cell?.text)
    }

    /**
     * R5c review I2: what shows of a cell is its rectangle clipped to its pane. With one frozen row and the sheet scrolled
     * half a row, the first scrolled row shows only its lower half, below the frozen row; a frozen column clips the
     * scrolled columns the same way; the headers are clipped too; and a cell that doesn't show at all has no rectangle.
     */
    @Test fun cellsShowOnlyWhatTheirPaneShows() {
        val rows = SheetAxis(15.0, emptyList(), SheetAxis.MAX_ROWS)
        val cols = SheetAxis(48.0, emptyList(), SheetAxis.MAX_COLS)
        // One frozen row and column, scrolled half a row and half a column, at 1 px per point; headers 30 × 20.
        val g = SheetGeometry(rows, cols, 1, 1, 24.0, 7.5, 1.0, 400f, 300f, 30f, 20f)
        assertEquals(78f, g.paneX)
        assertEquals(35f, g.paneY)
        // B2, the first scrolled cell, starts half hidden under the frozen row and column.
        val b2 = g.visible(SheetRange(1, 1, 1, 1))!!
        assertEquals(listOf(78f, 35f, 102f, 42.5f), b2.toList())
        // The frozen cells are whole, and never reach into the scrolled area.
        assertEquals(listOf(30f, 20f, 78f, 35f), g.visible(SheetRange(0, 0, 1, 1))!!.toList())
        // A frozen-row cell in a scrolled column is clipped at the frozen column's edge only.
        assertEquals(listOf(78f, 20f, 102f, 35f), g.visible(SheetRange(0, 1, 1, 1))!!.toList())
        // A cell wholly under the frozen panes, or past the grid's edge, shows nothing.
        val scrolledARow = SheetGeometry(rows, cols, 1, 1, 0.0, 15.0, 1.0, 400f, 300f, 30f, 20f)
        assertNull("B2 scrolled wholly under the frozen row", scrolledARow.visible(SheetRange(1, 1, 1, 1)))
        assertNull(g.visible(SheetRange(200, 1, 1, 1)))
        // The headers: the scrolled column B's header starts at the frozen column's edge; row 2's header under row 1's.
        assertEquals(listOf(78f, 0f, 102f, 20f), g.visibleColumnHeader(1)!!.toList())
        assertEquals(listOf(0f, 35f, 30f, 42.5f), g.visibleRowHeader(1)!!.toList())
        assertEquals(listOf(0f, 20f, 30f, 35f), g.visibleRowHeader(0)!!.toList())
        // A merge across the frozen column (A1:C1) shows as one strip: its frozen part and what shows of the rest.
        assertEquals(listOf(30f, 20f, 150f, 35f), g.visible(SheetRange(0, 0, 1, 3))!!.toList())
        // The last visible row is cut at the grid's bottom.
        val last = g.visibleRows.last
        assertEquals(300f, g.visible(SheetRange(last, 1, 1, 1))!![3])
    }

    /** N1: "Open with" refuses Senko's own providers, with or without a `userId@` prefix on the authority. */
    @Test fun ownAuthoritiesAreRecognizedWithUserInfo() {
        val pkg = "com.usesenko.app"
        val owners = mapOf("com.usesenko.app.fileprovider" to pkg, "com.usesenko.documents" to pkg, "com.android.providers.media.documents" to "com.android.providers.media.module")
        val resolve = { authority: String -> owners[authority] }
        assertTrue(SheetFiles.isOwnAuthority("com.usesenko.app.fileprovider", pkg, resolve))
        assertTrue(SheetFiles.isOwnAuthority("0@com.usesenko.app.fileprovider", pkg, resolve))
        assertTrue(SheetFiles.isOwnAuthority("10@com.usesenko.app.fileprovider", pkg, resolve))
        assertTrue("resolved to this package", SheetFiles.isOwnAuthority("0@com.usesenko.documents", pkg, resolve))
        assertTrue("no authority is refused", SheetFiles.isOwnAuthority(null, pkg, resolve))
        assertTrue(SheetFiles.isOwnAuthority("0@", pkg, resolve))
        assertFalse(SheetFiles.isOwnAuthority("com.android.providers.media.documents", pkg, resolve))
        assertFalse(SheetFiles.isOwnAuthority("0@com.android.providers.media.documents", pkg, resolve))
        assertFalse("a look-alike prefix isn't ours", SheetFiles.isOwnAuthority("com.usesenko.application.files", pkg, resolve))
        assertFalse("a resolver failure isn't ours", SheetFiles.isOwnAuthority("com.example.files", pkg) { error("no") })
    }
}
