package com.usesenko.app.office.sheets

import android.os.Looper
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.sheets.core.SheetColor
import com.usesenko.app.office.sheets.core.SheetFrozen
import com.usesenko.app.office.sheets.core.SheetInfo
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetSizeRun
import com.usesenko.app.office.sheets.core.SheetStyle
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.sheets.core.SheetsLocale
import com.usesenko.app.office.sheets.core.SheetsNative
import com.usesenko.app.office.sheets.core.dropped
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicReference

/** The Kotlin wrapper over `ss_call` (iOS: SheetsEngineTests.swift). */
@RunWith(AndroidJUnit4::class)
class SheetsEngineTest {
    private fun fixture(name: String): ByteArray =
        InstrumentationRegistry.getInstrumentation().context.assets.open("sheets/files/$name").use { it.readBytes() }

    private suspend fun failure(block: suspend () -> Unit): SheetsEngine.BridgeException = try {
        block()
        fail("expected a BridgeException")
        error("unreachable")
    } catch (e: SheetsEngine.BridgeException) {
        e
    }

    @Test
    fun versionNamesThePinnedGridCraft() = runBlocking {
        assertEquals("fc9fd456b70041e7beced6d295085b83349c3ea3", SheetsEngine.version().json().getString("gridcraft"))
    }

    /** Callers on the main thread just suspend: every `ss_call` runs on the one core thread. */
    @Test
    fun workRunsOnTheCoreThreadNeverTheMainThread() = runBlocking {
        assertFalse(SheetsEngine.isOnCoreThread)
        val fromMain = withContext(Dispatchers.Main) {
            assertTrue(Looper.getMainLooper().isCurrentThread)
            SheetsEngine.version()
            SheetsEngine.onCore { Thread.currentThread() to SheetsEngine.isOnCoreThread }
        }
        assertTrue(fromMain.second)
        assertFalse(fromMain.first == Looper.getMainLooper().thread)
        val again = SheetsEngine.onCore { Thread.currentThread() }
        assertEquals("one thread for every call", fromMain.first, again)
    }

    /** Empty input may be null or an empty array: with length 0 the core never reads the pointer. */
    @Test
    fun emptyInputIsNullOrAnEmptyArray() = runBlocking {
        val (fromNull, fromEmpty) = SheetsEngine.onCore {
            SheetsNative.call(SheetsEngine.VERSION, 0, 0, null) to SheetsNative.call(SheetsEngine.VERSION, 0, 0, ByteArray(0))
        }
        assertNotNull(fromNull)
        assertNotNull(fromEmpty)
        assertEquals(SheetsEngine.OK, fromNull!!.status)
        assertEquals(SheetsEngine.OK, fromEmpty!!.status)
        assertArrayEquals(fromNull.bytes, fromEmpty.bytes)
        SheetsEngine.create().use { engine ->
            assertTrue(engine.commands().jsonArray().length() > 0)
            assertTrue(engine.inspect().json().has("document"))
        }
    }

    @Test
    fun errorsCarryTheEngineCode() = runBlocking {
        val engine = SheetsEngine.create()
        assertEquals("stale", failure { engine.run("""{"id":"cell.set","params":{"cell":"A1","input":"1"}}""", 9) }.code)
        assertEquals("blocked", failure { engine.run("""{"id":"insert.picture","params":{"path":"/etc/hosts"}}""", 1) }.code)
        assertEquals("invalid", failure { SheetsEngine.open("a/b.xlsx", byteArrayOf(1)) }.code)
        engine.close()
        assertEquals(SheetsEngine.HANDLE, failure { engine.inspect() }.status)
    }

    /** close() never blocks: it queues SS_CLOSE, so the core's 4 workbook slots free up in order. */
    @Test
    fun closedWorkbooksFreeTheirSlots() = runBlocking {
        repeat(3) {
            val engines = List(4) { SheetsEngine.create() }
            assertEquals("the core holds 4 workbooks", "limit", failure { SheetsEngine.create() }.code)
            engines.forEach { it.close() }
        }
    }

    /** Opens 4 workbooks and drops them without close(). A separate frame, so nothing keeps them. */
    private suspend fun dropFourEngines() {
        List(4) { SheetsEngine.create() }
    }

    /** An engine dropped without close() is closed on the core thread once the GC reclaims it
     *  (iOS closes it in deinit), so its slot comes back. */
    @Test
    fun droppedEnginesFreeTheirSlots() = runBlocking {
        dropFourEngines()
        var tracked = SheetsEngine.trackedEngines()
        for (attempt in 0 until 100) {
            if (tracked == 0) break
            System.gc()
            Runtime.getRuntime().runFinalization()
            Thread.sleep(50)
            tracked = SheetsEngine.trackedEngines()
        }
        assertEquals("every dropped engine was reclaimed and closed", 0, tracked)
        val engines = List(4) { SheetsEngine.create() }
        engines.forEach { it.close() }
    }

    /** A call the core has started is never lost to cancellation: the caller still gets its result,
     *  as with iOS's continuation, so it never holds a stale revision. */
    @Test
    fun cancellingACallerStillDeliversTheAppliedResult() = runBlocking {
        SheetsEngine.create().use { engine ->
            // Hold the core thread, queue the edit behind it, then cancel the edit's caller.
            val started = CountDownLatch(1)
            val gate = CountDownLatch(1)
            val busy = launch(Dispatchers.Default) { SheetsEngine.onCore { started.countDown(); gate.await() } }
            started.await()
            val got = AtomicReference<SheetsEngine.Output?>()
            val caller = launch(Dispatchers.Default, start = CoroutineStart.UNDISPATCHED) {
                got.set(engine.edit("""[{"id":"cell.set","params":{"cell":"A1","input":"7"}}]""", 1))
            }
            caller.cancel()
            gate.countDown()
            caller.join()
            busy.join()
            assertTrue(caller.isCancelled)
            assertEquals("the applied edit came back to the cancelled caller", 2L, got.get()?.revision)
            val view = engine.viewport("""{"row":0,"col":0,"rows":1,"cols":1}""").json()
            assertEquals("7", view.getJSONArray("cells").getJSONObject(0).getString("text"))
        }
    }

    @Test
    fun savingAnXlsmAsXlsxWarnsThatMacrosWereLeftOut() = runBlocking {
        SheetsEngine.open("f05-macro.xlsm", fixture("f05-macro.xlsm")).use { engine ->
            val opened = engine.openWarnings
            assertEquals(listOf("macros (VBA project) were kept but not executed"), opened)
            val xlsx = engine.save("xlsx")
            assertEquals(opened + "This workbook's macros were left out. Save as .xlsm to keep them.", xlsx.warnings)
            assertTrue(xlsx.bytes.copyOfRange(0, 2).contentEquals(byteArrayOf(0x50, 0x4B)))
            assertEquals(opened, engine.save("xlsm").warnings)
            assertTrue(engine.save("pdf").bytes.copyOfRange(0, 4).contentEquals("%PDF".toByteArray()))
            // The typed form (src/shared/sheets/warnings.md): kept on open, dropped by an .xlsx save.
            assertEquals(listOf("macros_kept"), engine.openSheetWarnings.map { it.code })
            assertEquals(SheetWarning.Effect.KEPT, engine.openSheetWarnings.first().effect)
            assertEquals(listOf("macros_kept", "macros_left_out"), xlsx.sheetWarnings.map { it.code })
            assertEquals(listOf("Macros"), xlsx.sheetWarnings.dropped.map { it.summary })
        }
    }

    /** A CSV save of a sheet with a formula says its formulas became values (`changed`); the R2 strings
     *  leave that note out, as the R2 editor explains it itself. */
    @Test
    fun aCsvSaveSaysFormulasBecameValues() = runBlocking {
        SheetsEngine.open("f02-formulas.xlsx", fixture("f02-formulas.xlsx")).use { engine ->
            val csv = engine.save("csv")
            assertEquals(
                listOf(
                    SheetWarning(
                        "csv_formulas_as_values", "Formulas on the sheet 'Formulas' were saved as their values.",
                        SheetWarning.Effect.CHANGED, "Formulas", "Formulas (saved as their values)",
                    ),
                ),
                csv.sheetWarnings,
            )
            assertEquals(emptyList<String>(), csv.warnings)
            assertEquals(emptyList<SheetWarning>(), engine.save("xlsx").sheetWarnings)
        }
    }

    /** A rename to a name Excel refuses is `invalid`, and nothing changes (spec ruling 23). */
    @Test
    fun aSheetNameExcelRefusesIsInvalid() = runBlocking {
        SheetsEngine.create().use { engine ->
            try {
                engine.run("""{"id":"sheet.rename","params":{"sheet":0,"name":"History"}}""", 1)
                fail("History was accepted")
            } catch (e: SheetsEngine.BridgeException) {
                assertEquals(SheetsEngine.INVALID, e.status)
                assertEquals("invalid", e.code)
                assertEquals("reserved", e.reason)
            }
            assertEquals(listOf("Sheet1"), engine.sheets().sheets.map { it.name })
        }
    }

    @Test
    fun everyAppLanguageFormatsWithTheDevicesConventions() = runBlocking {
        assertEquals(17, SheetsLocale.appLanguages.size)
        for (language in SheetsLocale.appLanguages) {
            val locale = JSONObject(SheetsLocale.json(Locale.forLanguageTag(language)))
            val d = locale.getString("decimalSeparator")
            val g = locale.getString("groupingSeparator")
            suspend fun shown(value: Double, code: String): String =
                SheetsEngine.format(JSONObject().put("value", value).put("code", code).put("locale", locale).toString()).json().getString("text")
            assertEquals(language, "1${g}234${g}567${d}89", shown(1234567.891, "#,##0.00"))
            assertEquals(language, locale.getJSONArray("monthNames").getString(2), shown(45000.0, "mmmm"))
        }
    }

    @Test
    fun viewportsParseIntoTypedCellsStylesAndSizes(): Unit = runBlocking {
        val view = SheetsEngine.open("f09-styles.xlsx", fixture("f09-styles.xlsx")).use {
            it.viewport(SheetViewport.Request(sheet = 0, row = 0, col = 0, rows = 6, cols = 10))
        }
        fun cell(a1: String): SheetViewport.Cell {
            val at = SheetRange.fromA1(a1)!!
            return view.cells.first { it.row == at.row && it.col == at.col }
        }
        val arial = view.styleOf(cell("A1"))!!.font!!
        assertEquals("Arial", arial.family)
        assertEquals(14.0, arial.size!!, 0.0)
        assertTrue(arial.bold && arial.italic && !arial.strike)
        assertEquals(SheetColor(0x1F4E79), arial.color)
        assertEquals(SheetStyle.Underline.DOUBLE, view.styleOf(cell("C1"))?.font?.underline)
        assertNull("automatic colour: the default style", view.styleOf(cell("E1")))
        assertEquals(SheetViewport.Kind.EMPTY, cell("A2").kind)
        assertEquals(SheetColor(0xFFFF00), view.styleOf(cell("A2"))?.fill)
        val borders = view.styleOf(cell("B3"))!!.borders!!
        assertEquals(SheetStyle.Border(SheetStyle.BorderStyle.MEDIUM, SheetColor(0xFF0000)), borders.left)
        assertEquals(SheetStyle.Border(SheetStyle.BorderStyle.DOTTED, null), borders.bottom)
        assertEquals(SheetStyle.BorderStyle.SLANT_DASH_DOT, view.styleOf(cell("J3"))?.borders?.bottom?.style)
        val wrapped = view.styleOf(cell("B4"))!!.align!!
        assertEquals(SheetStyle.Horizontal.RIGHT to SheetStyle.Vertical.TOP, wrapped.horizontal to wrapped.vertical)
        assertTrue(wrapped.wrap)
        assertEquals(-30, view.styleOf(cell("E4"))?.align?.rotation)
        assertEquals(true, view.styleOf(cell("F4"))?.align?.stacked)
        assertEquals(SheetStyle.Horizontal.CENTER, view.styleOf(cell("C5"))?.align?.horizontal)
        assertEquals("Red", cell("H4").color)
        assertEquals(SheetViewport.Kind.NUMBER, cell("A5").kind)
        // No row is sized in the file: rows 1 and 4 are as tall as their content (Arial 14 bold, and
        // the stacked "Stacked").
        assertEquals(listOf(SheetSizeRun(0, 1, 17.25, false), SheetSizeRun(3, 1, 105.0, false)), view.rowHeights)
        assertNull(view.frozen)
    }

    @Test
    fun layoutsAndSheetListsParse(): Unit = runBlocking {
        SheetsEngine.open("f10-sizes.xlsx", fixture("f10-sizes.xlsx")).use { engine ->
            val layout = engine.layout()
            assertEquals("Sizes", layout.name)
            assertEquals(
                listOf(SheetSizeRun(0, 2, 30.0), SheetSizeRun(2, 1, 15.0, true), SheetSizeRun(4, 1, 7.5),
                    SheetSizeRun(5, 3, 15.0, true), SheetSizeRun(9, 1, 409.5)),
                layout.rowHeights,
            )
            assertEquals(SheetSizeRun(0, 1, 108.75), layout.colWidths.first())
            assertEquals(5, layout.colWidths.size)
            assertEquals(SheetRange(0, 0, 4, 6), layout.used)
            assertEquals(SheetFrozen(3, 2), layout.frozen)
            assertEquals(listOf(15.0, 48.0), listOf(layout.defaultRowHeight, layout.defaultColWidth))
            assertEquals("Calibri" to 11.0, layout.fontFamily to layout.fontSize)
            assertTrue(layout.rightToLeft && !layout.showGridlines && !layout.truncated)
            assertEquals(125, layout.zoom)
            val part = engine.viewport(SheetViewport.Request(row = 1, col = 2, rows = 5, cols = 4))
            assertEquals(SheetSizeRun(2, 1, 30.0), part.colWidths.first())
            val list = engine.sheets()
            assertEquals(listOf("Sizes", "Archive", "Vault"), list.sheets.map { it.name })
            assertEquals(
                listOf(SheetInfo.Visibility.VISIBLE, SheetInfo.Visibility.HIDDEN, SheetInfo.Visibility.VERY_HIDDEN),
                list.sheets.map { it.visibility },
            )
            assertEquals(listOf(SheetColor(0x2F5597), SheetColor(0x00B050), SheetColor(0xFF0000)), list.sheets.map { it.tabColor })
            assertEquals(0, list.active)
            assertEquals("invalid", failure { engine.layout(9) }.code)
            assertEquals("Sizes", engine.layout(null).name)
        }
        SheetsEngine.open("f11-row-heights.xlsx", fixture("f11-row-heights.xlsx")).use { engine ->
            val layout = engine.layout(0)
            assertEquals(65_536, layout.rowHeights.size)
            assertTrue(layout.truncated)
        }
        SheetsEngine.open("f04-layout.xlsx", fixture("f04-layout.xlsx")).use { engine ->
            assertEquals(listOf(SheetRange(0, 0, 1, 3)), engine.viewport(SheetViewport.Request(row = 0, col = 0, rows = 3, cols = 3)).merges)
        }
        assertEquals(SheetRange(9, 26, 1, 1), SheetRange.fromA1("AA10"))
        assertNull(SheetRange.fromA1("B2:A1"))
    }

    /** The worst case for one viewport: 10,000 cells, every one with a value and a style. Logs the
     *  time of the call and of the call plus parsing (both on the core thread). */
    @Test
    fun aTenThousandCellStyledViewportTiming(): Unit = runBlocking {
        SheetsEngine.create().use { engine ->
            val values = JSONArray()
            for (r in 0 until 100) {
                val row = JSONArray()
                for (c in 0 until 100) if ((r + c) % 2 == 0) row.put(r * 100 + c) else row.put("R${r}C$c")
                values.put(row)
            }
            fun command(id: String, params: JSONObject) = JSONObject().put("id", id).put("params", params)
            val commands = JSONArray()
                .put(command("range.setValues", JSONObject().put("range", "A1").put("values", values)))
                .put(command("home.borders", JSONObject().put("range", "A1:CV100").put("preset", "all").put("style", "thin").put("color", "#808080")))
                .put(command("home.fillColor", JSONObject().put("range", "A1:CV50").put("color", JSONObject().put("theme", 4).put("tint", 0.6))))
                .put(command("home.bold", JSONObject().put("range", "A1:CV1").put("on", true)))
                .put(command("home.fontColor", JSONObject().put("range", "A51:CV100").put("color", "#C00000")))
                .put(command("home.wrapText", JSONObject().put("range", "A1:A100").put("on", true)))
                .put(command("home.numberFormat", JSONObject().put("range", "A1:CV100").put("code", "#,##0.00;[Red]-#,##0.00")))
            engine.edit(commands.toString(), 1)
            val request = SheetViewport.Request(row = 0, col = 0, rows = 100, cols = 100)
            val calls = mutableListOf<Long>()
            val parsed = mutableListOf<Long>()
            repeat(5) {
                var start = System.nanoTime()
                engine.viewport(request.json())
                calls += (System.nanoTime() - start) / 1_000_000
                start = System.nanoTime()
                val view = engine.viewport(request)
                parsed += (System.nanoTime() - start) / 1_000_000
                assertEquals(10_000, view.cells.size)
                assertTrue(view.cells.all { it.style != null })
            }
            Log.i("SENKO-TIMING", "android viewport 10000 styled cells: call ms $calls, call+parse ms $parsed")
        }
    }

    /** `agent` (SS_AGENT, src/shared/sheets/agent.md): reads in the session locale with no revision
     *  check, the allowlist, a prepared edit's results and the summary of it. */
    @Test
    fun agentQueriesReadCheckAndSummarize() = runBlocking {
        SheetsEngine.create().use { engine ->
            engine.edit("""[{"id":"cell.set","params":{"cell":"A1","input":"1234.5"}}]""", 1)
            engine.setLocale("""{"decimalSeparator":",","groupingSeparator":"."}""")
            val read = engine.agent("""{"op":"read"}""")
            assertEquals(2L, read.revision)
            assertEquals("| | A |\n|---|---|\n| 1 | 1234,5 |\n", read.json().getString("markdown"))
            val checked = engine.agent("""{"op":"check_edit","commands":[{"id":"file.open"}]}""").json()
            assertFalse(checked.getBoolean("allowed"))
            assertEquals("blocked", checked.getString("code"))
            engine.prepareEdit("""[{"id":"cell.set","params":{"cell":"B2","input":"x"}}]""", 2)
            val committed = engine.commitEdit(2).json()
            assertEquals(3, committed.getInt("revision"))
            assertEquals("B2", committed.getJSONArray("results").getJSONObject(0).getString("cell"))
            val summary = engine.agent("""{"op":"summarize","before":2}""").json()
            assertEquals("'Sheet1': B2 (1 cell).", summary.getString("summary"))
            assertEquals("stale", failure { engine.agent("""{"op":"summarize","before":9}""") }.code)
            assertEquals("invalid", failure { engine.agent("""{"op":"draw"}""") }.code)
        }
    }

    @Test
    fun aChartIsListedAndRendersAsADisplayList() = runBlocking {
        SheetsEngine.create().use { engine ->
            engine.edit("""[{"id":"range.setValues","params":{"range":"A1","values":[["Item","Qty"],["Tea",3],["Rice",5]]}},{"id":"insert.chart","params":{"range":"A1:B3","type":"pie","at":"D2"}}]""", 1)
            val charts = engine.layoutJson().json().getJSONArray("charts")
            assertEquals(1, charts.length())
            assertEquals("pie", charts.getJSONObject(0).getString("kind"))
            val id = charts.getJSONObject(0).getInt("id")
            val drawn = engine.chartRender("""{"chart":$id,"width":300,"height":200,"appearance":"dark"}""")
            assertEquals("rendering reads only", 2L, drawn.revision)
            val items = drawn.json().getJSONArray("items")
            assertEquals("clip", items.getJSONObject(0).getString("type"))
            assertEquals(2, (0 until items.length()).count { items.getJSONObject(it).getString("type") == "path" })
            assertEquals("invalid", failure { engine.chartRender("""{"chart":99,"width":300,"height":200}""") }.code)
        }
    }

    @Test
    fun theSessionLocaleChangesTheViewport() = runBlocking {
        SheetsEngine.create().use { engine ->
            engine.edit("""[{"id":"cell.set","params":{"cell":"A1","input":"1234.5"}},{"id":"home.numberFormat","params":{"range":"A1","code":"#,##0.00"}}]""", 1)
            engine.setLocale("""{"decimalSeparator":",","groupingSeparator":"."}""")
            val view = engine.viewport("""{"row":0,"col":0,"rows":1,"cols":1}""").json()
            assertEquals("1.234,50", view.getJSONArray("cells").getJSONObject(0).getString("text"))
        }
    }
}
