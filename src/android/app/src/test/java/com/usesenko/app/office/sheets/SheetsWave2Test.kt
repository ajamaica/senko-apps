package com.usesenko.app.office.sheets

import com.usesenko.app.R
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.charts.ChartCache
import com.usesenko.app.office.sheets.charts.ChartDisplay
import com.usesenko.app.office.sheets.charts.SheetChart
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Locale

/** R5 wave 2 on Android: charts, PivotTables, `.xls`, PDF options and format-code refusals, against the fake session. */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsWave2Test {
    private val root = OfficeFixtures.temporaryDirectory()
    private val store = DocumentStore(File(root, "Documents"))

    @After fun tearDown() {
        Dispatchers.resetMain()
        SheetsSaves.reset()
        root.deleteRecursively()
    }

    private fun TestScope.opened(fake: FakeSheetsSession, name: String = "Budget.xlsx", moved: MutableList<Pair<File, File>>? = null): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create(name.substringBeforeLast('.'), byteArrayOf(1), name.substringAfterLast('.'))
        return SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" },
            onFileMoved = { old, new -> moved?.add(old to new) })
    }

    private fun TestScope.settle() {
        repeat(3) {
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
    }

    private fun assertJson(expected: String, actual: String) =
        assertTrue("$actual is $expected", JSONObject(expected).similar(JSONObject(actual)))

    /** Saves write on Dispatchers.IO, in real time: waits for [done] while the test's clock stands still. */
    private fun TestScope.await(done: () -> Boolean) {
        repeat(200) {
            runCurrent()
            if (done()) return
            Thread.sleep(10)
        }
    }

    private fun chartJson(id: Long, row: Int = 1, col: Int = 1, kind: String = "columnClustered", title: String? = "Sales") = JSONObject()
        .put("id", id).put("kind", kind).put("series", 2).apply { title?.let { put("title", it) } }
        .put("anchor", JSONObject().put("row", row).put("col", col).put("dx", 0.0).put("dy", 0.0).put("width", 240.0).put("height", 150.0)
            .put("mode", "moveAndSize").put("range", "B2:F11"))

    // Charts

    @Test fun theChartListParsesEveryEntryAndSkipsBadOnes() {
        val list = JSONArray().put(chartJson(1)).put(JSONObject().put("kind", "unsupported").put("type", "surface3D").put("reason", "not modelled")
            .put("part", "xl/charts/chart2.xml").put("anchor", JSONObject().put("row", 12).put("col", 0).put("width", 240.0).put("height", 150.0)))
            .put(JSONObject().put("id", 3)) // no anchor: skipped
        val charts = SheetChart.list(list)
        assertEquals(2, charts.size)
        assertEquals(1L, charts[0].id)
        assertEquals(SheetRange.fromA1("B2:F11"), charts[0].anchor.range)
        assertFalse(charts[0].unsupported)
        assertTrue(charts[1].unsupported)
        assertEquals("surface3D", charts[1].unsupportedType)
        assertEquals("column", SheetChart.family("columnStacked100"))
        assertEquals("line", SheetChart.family("lineMarkers"))
    }

    /** The display list: every item type, colours with alpha, path steps; an unknown item type is skipped. */
    @Test fun aDisplayListParses() {
        val o = JSONObject().put("chart", 7).put("width", 240.0).put("height", 150.0).put("truncated", true).put("capped", JSONArray().put("points"))
            .put("items", JSONArray()
                .put(JSONObject().put("type", "clip").put("x", 0).put("y", 0).put("w", 240).put("h", 150))
                .put(JSONObject().put("type", "rect").put("x", 1).put("y", 2).put("w", 3).put("h", 4).put("fill", "#FF000080")
                    .put("stroke", JSONObject().put("color", "#00FF00").put("width", 0.5)))
                .put(JSONObject().put("type", "line").put("points", JSONArray().put(JSONArray().put(0).put(0)).put(JSONArray().put(10).put(5))).put("color", "#000000").put("width", 1).put("dash", true))
                .put(JSONObject().put("type", "path").put("d", JSONArray().put(JSONArray().put("M").put(5).put(5)).put(JSONArray().put("A").put(5).put(10).put(5).put(0).put(6.2832)).put(JSONArray().put("Z"))).put("fill", "#156082"))
                .put(JSONObject().put("type", "text").put("role", "axis").put("x", 6).put("y", 68.9).put("text", "Amount").put("rotation", -90)
                    .put("font", JSONObject().put("family", "system").put("size", 10).put("weight", 700).put("color", "#595959"))
                    .put("align", "center").put("textAnchor", "middle").put("valign", "top").put("left", -10.16).put("width", 32.31).put("baseline", 76.9))
                .put(JSONObject().put("type", "sparkle")))
        val d = ChartDisplay.parse(o)
        assertEquals(5, d.items.size)
        assertTrue(d.truncated)
        assertEquals(listOf("points"), d.capped)
        val rect = d.items[1] as ChartDisplay.Item.Rect
        assertEquals("#RRGGBBAA: alpha first", 0x80FF0000.toInt(), rect.fill)
        assertEquals(0xFF00FF00.toInt(), rect.stroke!!.color)
        assertTrue((d.items[2] as ChartDisplay.Item.Line).dash)
        val path = d.items[3] as ChartDisplay.Item.Path
        assertEquals(ChartDisplay.Op.Arc(5.0, 10.0, 5.0, 0.0, 6.2832), path.ops[1])
        val text = d.items[4] as ChartDisplay.Item.Text
        assertTrue(text.bold)
        assertEquals(-90.0, text.rotation, 0.0)
        assertEquals(76.9, text.baseline, 0.0)
        assertEquals(ChartDisplay.Item.Text.Anchor.MIDDLE, text.anchor)
    }

    @Test fun aTextRunsAnchorIsStartMiddleOrEnd() {
        fun anchor(extra: JSONObject.() -> Unit): ChartDisplay.Item.Text {
            val item = JSONObject().put("type", "text").put("role", "legend").put("x", 0).put("y", 0).put("text", "t")
                .put("font", JSONObject().put("family", "system").put("size", 9).put("weight", 400).put("color", "#000000"))
                .put("left", 4).put("width", 20).put("baseline", 8)
            item.extra()
            val o = JSONObject().put("chart", 1).put("width", 50).put("height", 50).put("items", JSONArray().put(item))
            return ChartDisplay.parse(o).items[0] as ChartDisplay.Item.Text
        }
        assertEquals(ChartDisplay.Item.Text.Anchor.START, anchor { put("textAnchor", "start") }.anchor)
        assertEquals(ChartDisplay.Item.Text.Anchor.MIDDLE, anchor { put("textAnchor", "middle") }.anchor)
        assertEquals(ChartDisplay.Item.Text.Anchor.END, anchor { put("textAnchor", "end") }.anchor)
        assertEquals("no textAnchor: align says it", ChartDisplay.Item.Text.Anchor.END, anchor { put("align", "right") }.anchor)
        assertEquals(ChartDisplay.Item.Text.Anchor.START, anchor { }.anchor)
    }

    /**
     * The cache: a chart is rendered again when the workbook changed (any edit: data or anchor), the zoom moved a step,
     * or the appearance changed; never for a scroll. Charts gone from the list are dropped.
     */
    @Test fun theChartCacheRendersAgainOnlyWhenItMust() {
        val cache = ChartCache()
        val key = ChartCache.Key(0, 1, revision = 3, width = 240.0, height = 150.0, scale = cache.scaleStep(2.625), dark = false)
        assertTrue(cache.needs(key))
        cache.put(key, ChartDisplay(1, 240.0, 150.0, emptyList(), false, emptyList()))
        assertFalse("the same frame again (a scroll)", cache.needs(key))
        assertTrue("an edit", cache.needs(key.copy(revision = 4)))
        assertTrue("another zoom step", cache.needs(key.copy(scale = cache.scaleStep(2.625 * 1.25))))
        assertFalse("within the same step", cache.needs(key.copy(scale = cache.scaleStep(2.7))))
        assertTrue("dark", cache.needs(key.copy(dark = true)))
        assertTrue("resized", cache.needs(key.copy(width = 300.0)))
        assertNotNull(cache.get(0, 1))
        cache.keep(0, emptySet())
        assertNull("deleted from the list", cache.get(0, 1))
        assertEquals(16.0, cache.scaleStep(40.0), 0.0)
        val request = JSONObject(ChartCache.request(2, SheetChart.parse(chartJson(9)), 2.75, dark = true))
        assertEquals(9L, request.getLong("chart"))
        assertEquals(2, request.getInt("sheet"))
        assertEquals("the anchor's unzoomed size", 240.0, request.getDouble("width"), 0.0)
        assertEquals(2.75, request.getDouble("scale"), 0.0)
        assertEquals("dark", request.getString("appearance"))
    }

    /** The model renders each chart once, again after an edit, and not on a scroll; another sheet starts clean. */
    @Test fun theModelRendersChartsOncePerChange() = runTest {
        val fake = FakeSheetsSession().apply { chartList = JSONArray().put(chartJson(1)).put(chartJson(2, row = 20)) }
        val model = opened(fake)
        model.load()
        settle()
        assertEquals(2, model.charts.size)
        model.renderCharts(2.625, dark = false)
        settle()
        assertEquals(2, fake.chartRequests.size)
        assertEquals(setOf(1L, 2L), model.chartDisplays.keys)
        model.renderCharts(2.625, dark = false)
        settle()
        assertEquals("nothing changed: no render", 2, fake.chartRequests.size)
        model.select(5, 5)
        model.beginEdit("42")
        model.commit(SheetsModel.Move.NONE)
        settle()
        model.renderCharts(2.625, dark = false)
        settle()
        assertEquals("after an edit, both again", 4, fake.chartRequests.size)
        model.renderCharts(2.625, dark = true)
        settle()
        assertEquals("dark", 6, fake.chartRequests.size)
        assertEquals("dark", fake.chartRequests.last().getString("appearance"))
    }

    /** Insert › Chart: the picker's choices (recommendations first), U-3, insert.chart on the selection, then selected. */
    @Test fun insertingAChartSelectsIt() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        model.select(0, 0)
        model.extendTo(3, 2)
        settle()
        model.perform(SheetAction.INSERT_CHART)
        settle()
        val (mode, choices) = model.chartPicker!!
        assertEquals(SheetsModel.ChartPicker.INSERT, mode)
        assertEquals("Clustered Column", choices.first().label)
        assertTrue("the main types follow", choices.any { it.type == "pie" })
        assertEquals("no duplicate of the recommended column", 1, choices.count { it.key == "column/" })
        model.chartPicker = null
        model.insertChart(choices.first())
        settle()
        val sent = fake.sent("insert.chart").single()
        assertEquals("A1:C4", sent.getString("range"))
        assertEquals("column", sent.getString("type"))
        assertEquals("clustered", sent.getString("subtype"))
        assertEquals(1L, model.selectedChart)
        // Its menu: title, legend, delete, each with the chart's id.
        model.setChartTitle("Q3")
        model.setChartLegend(false)
        model.moveChart(5, 1)
        settle()
        assertEquals("Q3", fake.sent("chart.set")[0].getString("title"))
        assertEquals("none", fake.sent("chart.set")[1].getString("legend"))
        assertEquals("B6", fake.sent("chart.move").single().getString("at"))
        assertTrue(fake.sent("chart.set").all { it.getLong("chart") == 1L })
        model.selectChart(1)
        assertTrue(model.showChartData())
        assertEquals(SheetRange(0, 0, 4, 3), model.selection.range)
        model.selectChart(1)
        model.deleteChart()
        settle()
        assertEquals(1, fake.sent("chart.delete").size)
        assertNull(model.selectedChart)
    }

    @Test fun chartTypeChoicesMergeTheRecommendations() {
        val rec = SheetChartTypes.recommendations(JSONArray().put(JSONObject().put("type", "line").put("label", "Line")).put(JSONObject().put("label", "no type")))
        assertEquals(listOf(SheetChartTypes.Type("line", null, "Line")), rec)
        val merged = SheetChartTypes.merge(rec)
        assertEquals(rec.first(), merged.first())
        assertEquals(SheetChartTypes.MAIN.size, merged.size)
        assertEquals(SheetChartTypes.MAIN, SheetChartTypes.merge(SheetChartTypes.recommendations(null)))
        // GridCraft's "column" (Clustered Column) is the main list's column/clustered: listed once.
        val column = SheetChartTypes.recommendations(JSONArray().put(JSONObject().put("type", "column").put("label", "Clustered Column")))
        assertEquals(SheetChartTypes.MAIN.size, SheetChartTypes.merge(column).size)
    }

    // PivotTables

    private val pivotJson = JSONObject().put("id", 4).put("name", "PivotTable1").put("sheet", "Sheet1").put("anchor", "A3").put("range", "A3:C8")
        .put("source", "Data!A1:D20")
        .put("rows", JSONArray().put(JSONObject().put("field", "Region").put("sort", "asc")))
        .put("columns", JSONArray())
        .put("values", JSONArray().put(JSONObject().put("field", "Sales").put("func", "sum").put("name", "Sum of Sales")))
        .put("filters", JSONArray().put(JSONObject().put("field", "Year").put("selected", JSONObject.NULL).put("report", true)))

    @Test fun pivotListsAndFieldsParse() {
        val list = SheetPivots.list(JSONArray().put(pivotJson).put("junk"))
        val p = list.single()
        assertEquals("PivotTable1", p.name)
        assertEquals(SheetRange.fromA1("A3:C8"), p.range)
        assertEquals(listOf("Region"), p.fields(SheetPivots.Area.ROWS))
        assertEquals(listOf("Sum of Sales"), p.fields(SheetPivots.Area.VALUES))
        assertEquals(listOf("Year"), p.fields(SheetPivots.Area.FILTERS))
        assertTrue(p.holds("Sheet1", 4, 1))
        assertFalse(p.holds("Sheet1", 1, 1))
        assertFalse(p.holds("Data", 4, 1))
        val fields = SheetPivots.fields(JSONObject().put("fields", JSONArray()
            .put(JSONObject().put("name", "Region").put("numeric", false).put("areas", JSONArray().put("rows")))
            .put(JSONObject().put("name", "Sales").put("numeric", true).put("areas", JSONArray().put("data")))))
        assertEquals(setOf(SheetPivots.Area.ROWS), fields[0].areas)
        assertEquals(setOf(SheetPivots.Area.VALUES), fields[1].areas)
        assertTrue(fields[1].numeric)
    }

    @Test fun pivotCommandsAndRefusals() {
        assertJson("""{"pivot":"P","field":"Sales","area":"values"}""", SheetPivots.add("P", "Sales", SheetPivots.Area.VALUES).toString())
        assertJson("""{"pivot":"P","field":"Region","from":"rows","to":"columns","position":0}""",
            SheetPivots.move("P", "Region", SheetPivots.Area.ROWS, SheetPivots.Area.COLUMNS, 0).toString())
        assertEquals("average", SheetPivots.aggregate("P", "Sum of Sales", SheetPivots.Func.AVERAGE).getString("func"))
        assertEquals("new", SheetPivots.create("A1:D20").getString("destination"))
        assertTrue(SheetPivots.replacing(SheetPivots.add("P", "Sales", SheetPivots.Area.VALUES)).getBoolean("replace"))
        assertEquals(SheetPivots.Refusal.REPLACE, SheetPivots.refusal("would_overwrite"))
        for (r in listOf("overlaps_pivot", "overlaps_table", "overlaps_source", "no_room")) assertEquals(SheetPivots.Refusal.NO_ROOM, SheetPivots.refusal(r))
        assertEquals(SheetPivots.Refusal.BAD_FIELD, SheetPivots.refusal("bad_field"))
        assertEquals(SheetPivots.Refusal.OTHER, SheetPivots.refusal("something_new"))
        assertEquals(SheetPivots.Refusal.OTHER, SheetPivots.refusal(null))
    }

    /**
     * Insert › PivotTable: from the selection onto a new sheet, shown with the panel open; `would_overwrite` asks "Replace
     * the data?" and Replace sends it again with `replace: true`; another reason shows its own message, by reason.
     */
    @Test fun aPivotTableIsMadeAndItsPanelEditsIt() = runTest {
        val fake = FakeSheetsSession().apply { cells["A1"] = "Region"; cells["B1"] = "Sales"; cells["A2"] = "North"; cells["B2"] = "3" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(0, 0)
        model.extendTo(1, 1)
        settle()
        fake.refuseNext["insert.pivotTable"] = "would_overwrite"
        model.perform(SheetAction.INSERT_PIVOT)
        settle()
        assertEquals("insert.pivotTable", model.pivotReplace?.first)
        model.confirmPivotReplace(true)
        settle()
        assertTrue(fake.sent("insert.pivotTable").last().getBoolean("replace"))
        assertEquals("A1:B2", fake.sent("insert.pivotTable").last().getString("source"))
        assertEquals("the new sheet shows", "Sheet2", model.shownSheet)
        assertTrue(model.pivotPanelOpen)
        assertEquals("the report's first cell is selected, so the panel finds it", "A3", model.selection.a1)

        // The panel works on the PivotTable at the active cell.
        fake.pivotList = JSONArray().put(JSONObject(pivotJson.toString()).put("sheet", "Sheet2"))
        model.select(4, 0)
        model.perform(SheetAction.CLEAR) // any change reads pivot.list again
        settle()
        assertNotNull(model.activePivot)
        assertTrue(model.menuItems.any { it.action == SheetAction.PIVOT_FIELDS })
        model.addPivotField("Sales", SheetPivots.Area.VALUES)
        model.setPivotAggregation("Sum of Sales", SheetPivots.Func.AVERAGE)
        model.movePivotField("Region", SheetPivots.Area.ROWS, SheetPivots.Area.COLUMNS)
        model.removePivotField("Year", SheetPivots.Area.FILTERS)
        model.refreshPivot()
        settle()
        assertEquals("PivotTable1", fake.sent("pivot.addField").single().getString("pivot"))
        assertEquals("average", fake.sent("pivot.valueSettings").single().getString("func"))
        assertEquals("columns", fake.sent("pivot.moveField").single().getString("to"))
        assertEquals(1, fake.sent("pivot.removeField").size)
        assertEquals(1, fake.sent("pivot.refresh").size)
        fake.refuseNext["pivot.addField"] = "bad_field"
        model.addPivotField("Gone", SheetPivots.Area.ROWS)
        settle()
        assertEquals(SheetPivots.Refusal.BAD_FIELD, model.pivotRefusal?.refusal)
        model.deletePivot()
        settle()
        assertEquals(1, fake.sent("pivot.delete").size)
        assertFalse(model.pivotPanelOpen)
    }

    // .xls, .tsv

    @Test fun xlsFilesSaveAsXlsxBeside() {
        assertTrue(SheetFiles.isXls("Old.XLS"))
        assertTrue(SheetFiles.isXls("Form.xlt"))
        assertFalse(SheetFiles.isXls("New.xlsx"))
        assertEquals("xlsx", SheetFiles.saveFormat(File("Old.xls")))
        assertEquals("Old", SheetFiles.xlsxTitle(File("/x/Old.xls")))
        assertEquals(SheetFiles.XLS_MIME, SheetFiles.mime(File("Old.xls")))
        assertEquals("xls", SheetFiles.extensionForMime("application/vnd.ms-excel"))
        assertTrue("xls" in DocumentStore.SHEET_EXTENSIONS && "xlt" in DocumentStore.SHEET_EXTENSIONS)
    }

    /** An .xls is never written: the first save creates "Old.xlsx" beside it, the screen moves there, the .xls stays. */
    @Test fun editingAnXlsSavesANewXlsx() = runTest {
        val fake = FakeSheetsSession().apply {
            openWarnings = listOf(SheetWarning("xls_import", "Imported from an Excel 97-2003 (.xls) workbook", SheetWarning.Effect.DROPPED, summary = "Fonts"))
        }
        val moved = mutableListOf<Pair<File, File>>()
        val model = opened(fake, "Old.xls", moved)
        val xls = model.file
        model.load()
        settle()
        assertEquals(xls, model.xlsSource)
        model.beginEdit("7")
        model.keepEditing() // U-3: the import drops formatting
        model.commit(SheetsModel.Move.NONE)
        settle()
        await { model.file.name != "Old.xls" }
        assertEquals("Old.xlsx", model.file.name)
        assertNull("no .xls left to note", model.xlsSource)
        assertEquals(listOf(xls to model.file), moved)
        assertEquals("the .xls is as it was", 1, xls.readBytes().size)
        assertEquals("xlsx", fake.formats.last())
        assertTrue(model.file.readText().contains("A1=7"))
        // A second save goes to the same .xlsx.
        model.select(1, 0)
        model.beginEdit("8")
        model.commit(SheetsModel.Move.NONE)
        settle()
        await { model.file.readText().contains("A2=8") }
        assertEquals("Old.xlsx", model.file.name)
        assertEquals(listOf("Old.xls", "Old.xlsx"), store.listSheets().map { it.file.name }.sorted())
    }

    /** An .xls already has an "Old.xlsx" beside it: the new one takes the next free name. */
    @Test fun anXlsNeverOverwritesAnXlsxOfItsName() = runTest {
        store.create("Old", "mine".toByteArray(), "xlsx")
        val fake = FakeSheetsSession()
        val model = opened(fake, "Old.xls")
        model.load()
        settle()
        model.beginEdit("1")
        model.commit(SheetsModel.Move.NONE)
        settle()
        await { model.file.name != "Old.xls" }
        assertEquals("Old 2.xlsx", model.file.name)
        assertEquals("mine", File(model.file.parentFile, "Old.xlsx").readText())
    }

    /** Ask Senko never writes an .xls in place. */
    @Test fun theAgentNeverEditsAnOpenXls() = runTest {
        val model = opened(FakeSheetsSession(), "Old.xls")
        model.load()
        settle()
        val refused = runCatching { model.agentEdit("""[{"id":"cell.set","params":{"cell":"A1","input":"1"}}]""", null) }.exceptionOrNull()
        assertEquals("permission", (refused as? com.usesenko.app.office.sheets.agent.SheetsAgentFailure)?.code)
        assertEquals(com.usesenko.app.office.sheets.agent.SheetsAgent.XLS_MESSAGE, refused?.message)
    }

    /** A .tsv saves as TSV (never .xlsx bytes) and keeps its name. */
    @Test fun aTsvSavesAsTsv() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake, "Trips.tsv")
        model.load()
        settle()
        model.beginEdit("Lima")
        model.commit(SheetsModel.Move.NONE)
        settle()
        assertEquals("tsv", fake.formats.last())
        assertEquals("Trips.tsv", model.file.name)
        assertEquals("tsv", SheetFiles.saveFormat(File("x.TSV")))
    }

    // PDF options

    @Test fun pdfOptionsAreTheEnginesJson() {
        val sel = SheetRange(1, 1, 10, 3)
        assertJson("""{"format":"pdf","sheets":"all","fit":"page","orientation":"portrait","paper":"Letter"}""",
            SheetPdfOptions().json(2, sel))
        assertJson("""{"format":"pdf","sheet":2,"fit":"width","orientation":"landscape","paper":"A4"}""",
            SheetPdfOptions(SheetPdfOptions.Scope.SHEET, SheetPdfOptions.Fit.WIDTH, SheetPdfOptions.Orientation.LANDSCAPE, SheetPdfOptions.Paper.A4).json(2, sel))
        assertEquals("B2:D11", JSONObject(SheetPdfOptions(SheetPdfOptions.Scope.SELECTION).json(0, sel)).getString("range"))
        assertEquals(SheetPdfOptions.Paper.LETTER, SheetPdfOptions.defaultPaper(Locale.US))
        assertEquals(SheetPdfOptions.Paper.LETTER, SheetPdfOptions.defaultPaper(Locale.CANADA))
        assertEquals(SheetPdfOptions.Paper.A4, SheetPdfOptions.defaultPaper(Locale.GERMANY))
        assertEquals(SheetPdfOptions.Paper.A4, SheetPdfOptions.defaultPaper(Locale.JAPAN))
    }

    @Test fun thePdfOfOptionsGoesToTheEngine() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        val bytes = model.pdf(SheetPdfOptions(SheetPdfOptions.Scope.SHEET))
        assertTrue(SheetsExport.isPdf(bytes!!))
        assertJson("""{"format":"pdf","sheet":0,"fit":"page","orientation":"portrait","paper":"Letter"}""", fake.formats.last())
    }

    // Format codes

    @Test fun refusedFormatCodesSayWhy() {
        assertEquals(R.string.sheets_code_unclosed_quote, SheetNumberFormats.refusal("unclosed_quote"))
        assertEquals(R.string.sheets_code_unknown_token, SheetNumberFormats.refusal("unknown_token"))
        assertEquals(R.string.sheets_code_sections, SheetNumberFormats.refusal("sections"))
        assertNull(SheetNumberFormats.refusal("something_new"))
        assertNull(SheetNumberFormats.refusal(null))
    }

    @Test fun aRefusedCodeShowsItsReasonUnderTheField() = runTest {
        val fake = FakeSheetsSession().apply { refusedCode = "0\"kg"; refusedReason = "unclosed_quote" }
        val model = opened(fake)
        model.load()
        settle()
        model.customField(shown = true)
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "0\"kg")
        settle()
        assertNotNull(model.customError)
        assertEquals("unclosed_quote", model.customReason)
    }

    // R5e fix round 1

    /** I1: the revision is state the grid keys its chart render on, so an edit of a chart's data renders it again. */
    @Test fun theRevisionIsPublishedAfterEveryChange() = runTest {
        val model = opened(FakeSheetsSession())
        model.load()
        settle()
        val before = model.revisionNow
        model.select(5, 5)
        model.beginEdit("42")
        model.commit(SheetsModel.Move.NONE)
        settle()
        assertTrue("an edit moves the published revision: $before to ${model.revisionNow}", model.revisionNow > before)
    }

    /**
     * M2: coming back to a sheet at the revision it was rendered at shows its charts from the cache, with no second render
     * (the display list is the same instance); after a change of the workbook it renders again.
     */
    @Test fun aSheetsChartsComeBackWithoutRendering() = runTest {
        val fake = FakeSheetsSession().apply {
            sheetNames = listOf("Sheet1", "Sheet2")
            chartList = JSONArray().put(chartJson(1))
            activateBumpsRevision = false
        }
        val model = opened(fake)
        model.load()
        settle()
        model.renderCharts(2.625, dark = false)
        settle()
        assertEquals(1, fake.chartRequests.size)
        val shown = model.chartDisplays[1L]
        assertNotNull(shown)
        val revision = model.revisionNow
        model.selectSheet(1)
        settle()
        assertTrue("another sheet: no stale display lists", model.chartDisplays.isEmpty())
        model.selectSheet(0)
        settle()
        assertEquals("showing a sheet doesn't change the workbook", revision, model.revisionNow)
        model.renderCharts(2.625, dark = false)
        settle()
        assertEquals("no second render", 1, fake.chartRequests.size)
        assertSame("the list from the cache, drawn again", shown, model.chartDisplays[1L])
        model.select(5, 5)
        model.beginEdit("42")
        model.commit(SheetsModel.Move.NONE)
        settle()
        model.renderCharts(2.625, dark = false)
        settle()
        assertEquals("a change of the workbook renders again", 2, fake.chartRequests.size)
    }

    /** N2: a pass of many charts publishes them together (or every CHART_PUBLISH_MS), not once each. */
    @Test fun aRenderPassPublishesItsChartsTogether() = runTest {
        val fake = FakeSheetsSession().apply {
            chartList = JSONArray().apply { for (i in 1..12) put(chartJson(i.toLong(), row = i * 12)) }
        }
        val model = opened(fake)
        model.load()
        settle()
        // What the screen shows while each chart of the pass is being rendered: nothing yet, then all twelve at the end.
        val shownDuringPass = ArrayList<Int>()
        fake.onChartRender = { shownDuringPass += model.chartDisplays.size }
        model.renderCharts(2.625, dark = false)
        settle()
        assertEquals(12, fake.chartRequests.size)
        assertTrue("not published one by one: $shownDuringPass", shownDuringPass.all { it == 0 })
        assertEquals(12, model.chartDisplays.size)
    }

    /** M3: a field in two areas is removed by one command with no area (one undo step). */
    @Test fun removingAFieldFromEveryAreaIsOneCommand() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        fake.pivotList = JSONArray().put(JSONObject(pivotJson.toString()))
        model.select(4, 0)
        model.perform(SheetAction.CLEAR)
        settle()
        assertNotNull(model.activePivot)
        model.removePivotField("Region", null)
        settle()
        val sent = fake.sent("pivot.removeField").single()
        assertFalse("no area: every area", sent.has("area"))
        assertEquals("Region", sent.getString("field"))
        model.removePivotField("Region", SheetPivots.Area.ROWS)
        settle()
        assertEquals("rows", fake.sent("pivot.removeField").last().getString("area"))
    }

    /** M4: after no_pivot or bad_field the panel reads the list and the fields again. */
    @Test fun aStalePanelReadsAgainAfterARefusal() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        fake.pivotList = JSONArray().put(JSONObject(pivotJson.toString()))
        model.select(4, 0)
        model.perform(SheetAction.CLEAR)
        settle()
        val lists = fake.log.count { it.startsWith("pivot.list") }
        val fields = fake.log.count { it.startsWith("pivot.fields") }
        fake.refuseNext["pivot.addField"] = "bad_field"
        model.addPivotField("Gone", SheetPivots.Area.ROWS)
        settle()
        assertEquals(SheetPivots.Refusal.BAD_FIELD, model.pivotRefusal?.refusal)
        assertTrue("pivot.list again", fake.log.count { it.startsWith("pivot.list") } > lists)
        assertTrue("pivot.fields again", fake.log.count { it.startsWith("pivot.fields") } > fields)
    }

    /** M5: every aggregation GridCraft has is known by id, in any case; an unknown one is not turned into Sum. */
    @Test fun everyAggregationHasAName() {
        val documented = listOf("sum", "count", "average", "max", "min", "product", "countNumbers", "stdDev", "stdDevP", "var", "varP")
        for (id in documented) assertNotNull(id, SheetPivots.func(id))
        assertEquals(documented.size, SheetPivots.Func.entries.size)
        assertEquals(SheetPivots.Func.STD_DEV_P, SheetPivots.func("STDDEVP"))
        assertNull(SheetPivots.func("median"))
    }

    /** M7: the note names the .xlsx the save will make, "Old 2.xlsx" when "Old.xlsx" is taken. */
    @Test fun theXlsNoteNamesTheRealXlsx() = runTest {
        val model = opened(FakeSheetsSession(), "Old.xls")
        assertEquals("Old.xlsx", model.xlsxName())
        store.create("Old", byteArrayOf(1), "xlsx")
        assertEquals("Old 2.xlsx", model.xlsxName())
        assertNull(opened(FakeSheetsSession(), "Plain.xlsx").xlsxName())
    }

    /** The ruling: Show data only for a chart whose source this session knows (an inserted one). */
    @Test fun showDataIsOfferedOnlyForAKnownSource() = runTest {
        val fake = FakeSheetsSession().apply { chartList = JSONArray().put(chartJson(7)) }
        val model = opened(fake)
        model.load()
        settle()
        assertFalse("a chart read from a file", model.canShowChartData(7L))
        assertFalse(model.canShowChartData(null))
        model.select(0, 0)
        model.extendTo(3, 2)
        settle()
        model.insertChart(SheetChartTypes.MAIN.first())
        settle()
        assertTrue("the chart inserted here", model.canShowChartData(1L))
    }

    /** M1: a point in a frozen pane is tested by that pane's mapping, never by the scrolling pane's. */
    @Test fun aTapInAFrozenPaneNeverFindsAChartScrolledUnderIt() {
        val rows = SheetAxis(15.0, emptyList(), SheetAxis.MAX_ROWS)
        val cols = SheetAxis(48.0, emptyList(), SheetAxis.MAX_COLS)
        // Row 0 frozen; scrolled to row 40; a chart anchored at row 40 shows in the scrolling pane only.
        val g = SheetGeometry(rows, cols, 1, 0, 0.0, 40 * 15.0, 1.0, 400f, 600f, 40f, 24f)
        val chart = SheetChart.parse(chartJson(1, row = 40, col = 0))
        val top = g.paneAt(100f, 30f)!!
        assertEquals("the frozen row's pane", g.paneX, top.left, 0f)
        val inFrozen = chartRect(top.geometry, chart)
        assertFalse("not in the frozen pane's mapping", 30f in inFrozen[1]..inFrozen[3])
        val scrolling = g.paneAt(100f, 100f)!!
        val inScrolling = chartRect(scrolling.geometry, chart)
        assertTrue("in the scrolling pane's", 100f in inScrolling[1]..inScrolling[3])
        assertNull("over the headers", g.paneAt(10f, 10f))
    }

    /** A chart anchored far past the used range can be scrolled to: the limits take every chart's rectangle in (R5e). */
    @Test fun theSheetScrollsToEveryChart() {
        val rows = SheetAxis(15.0, emptyList(), SheetAxis.MAX_ROWS)
        val cols = SheetAxis(48.0, emptyList(), SheetAxis.MAX_COLS)
        val g = SheetGeometry(rows, cols, 0, 0, 0.0, 0.0, 1.0, 400f, 600f, 40f, 24f)
        val used = SheetRange(0, 0, 10, 5)
        val chart = SheetChart.parse(chartJson(1, row = 600, col = 120))
        val right = cols.offset(120) + 240.0
        val bottom = rows.offset(600) + 150.0
        val paneW = (400f - g.paneX).toDouble()
        val paneH = (600f - g.paneY).toDouble()
        val (x0, y0) = scrollLimits(g, rows, cols, used, SheetSelection.cell(0, 0), 0, 0, emptyList())
        assertTrue("without charts the sheet stops short of it", x0 + paneW < right && y0 + paneH < bottom)
        val (x, y) = scrollLimits(g, rows, cols, used, SheetSelection.cell(0, 0), 0, 0, listOf(chart))
        assertTrue("its right edge can be scrolled into view: $x", x + paneW >= right)
        assertTrue("its bottom edge too: $y", y + paneH >= bottom)
        // A chart inside the used range changes nothing.
        val near = SheetChart.parse(chartJson(2, row = 1, col = 1))
        assertEquals(x0 to y0, scrollLimits(g, rows, cols, used, SheetSelection.cell(0, 0), 0, 0, listOf(near)))
    }
}
