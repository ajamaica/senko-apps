package com.usesenko.app.office.sheets

import android.graphics.RenderNode
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The grid's cost on a 10,000-row sheet, without the emulator's GPU in the way: each frame is
 * recorded into a RenderNode, as Compose's hardware canvas records it, while the scroll jumps 37
 * rows a frame (a fast fling) and the tiles it needs are read from the engine. Logs the numbers
 * (tag SheetsPerf) for the report.
 */
@RunWith(AndroidJUnit4::class)
class SheetsGridPerfTest {
    @Test fun aFrameOfATenThousandRowSheetRecordsFast() = runBlocking {
        SheetsEngine.create().use { engine ->
            val revision = fill(engine, 10_000, columns = 8)
            val layout = engine.layout()
            val rows = SheetAxis(layout.defaultRowHeight, layout.rowHeights, SheetAxis.MAX_ROWS)
            val cols = SheetAxis(layout.defaultColWidth, layout.colWidths, SheetAxis.MAX_COLS)
            val density = InstrumentationRegistry.getInstrumentation().targetContext.resources.displayMetrics.density
            val painter = SheetPainter(density)
            val tiles = SheetTiles()
            val chrome = SheetChrome(0xFFEFE8DC.toInt(), 0xFF6A6258.toInt(), 0xFFD9CFC1.toInt(), 0x29AF451F, 0xFFAF451F.toInt(), 0xFFAF451F.toInt(), 0x7329251F)
            val width = 1080f
            val height = 1900f
            val node = RenderNode("sheet").apply { setPosition(0, 0, width.toInt(), height.toInt()) }
            val record = ArrayList<Double>()
            val reads = ArrayList<Double>()
            var y = 0.0
            repeat(240) { frame ->
                val g = SheetGeometry(rows, cols, 0, 0, 0.0, y, density.toDouble(), width, height, 40f * density, 24f * density)
                val keys = tiles.keys(0, g.visibleRows, g.visibleCols)
                for (key in keys) if (tiles.needs(key, revision)) {
                    val start = System.nanoTime()
                    tiles.put(key, revision, engine.viewport(key.request(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS)))
                    reads += (System.nanoTime() - start) / 1e6
                }
                val cells = SheetCells.of(keys.mapNotNull { tiles.tile(it) })
                val start = System.nanoTime()
                val canvas = node.beginRecording()
                painter.draw(canvas, SheetPainter.Frame(g, cells, "Calibri", 11.0, true, false, SheetRange(0, 0, 1, 1), chrome, 11f * density))
                node.endRecording()
                if (frame >= 20) record += (System.nanoTime() - start) / 1e6
                y = (y + 37 * layout.defaultRowHeight).let { if (it > 9_900 * layout.defaultRowHeight) 0.0 else it }
            }
            record.sort()
            reads.sort()
            val p50 = record[record.size / 2]
            val p95 = record[record.size * 95 / 100]
            Log.i("SheetsPerf", "record ms p50 %.2f p95 %.2f max %.2f over %d frames".format(p50, p95, record.last(), record.size))
            Log.i("SheetsPerf", "tile read ms p50 %.2f p95 %.2f max %.2f over %d tiles".format(reads[reads.size / 2], reads[reads.size * 95 / 100], reads.last(), reads.size))
            // R5 ruling: a generous ceiling only (a loaded host's emulator moves these a lot); the numbers are logged, and
            // the real ones are measured on a quiet machine or a device before the PR.
            assertTrue("p95 record time $p95 ms", p95 < CEILING_MS)
        }
    }

    /**
     * R5 (large sheets): the same frame on a 100,000-row sheet of ten full columns (1,000,000 cells, the engine's open
     * limit), as a phone scrolls it: the window's tiles and their margin of one tile (as SheetsModel.wanted reads
     * them), the cell set rebuilt whenever the window crosses a tile or a tile arrives (SheetsModel.rebuild), and
     * each frame recorded. The scroll moves 37 rows a frame, the fling of the 10,000-row test, across the whole
     * sheet. Logs the record, rebuild and read times (tag SheetsPerf) for the report.
     */
    @Test fun aFrameOfAHundredThousandRowSheetRecordsFast() = runBlocking {
        SheetsEngine.create().use { engine ->
            val revision = fill(engine, ROWS_100K)
            val layout = engine.layout()
            val rows = SheetAxis(layout.defaultRowHeight, layout.rowHeights, SheetAxis.MAX_ROWS)
            val cols = SheetAxis(layout.defaultColWidth, layout.colWidths, SheetAxis.MAX_COLS)
            val density = InstrumentationRegistry.getInstrumentation().targetContext.resources.displayMetrics.density
            val painter = SheetPainter(density)
            val tiles = SheetTiles()
            val chrome = SheetChrome(0xFFEFE8DC.toInt(), 0xFF6A6258.toInt(), 0xFFD9CFC1.toInt(), 0x29AF451F, 0xFFAF451F.toInt(), 0xFFAF451F.toInt(), 0x7329251F)
            val width = 1080f
            val height = 1900f
            val node = RenderNode("sheet").apply { setPosition(0, 0, width.toInt(), height.toInt()) }
            val record = ArrayList<Double>()
            val rebuilds = ArrayList<Double>()
            var cells = SheetCells.EMPTY
            var covered = emptyList<SheetTiles.Key>()
            var y = 0.0
            val step = 37 * layout.defaultRowHeight
            val end = (ROWS_100K - 100) * layout.defaultRowHeight
            repeat(600) { frame ->
                val g = SheetGeometry(rows, cols, 0, 0, 0.0, y, density.toDouble(), width, height, 40f * density, 24f * density)
                // As SheetsModel.wanted: the visible tiles, then a margin of one tile on every side.
                val visible = tiles.keys(0, g.visibleRows, g.visibleCols)
                val margin = tiles.keys(0, widen(g.visibleRows, SheetTiles.TILE_ROWS, SheetAxis.MAX_ROWS), widen(g.visibleCols, SheetTiles.TILE_COLS, SheetAxis.MAX_COLS))
                val keys = visible + margin.filter { it !in visible }
                var changed = keys != covered
                for (key in keys) if (tiles.needs(key, revision)) {
                    tiles.put(key, revision, engine.viewport(key.request(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS)))
                    changed = true
                }
                if (changed) {
                    val start = System.nanoTime()
                    cells = SheetCells.of(keys.mapNotNull { tiles.tile(it) })
                    if (frame >= 20) rebuilds += (System.nanoTime() - start) / 1e6
                    covered = keys
                }
                val start = System.nanoTime()
                val canvas = node.beginRecording()
                painter.draw(canvas, SheetPainter.Frame(g, cells, "Calibri", 11.0, true, false, SheetRange(0, 0, 1, 1), chrome, 11f * density))
                node.endRecording()
                if (frame >= 20) record += (System.nanoTime() - start) / 1e6
                y = (y + step).let { if (it > end) 0.0 else it }
            }
            record.sort()
            rebuilds.sort()
            val p50 = record[record.size / 2]
            val p95 = record[record.size * 95 / 100]
            Log.i("SheetsPerf", "100k record ms p50 %.2f p95 %.2f max %.2f over %d frames".format(p50, p95, record.last(), record.size))
            Log.i("SheetsPerf", "100k rebuild ms p50 %.2f p95 %.2f max %.2f over %d rebuilds".format(
                rebuilds[rebuilds.size / 2], rebuilds[rebuilds.size * 95 / 100], rebuilds.last(), rebuilds.size))
            assertTrue("p95 record time $p95 ms", p95 < CEILING_MS)
        }
    }

    private fun widen(range: IntRange, by: Int, limit: Int): IntRange =
        if (range.isEmpty()) range else maxOf(0, range.first - by)..minOf(limit - 1, range.last + by)

    /** [rows] rows of ten columns: text, numbers, a formula, decimals; written 1,000 rows a command. The revision. */
    private suspend fun fill(engine: SheetsEngine, rows: Int, columns: Int = 10): Long {
        var revision = engine.inspect().json().getLong("revision")
        for (block in 0 until rows / 1_000) {
            val values = JSONArray()
            for (r in 0 until 1_000) {
                val row = block * 1_000 + r
                val all = listOf("Item ${row + 1}", row * 3, row % 97, "=B${row + 1}*2", "North", row * 0.5, "x$row", row, row % 7 + 0.25, "Q${row % 4 + 1}")
                values.put(JSONArray(all.take(columns)))
            }
            val command = JSONObject().put("id", "range.setValues")
                .put("params", JSONObject().put("range", "A${block * 1_000 + 1}").put("values", values))
            revision = engine.run(command.toString(), revision).json().getLong("revision")
        }
        return revision
    }

    /**
     * Manual scroll check (`-e sheetsHold 1`): opens a 10,000-row sheet (`-e sheetsRows 100000`: 100,000 rows of three
     * columns) and holds it for 90 s without UiAutomation (which would turn accessibility, and the grid's cell nodes,
     * on), so `adb shell input swipe` and `dumpsys gfxinfo` from the host measure what a user without TalkBack gets.
     * `-e sheetsHoldSeconds N` holds it longer.
     */
    @Test fun holdATenThousandRowSheet() {
        org.junit.Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("sheetsHold") == "1")
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val count = InstrumentationRegistry.getArguments().getString("sheetsRows")?.toIntOrNull() ?: 10_000
        val bytes = runBlocking {
            SheetsEngine.create().use { engine ->
                if (count == 10_000) {
                    fill(engine, 10_000, columns = 8)
                } else {
                    // Three columns: a saved file must open again under the engine's 2,097,152 XML nodes (spec §5.2),
                    // which ten full columns of 100,000 rows pass.
                    fill(engine, count, columns = InstrumentationRegistry.getArguments().getString("sheetsColumns")?.toIntOrNull() ?: 3)
                }
                engine.save("xlsx").bytes
            }
        }
        val file = com.usesenko.app.office.OfficeEnvironment.store(context).create("Hold $count rows", bytes, "xlsx")
        try {
            androidx.test.core.app.ActivityScenario.launch<android.app.Activity>(SheetsActivity.intent(context, file)).use {
                Thread.sleep((InstrumentationRegistry.getArguments().getString("sheetsHoldSeconds")?.toLongOrNull() ?: 90L) * 1_000)
            }
        } finally {
            file.delete()
        }
    }

    private companion object {
        const val ROWS_100K = 100_000

        /** The record tests' only assertion (R5 ruling): p95 under 32 ms, two 60 Hz frames. */
        const val CEILING_MS = 32.0
    }
}
