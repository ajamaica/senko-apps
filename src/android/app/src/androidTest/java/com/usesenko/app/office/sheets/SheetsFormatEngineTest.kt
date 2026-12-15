package com.usesenko.app.office.sheets

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.sheets.core.SheetLayout
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetStyle
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.sheets.core.SheetsLocale
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.Locale

/**
 * R3 Part 2 against the real engine: the Sheets model over the Kotlin wrapper (EngineSession), sending every format,
 * merge, size and number-format command Part 2 sends, with the saved file read back by a fresh engine after each.
 * It also reads GridCraft's own `cell.get` style into the controls' state (SheetCellFormat), and the Number tab's
 * examples through the real `SS_FORMAT`. Runs on emulator-5584 only.
 */
@RunWith(AndroidJUnit4::class)
class SheetsFormatEngineTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val folder = File(instrumentation.targetContext.cacheDir, "sheets-format-${System.nanoTime()}").apply { mkdirs() }
    private val store = DocumentStore(folder)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var model: SheetsModel

    @After fun tearDown() {
        if (::model.isInitialized) {
            onMain { model.close() }
            runBlocking { SheetsSaves.await(model.file) }
        }
        scope.cancel()
        folder.deleteRecursively()
    }

    private fun <T> onMain(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    private fun <T> await(block: suspend () -> T): T {
        val done = CompletableDeferred<T>()
        onMain { scope.launch { runCatching { block() }.fold(done::complete, done::completeExceptionally) } }
        return runBlocking { withTimeout(30_000) { done.await() } }
    }

    private fun settle(allowAlert: Boolean = false) {
        repeat(3) {
            await { model.flush() }
            instrumentation.waitForIdleSync()
            Thread.sleep(150)
        }
        if (!allowAlert) assertNull("no engine failure: ${onMain { model.alert }}", onMain { model.alert })
    }

    private fun act(block: SheetsModel.() -> Unit) {
        onMain { model.block() }
        settle()
    }

    /** A US-English session (the stored texts below are en-US), or [locale]'s currency. */
    private fun open(file: File, locale: Locale = Locale.US) {
        model = onMain { SheetsModel(file, store, scope, scope, localeJson = { SheetsLocale.json(Locale.US) }, locale = { locale }) }
        await { model.load() }
        settle()
        assertEquals(SheetsModel.Phase.Ready, onMain { model.phase })
    }

    private fun blank(): File {
        val bytes = runBlocking { SheetsEngine.create().use { it.save("xlsx").bytes } }
        return store.create("Formats", bytes, "xlsx")
    }

    private fun type(row: Int, col: Int, text: String) = act {
        select(row, col)
        beginEdit(text)
        commit(SheetsModel.Move.NONE)
    }

    private fun select(sel: SheetSelection) = act { drag(sel); settle() }

    /** The saved file as a fresh engine shows it: a viewport of the top-left of [sheet]. */
    private fun storedViewport(sheet: Int = 0): SheetViewport = runBlocking {
        SheetsEngine.open(model.file.name, model.file.readBytes()).use { it.viewport(SheetViewport.Request(sheet, 0, 0, 30, 20)) }
    }

    private fun storedLayout(): SheetLayout = runBlocking {
        SheetsEngine.open(model.file.name, model.file.readBytes()).use { it.layout(0) }
    }

    private fun storedStyle(a1: String): SheetStyle? {
        val r = SheetRange.fromA1(a1)!!
        val v = storedViewport()
        return v.cells.firstOrNull { it.row == r.row && it.col == r.col }?.let(v::styleOf)
    }

    private fun storedText(a1: String): String? {
        val r = SheetRange.fromA1(a1)!!
        return storedViewport().cells.firstOrNull { it.row == r.row && it.col == r.col }?.text
    }

    private fun format(): SheetCellFormat = onMain { model.format }

    @Test fun fontFillBordersAndAlignmentStyleTheSelection() {
        open(blank())
        type(1, 1, "12.5"); type(1, 2, "tea")
        select(SheetSelection.between(1, 1, 1, 2))
        assertFalse(format().bold)

        act { toggle(SheetFormats.Toggle.BOLD) }
        assertEquals(true, storedStyle("B2")?.font?.bold)
        assertEquals(true, storedStyle("C2")?.font?.bold)
        assertTrue("GridCraft's own style reads back as bold", format().bold)
        act { toggle(SheetFormats.Toggle.BOLD) }
        assertFalse(storedStyle("B2")?.font?.bold == true)
        assertFalse(format().bold)

        act { toggle(SheetFormats.Toggle.ITALIC); toggle(SheetFormats.Toggle.UNDERLINE); toggle(SheetFormats.Toggle.STRIKE) }
        storedStyle("C2")!!.font!!.let {
            assertTrue(it.italic)
            assertEquals(SheetStyle.Underline.SINGLE, it.underline)
            assertTrue(it.strike)
        }
        assertTrue(format().italic && format().underline && format().strike)

        act { setFont("Georgia"); setFontSize(14.0); setFontColor("C00000"); setFill("FFFF00") }
        storedStyle("B2")!!.let {
            assertEquals("Georgia", it.font?.family)
            assertEquals(14.0, it.font?.size!!, 0.0)
            assertEquals(0xC00000, it.font.color?.rgb)
            assertEquals(0xFFFF00, it.fill?.rgb)
        }
        assertEquals("Georgia", format().font)
        assertEquals(14.0, format().size!!, 0.0)
        assertEquals("the viewport's resolved colours", "C00000", format().color)
        assertEquals("FFFF00", format().fill)
        act { setFontColor(null); setFill(null) }
        assertNull(storedStyle("B2")?.fill)
        assertNull(format().fill)

        act { setBorders(SheetFormats.Border.OUTSIDE) }
        storedStyle("B2")!!.borders!!.let {
            assertNotNull("outside: the left of the first cell", it.left)
            assertNotNull(it.top)
            assertNull("not between the two cells", it.right)
        }
        assertNotNull(storedStyle("C2")?.borders?.right)
        act { setBorders(SheetFormats.Border.NONE) }
        assertNull(storedStyle("B2")?.borders?.left)

        act { align(SheetFormats.Align.CENTER); align(SheetFormats.Align.TOP); toggle(SheetFormats.Toggle.WRAP) }
        storedStyle("C2")!!.align!!.let {
            assertEquals(SheetStyle.Horizontal.CENTER, it.horizontal)
            assertEquals(SheetStyle.Vertical.TOP, it.vertical)
            assertTrue(it.wrap)
        }
        assertEquals(SheetCellFormat.Horizontal.CENTER, format().horizontal)
        assertEquals(SheetCellFormat.Vertical.TOP, format().vertical)
        assertTrue(format().wrap)
        act { align(SheetFormats.Align.RIGHT); align(SheetFormats.Align.BOTTOM) }
        assertEquals(SheetCellFormat.Horizontal.RIGHT, format().horizontal)
        assertEquals(SheetCellFormat.Vertical.BOTTOM, format().vertical)

        // Each format was one undo step.
        act { undo() }
        assertEquals(SheetCellFormat.Vertical.TOP, format().vertical)

        act { clearFormats() }
        assertNull(storedStyle("B2")?.font?.family)
        assertEquals("values stay", "tea", storedText("C2"))
        act { clearAll() }
        assertNull(storedText("C2"))
    }

    /** Whole columns are line formats: a cell typed in the column later is bold too. */
    @Test fun aBoldColumnBoldsWhatIsTypedLater() {
        open(blank())
        act { selectColumns(2, 2); toggle(SheetFormats.Toggle.BOLD) }
        type(6, 2, "later")
        assertEquals(true, storedStyle("C7")?.font?.bold)
        assertTrue(format().bold)
    }

    /**
     * Review: Select All, then Bold, sends `A1:XFD1048576`. GridCraft keeps a whole-sheet format as column formats,
     * so the cells and any cell typed later anywhere are bold. Timed (the command and the save together) and the
     * saved file's size before and after, logged for the report.
     */
    @Test fun boldOnSelectAll() {
        open(blank())
        for (r in 0 until 5) for (c in 0 until 3) type(r, c, "${r * 3 + c}")
        await { model.flush() }
        val before = model.file.length()
        onMain { model.selectAll() }
        settle()
        val start = System.nanoTime()
        onMain { model.toggle(SheetFormats.Toggle.BOLD) }
        await { model.flush() }
        val ms = (System.nanoTime() - start) / 1_000_000
        settle()
        val after = model.file.length()
        android.util.Log.i("SheetsFormatEngineTest", "select-all bold: ${ms} ms (command and save); file $before -> $after bytes")
        assertEquals(true, storedStyle("A1")?.font?.bold)
        assertEquals(true, storedStyle("C5")?.font?.bold)
        // A cell typed later, far from the data, is bold too (a column format).
        type(19, 12, "later")
        assertEquals(true, storedStyle("M20")?.font?.bold)
        assertTrue("about a second at most: $ms ms", ms < 1_500)
        assertTrue("no bloat: $before -> $after bytes", after < before + 4_096)
    }

    @Test fun mergeAsksBeforeDroppingValuesAndUnmerges() {
        open(blank())
        type(0, 0, "keep"); type(1, 0, "drop")
        select(SheetSelection.between(0, 0, 1, 1))
        act { merge() }
        assertTrue("asks first", onMain { model.merging })
        act { cancelMerge() }
        assertTrue("Cancel merges nothing", storedViewport().merges.isEmpty())
        act { merge() }
        act { confirmMerge() }
        assertEquals(listOf(SheetRange(0, 0, 2, 2)), storedViewport().merges)
        assertEquals("keep", storedText("A1"))
        assertNull("GridCraft kept only the upper-left value", storedText("A2"))
        assertTrue(format().merged)
        act { unmerge() }
        assertTrue(storedViewport().merges.isEmpty())
        // Only the upper-left value: no question.
        select(SheetSelection.between(4, 0, 5, 2))
        act { merge() }
        assertFalse(onMain { model.merging })
        assertEquals(listOf(SheetRange(4, 0, 2, 3)), storedViewport().merges)
    }

    @Test fun numberFormatsShowAsTheTableSays() {
        open(blank())
        type(1, 1, "1234.5")
        act { select(1, 1) }
        fun show(category: SheetNumberFormats.Category, custom: String? = null, shows: SheetNumberFormats.Category = category): String? {
            act { setNumberFormat(category, custom) }
            assertEquals(shows, SheetNumberFormats.category(format().numberCode, onMain { model.money }))
            return storedText("B2")
        }
        assertEquals("1234.50", show(SheetNumberFormats.Category.NUMBER))
        assertEquals("$1,234.50", show(SheetNumberFormats.Category.CURRENCY))
        assertTrue(show(SheetNumberFormats.Category.ACCOUNTING)!!.trim().let { it.startsWith("$") && it.endsWith("1,234.50") })
        assertEquals("123450.00%", show(SheetNumberFormats.Category.PERCENT))
        assertEquals("5/18/1903", show(SheetNumberFormats.Category.DATE))
        assertEquals("12:00:00 PM", show(SheetNumberFormats.Category.TIME))
        // A Custom code shaped like Number shows as Number (review M4: filed by its first section, as Excel does).
        assertEquals("1,234.500", show(SheetNumberFormats.Category.CUSTOM, "#,##0.000;[Red]-#,##0.000", shows = SheetNumberFormats.Category.NUMBER))
        assertEquals("1.2E+03", show(SheetNumberFormats.Category.CUSTOM, "0.0E+00"))
        // GridCraft takes any code as typed (an unclosed quote too): nothing is refused, so nothing shows under the
        // field; a refusal's path is covered by the JVM test (SheetsFormatModelTest.numberFormatsFollowTheLocale).
        onMain { model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, "\"unclosed") }
        settle()
        assertNull(onMain { model.customError })
        assertEquals("\"unclosed", format().numberCode)
        assertEquals("1234.5", show(SheetNumberFormats.Category.GENERAL))
        // Text: what is typed afterwards stays text.
        act { setNumberFormat(SheetNumberFormats.Category.TEXT) }
        type(1, 1, "007")
        assertEquals("007", storedText("B2"))

        // The Number tab's examples, from the real SS_FORMAT, in the session's locale.
        type(2, 1, "0.25")
        act { select(2, 1) }
        act { loadExamples() }
        val examples = onMain { model.numberExamples }
        assertEquals("0.25", examples[SheetNumberFormats.Category.GENERAL])
        assertEquals("25.00%", examples[SheetNumberFormats.Category.PERCENT])
        assertEquals("$0.25", examples[SheetNumberFormats.Category.CURRENCY])
        assertEquals("0.25", examples[SheetNumberFormats.Category.TEXT])
    }

    /** A non-dollar locale: Currency and Accounting send their own codes, which GridCraft keeps and shows. */
    @Test fun euroCurrencyAndAccounting() {
        open(blank(), Locale.GERMANY)
        type(0, 0, "1234.5")
        act { select(0, 0); setNumberFormat(SheetNumberFormats.Category.CURRENCY) }
        assertEquals("#,##0.00 \"€\"", format().numberCode)
        assertEquals("1,234.50 €", storedText("A1"))
        act { setNumberFormat(SheetNumberFormats.Category.ACCOUNTING) }
        assertEquals(SheetNumberFormats.accountingCode(SheetNumberFormats.money(Locale.GERMANY)), format().numberCode)
        assertTrue(storedText("A1")!!.trim().let { it.startsWith("1,234.50") && it.endsWith("€") })
    }

    /** Sizes go out as points × 4/3 and read back in points; auto-fit clears a custom height. */
    @Test fun rowHeightsAndColumnWidthsInPoints() {
        open(blank())
        type(2, 1, "a fairly long piece of text")
        act { select(2, 1); setRowHeight(30.0); setColumnWidth(75.0) }
        assertEquals(30.0, storedLayout().rowHeights.first { 2 in it.start until it.start + it.count }.size, 0.01)
        assertEquals(75.0, storedLayout().colWidths.first { 1 in it.start until it.start + it.count }.size, 0.01)
        assertEquals(30.0, onMain { model.rowHeightPoints }, 0.01)
        assertEquals(75.0, onMain { model.columnWidthPoints }, 0.01)
        act { autofitRows() }
        assertTrue("the custom height is gone", onMain { model.rowHeightPoints } < 30.0)
        act { autofitColumns() }
        assertTrue("wider than 75 pt for the long text", onMain { model.columnWidthPoints } > 75.0)
        // A dragged border.
        act { resizeColumn(3, 40.0) }
        // GridCraft keeps widths on its own grid (whole pixels of the Normal font), within half a point.
        assertEquals(40.0, storedLayout().colWidths.first { 3 in it.start until it.start + it.count }.size, 0.5)
    }

    /** iOS parity: Filter from one cell filters the data region around it (Excel's rule), through selection.set. */
    @Test fun aOneCellFilterFiltersItsRegion() {
        open(blank())
        type(0, 0, "Name"); type(0, 1, "Price"); type(1, 0, "tea"); type(1, 1, "3"); type(2, 0, "rice"); type(2, 1, "1")
        act { select(1, 1); perform(SheetAction.FILTER) }
        val filter = runBlocking {
            SheetsEngine.open(model.file.name, model.file.readBytes()).use { engine ->
                val revision = engine.inspect().json().getLong("revision")
                engine.run("""{"id":"document.inspect","params":{}}""", revision).json().getJSONObject("result")
                    .getJSONArray("sheets").getJSONObject(0).optString("autofilter")
            }
        }
        assertEquals("the region, not the cell", "A1:B3", filter)
    }

    /** R3c re-review: a whole-column sort starts at the first used row, so GridCraft finds the header there. */
    @Test fun aWholeColumnSortKeepsItsHeader() {
        open(blank())
        // A text header over numbers (Excel's rule: a header differs from the data below it).
        type(2, 2, "Price"); type(3, 2, "3"); type(4, 2, "1"); type(5, 2, "2")
        act { selectColumns(2, 2); perform(SheetAction.SORT_ASCENDING) }
        assertEquals(listOf("Price", "1", "2", "3"), (2..5).map { storedText("C${it + 1}") })
    }
}
