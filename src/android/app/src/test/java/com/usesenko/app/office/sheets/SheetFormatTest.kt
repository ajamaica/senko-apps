package com.usesenko.app.office.sheets

import com.usesenko.app.office.core.OfficeShortcuts
import com.usesenko.app.office.core.OfficeShortcuts.Modifier
import com.usesenko.app.office.core.OfficeShortcuts.SheetCommand
import com.usesenko.app.office.sheets.core.SheetColor
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetSizeRun
import com.usesenko.app.office.sheets.core.SheetStyle
import com.usesenko.app.office.sheets.core.SheetViewport
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Locale

/** R3 Part 2's model logic without Android: format state, format commands, number formats, merge, the ribbon, shortcuts. */
class SheetFormatTest {
    private val serdeStyle = """
        {"cell":"B2","style":{"font":{"name":"Arial","size":14.0,"bold":true,"italic":false,"underline":"Single","strike":true,
         "color":{"Rgb":12582912},"vert":"Baseline"},"fill":{"pattern":"Solid","fg":{"Rgb":16776960},"bg":"Auto"},
         "align":{"h":"Center","v":"Top","wrap":true,"shrink":false,"indent":0,"rotation":0},"num_fmt":"0.00%",
         "protection":{"locked":true,"hidden":false}},"merge":"B2:C3"}
    """.trimIndent()

    /** `cell.get`'s style as GridCraft's serde writes it, read into the controls' state. */
    @Test fun theActiveCellsFormatComesFromGridCraftsStyle() {
        val f = SheetCellFormat.of(JSONObject(serdeStyle), null, null)
        assertTrue(f.bold)
        assertFalse(f.italic)
        assertTrue(f.underline)
        assertTrue(f.strike)
        assertEquals("Arial", f.font)
        assertEquals(14.0, f.size!!, 0.0)
        assertEquals(SheetCellFormat.Horizontal.CENTER, f.horizontal)
        assertEquals(SheetCellFormat.Vertical.TOP, f.vertical)
        assertTrue(f.wrap)
        assertEquals("0.00%", f.numberCode)
        assertTrue(f.merged)
        // The workbook's default font reads as null when asked to.
        assertNull(SheetCellFormat.of(JSONObject(serdeStyle), "Arial", 14.0).font)
        // No style: the defaults.
        assertEquals(SheetCellFormat.DEFAULT, SheetCellFormat.of(JSONObject("""{"cell":"A1","merge":null}"""), null, null))
        assertEquals(SheetCellFormat.DEFAULT, SheetCellFormat.of(null, null, null))
        // The colours come from the viewport's resolved style.
        val style = SheetStyle(SheetStyle.Font(null, null, false, false, null, false, SheetColor(0xC00000)), SheetColor(0xFFFF00), null, null)
        val coloured = f.withColors(style)
        assertEquals("C00000", coloured.color)
        assertEquals("FFFF00", coloured.fill)
        assertNull(f.withColors(null).color)
    }

    @Test fun formatCommandsUseTheTablesParams() {
        val bold = SheetCellFormat.DEFAULT.copy(bold = true)
        SheetFormats.toggle(SheetFormats.Toggle.BOLD, "A1:B2", bold).let {
            assertEquals("home.bold", it.id)
            assertEquals("A1:B2", it.params.getString("range"))
            assertFalse("the opposite of the active cell", it.params.getBoolean("on"))
        }
        assertTrue(SheetFormats.toggle(SheetFormats.Toggle.ITALIC, "A1", bold).params.getBoolean("on"))
        assertEquals("home.strikethrough", SheetFormats.toggle(SheetFormats.Toggle.STRIKE, "A1", bold).id)
        assertEquals("home.wrapText", SheetFormats.toggle(SheetFormats.Toggle.WRAP, "A1", bold).id)
        assertEquals("#C00000", SheetFormats.fontColor("A1", "C00000").params.getString("color"))
        assertEquals("auto", SheetFormats.fontColor("A1", null).params.getString("color"))
        assertEquals("none", SheetFormats.fillColor("A1", null).params.getString("color"))
        assertEquals("#FFFF00", SheetFormats.fillColor("A1", "FFFF00").params.getString("color"))
        assertEquals(listOf("all", "outside", "none", "bottom", "top", "left", "right"), SheetFormats.Border.entries.map { it.preset })
        assertEquals("outside", SheetFormats.borders("A1:C3", SheetFormats.Border.OUTSIDE).params.getString("preset"))
        assertEquals(
            listOf("home.alignLeft", "home.alignCenter", "home.alignRight", "home.alignTop", "home.alignMiddle", "home.alignBottom"),
            SheetFormats.Align.entries.map { it.command },
        )
        assertEquals("Arial", SheetFormats.fontName("A1", "Arial").params.getString("name"))
        assertEquals(14.0, SheetFormats.fontSize("A1", 14.0).params.getDouble("size"), 0.0)
        assertEquals("home.mergeCells", SheetFormats.merge("A1:B2").id)
        assertEquals("home.unmergeCells", SheetFormats.unmerge("A1:B2").id)
    }

    /** The UI shows points; GridCraft takes 1/96 inch: points × 4/3 (editing-commands.md, Sizes). */
    @Test fun sizesAreSentAsPointsTimesFourThirds() {
        assertEquals(24.0, SheetFormats.modelUnits(18.0), 0.0)
        assertEquals(40.0, SheetFormats.modelUnits(30.0), 0.0)
        assertEquals(100.0, SheetFormats.modelUnits(75.0), 0.0)
        assertEquals(21.0, SheetFormats.modelUnits(15.75), 0.0)
        assertEquals(13.33, SheetFormats.modelUnits(10.0), 0.0)
        SheetFormats.rowHeight("2:3", 18.0).params.let {
            assertEquals("2:3", it.getString("rows"))
            assertEquals(24.0, it.getDouble("height"), 0.0)
        }
        SheetFormats.columnWidth("B:D", 75.0).params.let {
            assertEquals("B:D", it.getString("cols"))
            assertEquals(100.0, it.getDouble("width"), 0.0)
        }
        assertEquals("home.autofitRowHeight", SheetFormats.autofitRows("2:3").id)
        assertEquals("B:D", SheetFormats.autofitColumns("B:D").params.getString("cols"))
        assertEquals(18.5, SheetFormats.parsePoints(" 18,5 ", SheetFormats.ROW_POINTS)!!, 0.0)
        assertNull(SheetFormats.parsePoints("500", SheetFormats.ROW_POINTS))
        assertNull(SheetFormats.parsePoints("-1", SheetFormats.COLUMN_POINTS))
        assertNull(SheetFormats.parsePoints("wide", SheetFormats.COLUMN_POINTS))
    }

    /** Currency: the device locale's symbol and its place. Accounting: always an explicit code (GridCraft ignores `symbol`). */
    @Test fun currencyAndAccountingCodesPerLocale() {
        val us = SheetNumberFormats.money(Locale.US)
        assertEquals(SheetNumberFormats.Money("$", prefix = true, space = false, decimals = 2), us)
        assertEquals("\"$\"#,##0.00", SheetNumberFormats.currencyCode(us))
        assertEquals("_(\"$\"* #,##0.00_);_(\"$\"* (#,##0.00);_(\"$\"* \"-\"??_);_(@_)", SheetNumberFormats.accountingCode(us))

        val de = SheetNumberFormats.money(Locale.GERMANY)
        assertEquals("€", de.symbol)
        assertFalse("after the number", de.prefix)
        assertTrue(de.space)
        assertEquals(2, de.decimals)
        assertEquals("#,##0.00 \"€\"", SheetNumberFormats.currencyCode(de))
        assertEquals("_-* #,##0.00 \"€\"_-;-* #,##0.00 \"€\"_-;_-* \"-\"?? \"€\"_-;_-@_-", SheetNumberFormats.accountingCode(de))

        val fr = SheetNumberFormats.money(Locale.FRANCE)
        assertFalse(fr.prefix)
        assertEquals("#,##0.00 \"€\"", SheetNumberFormats.currencyCode(fr))

        val jp = SheetNumberFormats.money(Locale.JAPAN)
        assertTrue(jp.prefix)
        assertEquals("yen has no decimals", 0, jp.decimals)
        assertEquals("\"${jp.symbol}\"#,##0", SheetNumberFormats.currencyCode(jp))
        assertEquals("_(\"${jp.symbol}\"* #,##0_);_(\"${jp.symbol}\"* (#,##0);_(\"${jp.symbol}\"* \"-\"_);_(@_)", SheetNumberFormats.accountingCode(jp))

        val uk = SheetNumberFormats.money(Locale.UK)
        assertEquals("£", uk.symbol)
        assertEquals("\"£\"#,##0.00", SheetNumberFormats.currencyCode(uk))

        // A symbol after the number with no space, and one before with a space.
        assertEquals("#,##0.00\"kr\"", SheetNumberFormats.currencyCode(SheetNumberFormats.Money("kr", prefix = false, space = false, decimals = 2)))
        assertEquals("\"CHF\" #,##0.00", SheetNumberFormats.currencyCode(SheetNumberFormats.Money("CHF", prefix = true, space = true, decimals = 2)))
        // A language with no country has no currency of its own: dollars, as GridCraft's own Currency.
        assertEquals(SheetNumberFormats.US_DOLLAR, SheetNumberFormats.money(Locale.ENGLISH))
    }

    @Test fun eachCategorySendsItsFormat() {
        val de = SheetNumberFormats.Money("€", prefix = false, space = true, decimals = 2)
        fun p(c: SheetNumberFormats.Category, custom: String? = null) = SheetNumberFormats.params(c, "B2", de, custom)
        assertEquals("General", p(SheetNumberFormats.Category.GENERAL).getString("format"))
        assertEquals("Number", p(SheetNumberFormats.Category.NUMBER).getString("format"))
        assertEquals("#,##0.00 \"€\"", p(SheetNumberFormats.Category.CURRENCY).getString("code"))
        assertFalse(p(SheetNumberFormats.Category.CURRENCY).has("format"))
        assertEquals(SheetNumberFormats.accountingCode(de), p(SheetNumberFormats.Category.ACCOUNTING).getString("code"))
        assertEquals("Percentage", p(SheetNumberFormats.Category.PERCENT).getString("format"))
        assertEquals("Short Date", p(SheetNumberFormats.Category.DATE).getString("format"))
        assertEquals("Time", p(SheetNumberFormats.Category.TIME).getString("format"))
        assertEquals("Text", p(SheetNumberFormats.Category.TEXT).getString("format"))
        assertEquals("0.000;[Red]-0.000", p(SheetNumberFormats.Category.CUSTOM, "0.000;[Red]-0.000").getString("code"))
        assertEquals("B2", p(SheetNumberFormats.Category.TEXT).getString("range"))
    }

    @Test fun aCodeShowsAsItsCategory() {
        val us = SheetNumberFormats.US_DOLLAR
        fun c(code: String) = SheetNumberFormats.category(code, us)
        assertEquals(SheetNumberFormats.Category.GENERAL, c("General"))
        assertEquals(SheetNumberFormats.Category.NUMBER, c("0.00"))
        assertEquals(SheetNumberFormats.Category.NUMBER, c("#,##0"))
        assertEquals(SheetNumberFormats.Category.CURRENCY, c("\"$\"#,##0.00"))
        assertEquals(SheetNumberFormats.Category.CURRENCY, c("[\$€-407] #,##0.00"))
        assertEquals(SheetNumberFormats.Category.ACCOUNTING, c(SheetNumberFormats.accountingCode(us)))
        assertEquals(SheetNumberFormats.Category.ACCOUNTING, c("_-* #,##0.00 \"€\"_-;-* #,##0.00 \"€\"_-;_-* \"-\"?? \"€\"_-;_-@_-"))
        assertEquals(SheetNumberFormats.Category.PERCENT, c("0.00%"))
        assertEquals(SheetNumberFormats.Category.PERCENT, c("0%"))
        assertEquals(SheetNumberFormats.Category.DATE, c("m/d/yyyy"))
        assertEquals(SheetNumberFormats.Category.TIME, c("[$-F400]h:mm:ss AM/PM"))
        assertEquals(SheetNumberFormats.Category.TEXT, c("@"))
        assertEquals(SheetNumberFormats.Category.CUSTOM, c("0.0E+00"))
        // M4: several sections are filed by the first (the positive numbers), as Excel does.
        assertEquals(SheetNumberFormats.Category.NUMBER, c("#,##0.00;[Red]-#,##0.00"))
        assertEquals(SheetNumberFormats.Category.NUMBER, c("#,##0.00_);(#,##0.00)"))
        assertEquals(SheetNumberFormats.Category.NUMBER, c("#,##0.00_);[Red](#,##0.00)"))
        assertEquals(SheetNumberFormats.Category.NUMBER, c("0;-0;0"))
        assertEquals(SheetNumberFormats.Category.CURRENCY, c("\"$\"#,##0.00_);[Red](\"$\"#,##0.00)"))
        assertEquals(SheetNumberFormats.Category.CURRENCY, c("\"€\"#,##0.00;[Red]-\"€\"#,##0.00"))
        assertEquals(SheetNumberFormats.Category.CURRENCY, c("#,##0.00 \"€\";-#,##0.00 \"€\""))
        assertEquals(SheetNumberFormats.Category.CURRENCY, c("[\$€-407] #,##0.00;-[\$€-407] #,##0.00"))
        assertEquals(SheetNumberFormats.Category.PERCENT, c("0.00%;[Red]-0.00%"))
        assertEquals(SheetNumberFormats.Category.ACCOUNTING, c("_(* #,##0.00_);_(* (#,##0.00);_(* \"-\"??_);_(@_)"))
        assertEquals("a quoted ; is not a section break", SheetNumberFormats.Category.CURRENCY, c("\"a;b\"#,##0.00"))
        assertEquals(SheetNumberFormats.Category.DATE, c("d-mmm-yy;@"))
        // Each category's example is drawn with the code it sets.
        for (category in SheetNumberFormats.Category.entries.filter { it != SheetNumberFormats.Category.CUSTOM }) {
            assertEquals(category.name, category, c(SheetNumberFormats.exampleCode(category, us, "")))
        }
        assertEquals("0.0E+00", SheetNumberFormats.exampleCode(SheetNumberFormats.Category.CUSTOM, us, "0.0E+00"))
        // SS_FORMAT's request: a number, or text, with the session locale.
        JSONObject(SheetNumberFormats.formatRequest(1234.5, "0.00", """{"decimalSeparator":","}""")).let {
            assertEquals(1234.5, it.getDouble("value"), 0.0)
            assertEquals(",", it.getJSONObject("locale").getString("decimalSeparator"))
        }
        assertEquals("abc", JSONObject(SheetNumberFormats.formatRequest("abc", "@", "{}")).getJSONObject("value").getString("text"))
        assertFalse(JSONObject(SheetNumberFormats.formatRequest(1.0, "@", "{}")).has("locale"))
    }

    /** Merging warns when a cell but the upper-left one holds a value; the viewport is read in parts of at most 10,000 cells. */
    @Test fun mergeChecksTheValuesItWouldDrop() {
        val range = SheetRange(1, 1, 3, 3)
        fun cell(r: Int, c: Int, kind: SheetViewport.Kind = SheetViewport.Kind.NUMBER) = SheetViewport.Cell(r, c, "1", kind, false, null, null, null)
        assertFalse("the upper-left value alone", SheetMerge.losesValues(range, listOf(cell(1, 1))))
        assertTrue(SheetMerge.losesValues(range, listOf(cell(1, 1), cell(2, 3))))
        assertFalse("a formatted empty cell holds nothing", SheetMerge.losesValues(range, listOf(cell(2, 2, SheetViewport.Kind.EMPTY))))
        assertFalse("outside the range", SheetMerge.losesValues(range, listOf(cell(5, 5))))
        // Only what the used range covers is read.
        assertEquals(listOf(SheetRange(1, 1, 2, 3)), SheetMerge.reads(range, SheetRange(0, 0, 3, 10)))
        assertTrue(SheetMerge.reads(range, null).isEmpty())
        assertTrue(SheetMerge.reads(range, SheetRange(10, 10, 2, 2)).isEmpty())
        val big = SheetMerge.reads(SheetRange(0, 0, 30_000, 3), SheetRange(0, 0, 30_000, 3))
        assertTrue(big.all { it.rows * it.cols <= SheetMerge.MAX_CELLS })
        assertEquals(30_000 * 3, big.sumOf { it.rows * it.cols })
        val wide = SheetMerge.reads(SheetRange(0, 0, 2, 16_384), SheetRange(0, 0, 2, 16_384))
        assertTrue(wide.all { it.rows * it.cols <= SheetMerge.MAX_CELLS })
        assertEquals(2 * 16_384, wide.sumOf { it.rows * it.cols })
    }

    /** R3c re-review: Sort and Filter cut whole rows and columns at both ends; copy, paste and fill keep their start. */
    @Test fun sortAndFilterCutWholeLinesAtBothEnds() {
        val used = SheetRange(2, 2, 8, 4) // C3:F10
        val column = SheetSelection.columns(3, 3) // D
        assertEquals("D3:D10", SheetSelection.a1(column.dataRange(used)))
        assertEquals("D1:D10", SheetSelection.a1(column.commandRange(used)))
        assertEquals("C5:F6", SheetSelection.a1(SheetSelection.rows(4, 5).dataRange(used)))
        assertEquals("C3:F10", SheetSelection.a1(SheetSelection.all().dataRange(used)))
        // Outside the used range, or none: the command range.
        assertEquals("Z1:Z10", SheetSelection.a1(SheetSelection.columns(25, 25).dataRange(used)))
        assertEquals("E1:F1", SheetSelection.a1(SheetSelection.columns(4, 5).dataRange(null)))
        // Cells are as they are.
        assertEquals("A1:B2", SheetSelection.a1(SheetSelection.between(0, 0, 1, 1).dataRange(used)))
    }

    @Test fun shiftExtendsFromTheActiveCell() {
        val one = SheetSelection.cell(2, 2)
        assertEquals(2 to 2, one.farCorner)
        val down = one.extendedTo(4, 3)
        assertEquals(SheetRange(2, 2, 3, 2), down.range)
        assertEquals(2 to 2, down.row to down.col)
        assertEquals(4 to 3, down.farCorner)
        // Back past the active cell: the range flips, the active cell stays.
        val up = down.extendedTo(0, 2)
        assertEquals(SheetRange(0, 2, 3, 1), up.range)
        assertEquals(2 to 2, up.row to up.col)
        assertEquals(0 to 2, up.farCorner)
    }

    /** The pointer's header borders: a column's right edge, a row's bottom edge, within the slop. */
    @Test fun headerBordersAreFoundNearTheirEdges() {
        val rows = SheetAxis(20.0, emptyList(), SheetAxis.MAX_ROWS)
        val cols = SheetAxis(50.0, listOf(SheetSizeRun(1, 1, 80.0)), SheetAxis.MAX_COLS)
        val g = SheetGeometry(rows, cols, 0, 0, 0.0, 0.0, 1.0, 800f, 600f, 30f, 20f)
        // A ends at 30 + 50 = 80, B (80 wide) at 160.
        assertEquals(SheetGeometry.Border.Column(0), g.borderAt(78f, 10f, 4f))
        assertEquals("just past A's edge is still A's border", SheetGeometry.Border.Column(0), g.borderAt(82f, 10f, 4f))
        assertEquals(SheetGeometry.Border.Column(1), g.borderAt(159f, 10f, 4f))
        assertNull("the middle of B", g.borderAt(120f, 10f, 4f))
        assertNull("over the cells", g.borderAt(80f, 100f, 4f))
        // Row 1 ends at 20 + 20 = 40.
        assertEquals(SheetGeometry.Border.Row(0), g.borderAt(10f, 39f, 4f))
        assertEquals(SheetGeometry.Border.Row(0), g.borderAt(10f, 42f, 4f))
        assertNull(g.borderAt(10f, 50f, 4f))
        assertNull("the corner", g.borderAt(10f, 10f, 4f))
    }

    /** The ribbon's tabs and groups as the spec gives them, every control bound to command ids of editing-commands.md. */
    @Test fun theRibbonIsBoundToTheCommandTable() {
        assertEquals(listOf(SheetRibbon.Tab.HOME, SheetRibbon.Tab.CELLS, SheetRibbon.Tab.DATA, SheetRibbon.Tab.ANALYZE), SheetRibbon.TABS.keys.toList())
        fun groups(tab: SheetRibbon.Tab) = SheetRibbon.TABS.getValue(tab).map { it.first.name }
        assertEquals(listOf("CLIPBOARD", "FONT", "ALIGNMENT", "NUMBER"), groups(SheetRibbon.Tab.HOME))
        assertEquals(listOf("ROWS", "COLUMNS", "SHEETS", "SIZE"), groups(SheetRibbon.Tab.CELLS))
        assertEquals(listOf("SORT_FILTER", "FILL", "CLEAR", "INSERT"), groups(SheetRibbon.Tab.DATA))
        fun ids(tab: SheetRibbon.Tab) = SheetRibbon.TABS.getValue(tab).flatMap { it.second }.flatMap { it.commands }.toSet()
        // Home: Clipboard (Cut, Copy, Paste ▾ with Paste Values), Font, Alignment with Merge and Wrap, Number.
        assertTrue(ids(SheetRibbon.Tab.HOME).containsAll(listOf(
            "edit.cut", "edit.copy", "edit.paste", "edit.pasteSpecial", "home.fontName", "home.fontSize", "home.bold", "home.italic",
            "home.underline", "home.strikethrough", "home.fontColor", "home.fillColor", "home.borders", "home.alignLeft", "home.alignBottom",
            "home.wrapText", "home.mergeCells", "home.unmergeCells", "home.numberFormat",
        )))
        // Cells: insert and delete rows, columns and sheets; row height, column width and auto-fit.
        assertEquals(setOf(
            "home.insertRows", "home.deleteRows", "home.insertColumns", "home.deleteColumns", "home.insertSheet", "home.deleteSheet",
            "home.rowHeight", "home.columnWidth", "home.autofitRowHeight", "home.autofitColumnWidth",
        ), ids(SheetRibbon.Tab.CELLS))
        // Data: Sort, Filter, Fill (Down, Right, Series…) and Clear.
        assertEquals(setOf(
            "data.sortAscending", "data.sortDescending", "data.filter", "edit.fillDown", "edit.fillRight", "edit.fillSeries",
            "edit.clearContents", "edit.clearFormats", "edit.clearAll", "insert.chart", "insert.pivotTable",
        ), ids(SheetRibbon.Tab.DATA))
        assertTrue("no History: Undo and Redo are in the top bar", SheetRibbon.Tool.entries.none { "edit.undo" in it.commands || "edit.redo" in it.commands })
        val all = SheetRibbon.TABS.values.flatMap { tab -> tab.flatMap { it.second } }
        assertEquals("every tool once", SheetRibbon.Tool.entries.toSet(), all.toSet())
        assertEquals(SheetRibbon.Tool.entries.size, all.size)
        val table = listOf(File("../../shared/sheets/editing-commands.md"), File("../../../shared/sheets/editing-commands.md")).first { it.isFile }.readText()
        val known = Regex("`([a-z]+\\.[A-Za-z]+)`").findAll(table).map { it.groupValues[1] }.toSet()
        for (tool in SheetRibbon.Tool.entries) for (id in tool.commands) assertTrue("${tool.name}: $id is in the table", id in known)
        // Disabled while its commands are, or on a read-only file (Copy only reads).
        val every = SheetCommands(SheetRibbon.Tool.entries.flatMap { it.commands }.associateWith { true })
        assertTrue(SheetRibbon.enabled(SheetRibbon.Tool.BOLD, every, editable = true))
        assertFalse(SheetRibbon.enabled(SheetRibbon.Tool.BOLD, every, editable = false))
        assertTrue(SheetRibbon.enabled(SheetRibbon.Tool.COPY, every, editable = false))
        assertFalse(SheetRibbon.enabled(SheetRibbon.Tool.BOLD, SheetCommands(mapOf("home.bold" to false)), editable = true))
        assertTrue("a menu is on while any item is", SheetRibbon.enabled(SheetRibbon.Tool.UNDERLINE, SheetCommands(mapOf("home.strikethrough" to true)), true))
        assertTrue("Paste ▾ holds Paste Values", "edit.pasteSpecial" in SheetRibbon.Tool.PASTE.commands)
        assertFalse(SheetRibbon.enabled(SheetRibbon.Tool.SORT_ASCENDING, SheetCommands.NONE, true))
        assertFalse(SheetRibbon.enabled("home.rowHeight", SheetCommands.NONE, true))
    }

    /**
     * R3e2: each tab fits in one row at 960 dp and on the open Fold (884 dp), at the widths the screen draws its
     * controls at, and at 1,280 dp; below that, groups collapse into More through OfficeRibbonFit (Docs' rule).
     */
    @Test fun eachTabFitsAtTheFoldsWidth() {
        for (tab in SheetRibbon.Tab.entries) {
            val widths = SheetRibbon.widths(tab)
            for (window in listOf(1_280.0, 960.0, 884.0)) {
                val fit = com.usesenko.app.office.core.OfficeRibbonFit.fit(widths, window - SheetRibbon.ROW_PADDING)
                assertEquals("$tab at $window dp", com.usesenko.app.office.core.OfficeRibbonFit.Fit(widths.size, 0, false), fit)
            }
        }
        // A 700 dp window: Home's last groups go into More, whole groups from the end.
        val home = com.usesenko.app.office.core.OfficeRibbonFit.fit(SheetRibbon.widths(SheetRibbon.Tab.HOME), 700.0 - SheetRibbon.ROW_PADDING)
        assertTrue(home.more)
        assertTrue(home.groups in 1..3)
        // The narrowest wide window (600 dp) still shows something before More.
        for (tab in SheetRibbon.Tab.entries) {
            val fit = com.usesenko.app.office.core.OfficeRibbonFit.fit(SheetRibbon.widths(tab), 600.0 - SheetRibbon.ROW_PADDING)
            assertTrue("$tab at 600 dp", fit.groups > 0 || fit.items > 0)
        }
        // The fixed widths: Docs' 44 dp button and 56 dp swatch button, a 48 dp menu, a 72 dp labelled button.
        assertEquals(44.0, SheetRibbon.Tool.BOLD.width, 0.0)
        assertEquals(56.0, SheetRibbon.Tool.FONT_COLOR.width, 0.0)
        assertEquals(48.0, SheetRibbon.Tool.ALIGN.width, 0.0)
        assertEquals(72.0, SheetRibbon.Tool.SORT_ASCENDING.width, 0.0)
    }

    /** Format… shows on phones only, enabled on an editable file. */
    @Test fun theMenuOffersFormatOnPhones() {
        val commands = SheetCommands(mapOf("edit.copy" to true))
        val cell = SheetSelection.cell(0, 0)
        assertFalse(SheetMenu.items(cell, commands, editable = true).any { it.action == SheetAction.FORMAT })
        val phone = SheetMenu.items(cell, commands, editable = true, format = true)
        assertEquals(SheetAction.FORMAT, phone.last().action)
        assertTrue(phone.last().enabled)
        assertFalse(SheetMenu.items(cell, commands, editable = false, format = true).last().enabled)
    }

    /** The Sheets shortcut table: the spec's keys, each command once, no key twice on a platform. */
    @Test fun theSheetsShortcutTable() {
        val primary = setOf(Modifier.PRIMARY)
        val shift = setOf(Modifier.SHIFT)
        fun m(key: String, mods: Set<Modifier> = emptySet(), platform: String = "android") = OfficeShortcuts.matchSheet(key, mods, platform)
        assertEquals(SheetCommand.BOLD, m("B", primary))
        assertEquals(SheetCommand.ITALIC, m("i", primary))
        assertEquals(SheetCommand.UNDERLINE, m("u", primary))
        assertEquals(SheetCommand.COPY, m("c", primary))
        assertEquals(SheetCommand.CUT, m("x", primary))
        assertEquals(SheetCommand.PASTE, m("v", primary))
        assertEquals(SheetCommand.PASTE_VALUES, m("v", setOf(Modifier.PRIMARY, Modifier.SHIFT)))
        assertEquals(SheetCommand.UNDO, m("z", primary))
        assertEquals(SheetCommand.REDO, m("z", setOf(Modifier.PRIMARY, Modifier.SHIFT)))
        assertEquals(SheetCommand.REDO, m("y", primary))
        assertNull("Ctrl+Y is Android's", m("y", primary, "ios"))
        assertEquals(SheetCommand.FILL_DOWN, m("d", primary))
        assertEquals(SheetCommand.FILL_RIGHT, m("r", primary))
        assertEquals(SheetCommand.CLEAR, m("delete"))
        assertEquals("hidden alternate", SheetCommand.CLEAR, m("backspace"))
        assertEquals(SheetCommand.EDIT_CELL, m("f2"))
        assertEquals(SheetCommand.CANCEL, m("escape"))
        assertEquals(SheetCommand.SELECT_ALL, m("a", primary))
        assertEquals(SheetCommand.MOVE_DOWN, m("enter"))
        assertEquals(SheetCommand.MOVE_UP, m("enter", shift))
        assertEquals(SheetCommand.MOVE_RIGHT, m("tab"))
        assertEquals(SheetCommand.MOVE_LEFT, m("tab", shift))
        assertEquals(SheetCommand.MOVE_UP, m("up"))
        assertEquals(SheetCommand.EXTEND_DOWN, m("down", shift))
        assertEquals(SheetCommand.EXTEND_LEFT, m("left", shift))
        assertNull("no data-edge jump", m("down", primary))
        assertNull("plain letters type", m("b"))
        assertNull("exact modifiers", m("b", setOf(Modifier.PRIMARY, Modifier.ALT)))
        assertEquals(SheetCommand.entries.toSet(), OfficeShortcuts.SHEETS.map { it.command }.toSet())
        assertEquals(SheetCommand.entries.size, OfficeShortcuts.SHEETS.size)
        for (platform in listOf("ios", "android")) {
            val seen = HashMap<String, SheetCommand>()
            for (s in OfficeShortcuts.SHEETS) for (k in s.keys.filter { platform in it.platforms }) {
                val id = k.key + "+" + k.modifiers.map { it.value }.sorted().joinToString("+")
                assertNull("$platform $id", seen.put(id, s.command))
            }
        }
        // Docs' table is untouched.
        assertEquals(com.usesenko.app.office.core.OfficeCommand.BOLD, OfficeShortcuts.match("b", primary, "android", inCell = false))
    }
}
