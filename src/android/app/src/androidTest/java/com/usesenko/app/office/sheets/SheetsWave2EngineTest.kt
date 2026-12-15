package com.usesenko.app.office.sheets

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.sheets.charts.ChartCache
import com.usesenko.app.office.sheets.charts.ChartDisplay
import com.usesenko.app.office.sheets.charts.ChartPainter
import com.usesenko.app.office.sheets.charts.ChartPictures
import com.usesenko.app.office.sheets.charts.SheetChart
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.time.LocalDate

/**
 * R5 wave 2 (R5e) against the real engine and Android's Canvas, on emulator-5584: every chart family of
 * `reader/r06-charts.xlsx` drawn on a bitmap (light and dark), a fixed display list's pixels, a chart inserted then
 * rendered, a PivotTable built field by field, an `.xls` saved as `.xlsx`, a refused `.xls`, and the Kotlin series count
 * against the engine's fill (R5c re-review N3).
 */
@RunWith(AndroidJUnit4::class)
class SheetsWave2EngineTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val shots = File(instrumentation.targetContext.filesDir, "sheets-shots")
    private val tour: Boolean get() = InstrumentationRegistry.getArguments().getString("sheetsTour") == "r5e"

    private fun asset(path: String) = instrumentation.context.assets.open(path).use { it.readBytes() }

    private fun command(id: String, params: JSONObject) = JSONObject().put("id", id).put("params", params).toString()

    private suspend fun SheetsEngine.revision(): Long = inspect().json().getLong("revision")

    private suspend fun SheetsEngine.result(id: String, params: JSONObject): Any? = run(command(id, params), revision()).json().opt("result")

    /** The share of a bitmap's pixels that differ from [background] (ignoring alpha-free transparent pixels). */
    private fun inked(bitmap: Bitmap, background: Int): Double {
        var n = 0
        val total = bitmap.width * bitmap.height
        val pixels = IntArray(total)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        for (p in pixels) if (p != background && Color.alpha(p) > 0) n++
        return n.toDouble() / total
    }

    /**
     * What a family's display list must hold, beyond ink: the marks that make the family (bars as filled rects, lines as
     * polylines, pies as arcs, areas as filled paths), by kind.
     */
    private fun assertFamilyMarks(kind: String, display: ChartDisplay, background: Int) {
        val bars = display.items.count { it is ChartDisplay.Item.Rect && it.fill != null && it.fill != background }
        val lines = display.items.count { it is ChartDisplay.Item.Line && it.points.size >= 3 }
        val arcs = display.items.count { it is ChartDisplay.Item.Path && it.ops.any { op -> op is ChartDisplay.Op.Arc } }
        val filledPaths = display.items.count { it is ChartDisplay.Item.Path && it.fill != null }
        val marks = bars + lines + display.items.count { it is ChartDisplay.Item.Path }
        when (SheetChart.family(kind)) {
            "column", "bar" -> assertTrue("$kind: its bars ($bars)", bars >= 4)
            "line" -> assertTrue("$kind: a polyline per series ($lines)", lines >= 1)
            "area" -> assertTrue("$kind: its filled areas ($filledPaths)", filledPaths >= 1)
            "pie", "doughnut" -> assertTrue("$kind: its arcs ($arcs)", arcs >= 2)
            else -> assertTrue("$kind: some marks ($marks)", marks >= 1)
        }
    }

    /**
     * Every chart family GridCraft models, drawn by ChartPainter from the engine's display list at 2 px per point: the
     * chart is filled (its background) and has a fair share of other ink (plot, labels), light and dark; each family has
     * its own marks and its title run; and no text run is cut that Roboto's real width fits at 80% (R5e I3). With
     * `-e sheetsTour r5e` each is kept as r5e-chart-‹kind›-‹mode›.png.
     */
    @Test fun everyChartFamilyDrawsOnABitmap() = runBlocking {
        val painter = ChartPainter()
        val kinds = HashSet<String>()
        var runs = 0
        SheetsEngine.open("r06-charts.xlsx", asset("sheets/reader/r06-charts.xlsx")).use { engine ->
            for (sheet in engine.sheets().sheets.indices) {
                val layout = engine.layout(sheet)
                for (chart in layout.charts.filter { !it.unsupported }) {
                    for (dark in listOf(false, true)) {
                        val display = ChartDisplay.parse(engine.chartRender(ChartCache.request(sheet, chart, 2.0, dark)).json()).copy(scale = 2.0)
                        assertTrue("${chart.kind} has items", display.items.size > 3)
                        val bitmap = Bitmap.createBitmap((chart.anchor.width * 2).toInt(), (chart.anchor.height * 2).toInt(), Bitmap.Config.ARGB_8888)
                        val canvas = Canvas(bitmap)
                        canvas.scale(2f, 2f)
                        painter.draw(canvas, display, if (display.truncated) "Data shortened" else null)
                        val background = (display.items.first { it is ChartDisplay.Item.Rect } as ChartDisplay.Item.Rect).fill!!
                        val ink = inked(bitmap, background)
                        assertTrue("${chart.kind} ${if (dark) "dark" else "light"} draws something: $ink", ink > 0.01)
                        assertFamilyMarks(chart.kind, display, background)
                        chart.title?.let { title ->
                            assertTrue("${chart.kind} has its title run \"$title\"", display.items.any { it is ChartDisplay.Item.Text && it.role == "title" && it.text == title })
                        }
                        // No cut text the real font fits: the run's real width at 2 px per point against its box.
                        for (t in display.items.filterIsInstance<ChartDisplay.Item.Text>()) {
                            // The run's real width, measured on its own Paint at the real pixel size (2 px per point), not by fit().
                            val real = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).run {
                                typeface = Typeface.create(Typeface.SANS_SERIF, if (t.bold) Typeface.BOLD else Typeface.NORMAL)
                                textSize = t.size.toFloat() * 2f
                                measureText(t.text) / 2f
                            }
                            if (real <= t.width / 0.8 - 0.25) {
                                runs++
                                val fit = painter.fit(t, 2f)
                                assertTrue("${chart.kind}: \"${t.text}\" (${"%.1f".format(real)} pt in a ${"%.1f".format(t.width)} pt box) isn't cut", !fit.cut)
                            }
                        }
                        kinds += chart.kind
                        if (tour) {
                            shots.mkdirs()
                            File(shots, "r5e-chart-${chart.kind}-${if (dark) "dark" else "light"}.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                        }
                        bitmap.recycle()
                    }
                }
            }
        }
        Log.i(TAG, "drew ${kinds.size} kinds: $kinds; $runs text runs that fit")
        assertTrue("many runs were checked: $runs", runs > 50)
        for (family in listOf("columnClustered", "barClustered", "line", "pie", "doughnut", "area", "scatter", "radar")) {
            assertTrue("$family is among the fixture's charts: $kinds", family in kinds)
        }
    }

    /** A fixed list, pixel by pixel: the clip, a filled and stroked rect, a dashed line, a full arc, a text fitted. */
    @Test fun aFixedDisplayListDrawsByTheRules() {
        val red = 0xFFFF0000.toInt()
        val blue = 0xFF0000FF.toInt()
        val black = 0xFF000000.toInt()
        val display = ChartDisplay(
            chart = 1, width = 100.0, height = 100.0, truncated = false, capped = emptyList(),
            items = listOf(
                ChartDisplay.Item.Clip(0.0, 0.0, 90.0, 100.0),
                ChartDisplay.Item.Rect(10.0, 10.0, 20.0, 20.0, red, ChartDisplay.Stroke(black, 2.0), 0.0),
                // Outside the clip (x 90..100): never drawn.
                ChartDisplay.Item.Rect(92.0, 0.0, 8.0, 100.0, red, null, 0.0),
                ChartDisplay.Item.Line(listOf(0.0 to 50.0, 80.0 to 50.0), black, 2.0, dash = true),
                ChartDisplay.Item.Path(listOf(ChartDisplay.Op.Move(60.0, 70.0), ChartDisplay.Op.Arc(60.0, 80.0, 10.0, 0.0, 6.2832), ChartDisplay.Op.Close), blue, null),
                ChartDisplay.Item.Text("axis", 10.0, 95.0, "A rather long label", 8.0, false, black, 0.0, 10.0, 30.0, 95.0),
            ),
        )
        val bitmap = Bitmap.createBitmap(100, 100, Bitmap.Config.ARGB_8888)
        ChartPainter().draw(Canvas(bitmap), display, null)
        assertEquals("the fill", red, bitmap.getPixel(20, 20))
        assertEquals("the stroke, centred on the outline", black, bitmap.getPixel(10, 20))
        assertEquals("clipped away", 0, Color.alpha(bitmap.getPixel(95, 50)))
        assertEquals("the arc's whole circle is filled", blue, bitmap.getPixel(60, 80))
        assertEquals(blue, bitmap.getPixel(52, 80))
        // The dash: 4 points on, 3 off from the first point.
        assertEquals(black, bitmap.getPixel(2, 50))
        assertEquals(0, Color.alpha(bitmap.getPixel(5, 50)))
        assertEquals(black, bitmap.getPixel(8, 50))
        // The text was fitted into its 30 points: nothing past x = 41.
        for (x in 42 until 90) for (y in 91 until 99) assertEquals("text past its width at $x,$y", 0, Color.alpha(bitmap.getPixel(x, y)))
        bitmap.recycle()
    }

    /** Text sits in its box by textAnchor (start, middle, end), on a run narrower than its box. */
    @Test fun aTextRunIsAlignedInItsBoxByItsAnchor() {
        val black = 0xFF000000.toInt()
        fun inkSpan(anchor: ChartDisplay.Item.Text.Anchor): IntRange {
            val display = ChartDisplay(
                chart = 1, width = 200.0, height = 40.0, truncated = false, capped = emptyList(),
                items = listOf(ChartDisplay.Item.Text("legend", 20.0, 30.0, "Sales", 14.0, true, black, 0.0, 20.0, 160.0, 30.0, anchor)),
            )
            val bitmap = Bitmap.createBitmap(200, 40, Bitmap.Config.ARGB_8888)
            ChartPainter().draw(Canvas(bitmap), display, null)
            val xs = (0 until 200).filter { x -> (0 until 40).any { y -> Color.alpha(bitmap.getPixel(x, y)) > 64 } }
            bitmap.recycle()
            return xs.first()..xs.last()
        }
        val start = inkSpan(ChartDisplay.Item.Text.Anchor.START)
        val middle = inkSpan(ChartDisplay.Item.Text.Anchor.MIDDLE)
        val end = inkSpan(ChartDisplay.Item.Text.Anchor.END)
        assertTrue("start begins at the box's left: $start", start.first in 19..23)
        assertTrue("middle is centred on 100: $middle", (middle.first + middle.last) / 2 in 98..102)
        assertTrue("end ends at the box's right edge 180: $end", end.last in 176..181)
    }

    /** Insert › Chart through the engine: insert.chart, the layout lists it, and SS_CHART_RENDER draws it. */
    @Test fun anInsertedChartRenders() = runBlocking {
        SheetsEngine.create().use { e ->
            e.run(command("range.setValues", JSONObject().put("range", "A1").put("values", JSONArray()
                .put(JSONArray(listOf("Month", "Sales"))).put(JSONArray(listOf("Jan", 3))).put(JSONArray(listOf("Feb", 5))).put(JSONArray(listOf("Mar", 4))))), e.revision())
            val recommendations = SheetChartTypes.recommendations(e.result("insert.chartRecommendations", JSONObject().put("range", "A1:B4")))
            assertTrue("the engine recommends: $recommendations", recommendations.isNotEmpty())
            val result = e.result("insert.chart", JSONObject().put("range", "A1:B4").put("type", "column").put("subtype", "clustered")) as JSONObject
            val id = result.getLong("chart")
            val chart = e.layout(0).charts.single { it.id == id }
            assertEquals("columnClustered", chart.kind)
            val display = ChartDisplay.parse(e.chartRender(ChartCache.request(0, chart, 2.0, false)).json())
            assertEquals(id, display.chart)
            assertTrue(display.items.any { it is ChartDisplay.Item.Rect && it.fill != null })
            assertTrue(display.items.any { it is ChartDisplay.Item.Text && it.text == "Jan" })
        }
    }

    /** A PivotTable built from a range, field by field: its report cells hold the sums. */
    @Test fun aPivotTableIsBuiltFieldByField() = runBlocking {
        SheetsEngine.create().use { e ->
            e.run(command("range.setValues", JSONObject().put("range", "A1").put("values", JSONArray()
                .put(JSONArray(listOf("Region", "Sales"))).put(JSONArray(listOf("North", 3))).put(JSONArray(listOf("South", 5)))
                .put(JSONArray(listOf("North", 4))))), e.revision())
            val made = e.result("insert.pivotTable", SheetPivots.create("A1:B4")) as JSONObject
            val name = made.getString("name")
            e.result("pivot.addField", SheetPivots.add(name, "Region", SheetPivots.Area.ROWS))
            e.result("pivot.addField", SheetPivots.add(name, "Sales", SheetPivots.Area.VALUES))
            val pivot = SheetPivots.list(e.result("pivot.list", JSONObject())).single()
            assertEquals(listOf("Region"), pivot.rows)
            assertEquals("sum", pivot.values.single().func)
            val fields = SheetPivots.fields(e.result("pivot.fields", SheetPivots.named(name)))
            assertEquals(listOf("Region", "Sales"), fields.map { it.name })
            val sheet = e.sheets().sheets.indexOfFirst { it.name == pivot.sheet }
            val r = pivot.range!!
            val texts = e.viewport(SheetViewport.Request(sheet, r.row, r.col, r.rows, r.cols)).cells.map { it.text }
            assertTrue("North is 7: $texts", "7" in texts)
            assertTrue("South is 5: $texts", "5" in texts)
            assertTrue("the total is 12: $texts", "12" in texts)
            // Average, then a field that isn't there: refused with a reason, never by its words.
            e.result("pivot.valueSettings", SheetPivots.aggregate(name, pivot.values.single().name, SheetPivots.Func.AVERAGE))
            val refused = runCatching { e.result("pivot.addField", SheetPivots.add(name, "Nope", SheetPivots.Area.ROWS)) }.exceptionOrNull() as SheetsEngine.BridgeException
            assertEquals(SheetPivots.Refusal.BAD_FIELD, SheetPivots.refusal(refused.reason))
        }
    }

    /** An `.xls` opens, and saves as `.xlsx` with `xls_saved_as_xlsx` (changed); a hostile one is refused with a reason. */
    @Test fun anXlsOpensAndSavesAsXlsx() = runBlocking {
        SheetsEngine.open("s05-legacy.xls", asset("sheets/structure/s05-legacy.xls")).use { e ->
            val saved = e.save("xlsx")
            assertEquals("PK", String(saved.bytes.copyOf(2)))
            assertNotNull(saved.sheetWarnings.firstOrNull { it.code == SheetsModel.XLS_SAVED_AS_XLSX })
        }
        val refused = runCatching { SheetsEngine.open("h29.xls", asset("sheets/hostile/h29-xls-shared-formula-copies.xls")) }.exceptionOrNull()
        assertTrue("refused: $refused", refused is SheetsEngine.BridgeException && refused.message.orEmpty().isNotBlank())
    }

    /**
     * R5c re-review N3: the Kotlin series count against the engine's own fill. A weekday series over 2026 from one cell
     * grows to 261 cells; the engine then fills exactly those: the last is 31 December, the next row stays empty.
     */
    @Test fun aWeekdaySeriesGrowsToExactlyWhatTheEngineFills() = runBlocking {
        SheetsEngine.create().use { e ->
            val start = SheetFillSeries.serial(LocalDate.of(2026, 1, 1))
            val stop = SheetFillSeries.serial(LocalDate.of(2026, 12, 31))
            e.run(command("cell.set", JSONObject().put("cell", "A1").put("input", start.toLong().toString())), e.revision())
            val options = SheetFillSeries.Options(SheetFillSeries.Direction.COLUMNS, SheetFillSeries.Type.DATE, 1.0, stop, SheetFillSeries.DateUnit.WEEKDAY)
            val plan = SheetFillSeries.plan(SheetRange(0, 0, 1, 1), options, listOf(start)) as SheetFillSeries.Plan.Fill
            assertEquals(261, plan.range.rows)
            e.run(command("edit.fillSeries", plan.params), e.revision())
            fun value(cell: String): Any? = runBlocking {
                (e.result("cell.get", JSONObject().put("cell", cell)) as JSONObject).opt("value")
            }
            assertEquals(stop, (value("A261") as Number).toDouble(), 0.0)
            assertTrue("A262 is empty: ${value("A262")}", value("A262") == null || value("A262") == JSONObject.NULL)
        }
    }

    /**
     * M3 and M6, against the engine: a field in two areas goes in one command and one undo step; a source field in
     * Values twice moves by its caption, not by the field both captions share.
     */
    @Test fun aFieldInTwoAreasLeavesInOneUndoStepAndDuplicateValuesMoveByCaption() = runBlocking {
        SheetsEngine.create().use { e ->
            e.run(command("range.setValues", JSONObject().put("range", "A1").put("values", JSONArray()
                .put(JSONArray(listOf("Region", "Sales"))).put(JSONArray(listOf("North", 3))).put(JSONArray(listOf("South", 5)))
                .put(JSONArray(listOf("North", 4))))), e.revision())
            val name = (e.result("insert.pivotTable", SheetPivots.create("A1:B4")) as JSONObject).getString("name")
            fun pivot() = runBlocking { SheetPivots.list(e.result("pivot.list", JSONObject())).single() }
            e.result("pivot.addField", SheetPivots.add(name, "Region", SheetPivots.Area.ROWS))
            e.result("pivot.addField", SheetPivots.add(name, "Region", SheetPivots.Area.VALUES))
            assertEquals(listOf("Region"), pivot().rows)
            assertEquals(1, pivot().values.size)
            e.result("pivot.removeField", SheetPivots.remove(name, "Region", null))
            assertTrue("gone from rows", pivot().rows.isEmpty())
            assertTrue("and from values", pivot().values.isEmpty())
            e.run(command("edit.undo", JSONObject()), e.revision())
            assertEquals("one undo brings it back to both", listOf("Region"), pivot().rows)
            assertEquals(1, pivot().values.size)
            // Sales twice in Values: two captions, moved by caption.
            e.result("pivot.addField", SheetPivots.add(name, "Sales", SheetPivots.Area.VALUES))
            e.result("pivot.addField", SheetPivots.add(name, "Sales", SheetPivots.Area.VALUES))
            val captions = pivot().values.map { it.name }
            assertEquals(3, captions.size)
            val last = captions.last()
            e.result("pivot.moveField", SheetPivots.move(name, last, SheetPivots.Area.VALUES, SheetPivots.Area.VALUES, 0))
            assertEquals("the last caption moved to the front", last, pivot().values.first().name)
            assertEquals(captions.toSet(), pivot().values.map { it.name }.toSet())
        }
    }

    /**
     * R5e I4: twenty charts on a sheet. The engine renders them, each is recorded once (off the main thread), an unchanged
     * list is never recorded again and a changed one only for itself, and scrolling frames, with the charts culled per
     * pane, stay under a generous ceiling. The numbers are logged (tag SheetsPerf).
     */
    @Test fun twentyChartsRecordOnceAndScrollWithinTheCeiling() = runBlocking {
        val density = instrumentation.targetContext.resources.displayMetrics.density
        val scale = 2.0
        SheetsEngine.create().use { e ->
            e.run(command("range.setValues", JSONObject().put("range", "A1").put("values", JSONArray()
                .put(JSONArray(listOf("Month", "Sales", "Costs"))).put(JSONArray(listOf("Jan", 3, 2))).put(JSONArray(listOf("Feb", 5, 4)))
                .put(JSONArray(listOf("Mar", 4, 3))).put(JSONArray(listOf("Apr", 8, 5))))), e.revision())
            val kinds = listOf("column" to "clustered", "line" to null, "pie" to null, "bar" to "clustered", "area" to null)
            for (i in 0 until 20) {
                val (type, subtype) = kinds[i % kinds.size]
                val params = JSONObject().put("range", "A1:C5").put("type", type).put("at", "E${2 + i * 18}")
                subtype?.let { params.put("subtype", it) }
                e.result("insert.chart", params)
            }
            val layout = e.layout()
            val charts = layout.charts.filter { !it.unsupported }
            assertEquals(20, charts.size)
            val displays = HashMap<Long, ChartDisplay>()
            val renderStart = System.nanoTime()
            for (c in charts) displays[c.id!!] = ChartDisplay.parse(e.chartRender(ChartCache.request(0, c, scale, false)).json()).copy(scale = scale)
            val renderMs = (System.nanoTime() - renderStart) / 1e6

            val pictures = ChartPictures()
            val recordStart = System.nanoTime()
            val first = pictures.update(displays, "Data shortened")
            val recordMs = (System.nanoTime() - recordStart) / 1e6
            assertEquals("each chart recorded once", 20, pictures.recordings)
            pictures.update(displays, "Data shortened")
            assertEquals("an unchanged list is never recorded again", 20, pictures.recordings)
            val changed = HashMap(displays)
            val one = charts[3].id!!
            changed[one] = displays.getValue(one).copy()
            val second = pictures.update(changed, "Data shortened")
            assertEquals("only the changed chart records again", 21, pictures.recordings)
            assertTrue("the others keep their pictures", charts.filter { it.id != one }.all { first[it.id!!] === second[it.id!!] })
            Log.i("SheetsPerf", "20 charts: render %.0f ms, record %.0f ms".format(renderMs, recordMs))

            val rows = SheetAxis(layout.defaultRowHeight, layout.rowHeights, SheetAxis.MAX_ROWS)
            val cols = SheetAxis(layout.defaultColWidth, layout.colWidths, SheetAxis.MAX_COLS)
            val painter = SheetPainter(density)
            val chrome = SheetChrome(0xFFEFE8DC.toInt(), 0xFF6A6258.toInt(), 0xFFD9CFC1.toInt(), 0x29AF451F, 0xFFAF451F.toInt(), 0xFFAF451F.toInt(), 0x7329251F)
            val width = 1080f
            val height = 1900f
            val node = android.graphics.RenderNode("charts").apply { setPosition(0, 0, width.toInt(), height.toInt()) }
            val frames = ArrayList<Double>()
            var y = 0.0
            repeat(200) { frame ->
                // A frozen first row, so two panes draw the charts; the scroll moves 37 rows a frame.
                val g = SheetGeometry(rows, cols, 1, 0, 0.0, y, density.toDouble(), width, height, 40f * density, 24f * density)
                val draws = charts.map { SheetPainter.ChartDraw(it, second[it.id!!], selected = false) }
                val start = System.nanoTime()
                val canvas = node.beginRecording()
                painter.draw(canvas, SheetPainter.Frame(g, SheetCells.EMPTY, "Calibri", 11.0, true, false, SheetRange(0, 0, 1, 1), chrome, 11f * density, charts = draws))
                node.endRecording()
                if (frame >= 20) frames += (System.nanoTime() - start) / 1e6
                y = (y + 37 * layout.defaultRowHeight).let { if (it > 340 * layout.defaultRowHeight) 0.0 else it }
            }
            frames.sort()
            val p50 = frames[frames.size / 2]
            val p95 = frames[frames.size * 95 / 100]
            Log.i("SheetsPerf", "20 charts, 2 panes: record ms p50 %.2f p95 %.2f max %.2f over %d frames".format(p50, p95, frames.last(), frames.size))
            // R5 ruling: a generous ceiling only; the real numbers are for a quiet machine or a device.
            assertTrue("p95 frame with 20 charts $p95 ms", p95 < 32.0)
        }
    }

    private companion object {
        const val TAG = "SheetsWave2"
    }
}
