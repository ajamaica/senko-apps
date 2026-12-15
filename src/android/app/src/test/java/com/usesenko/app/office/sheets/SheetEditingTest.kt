package com.usesenko.app.office.sheets

import com.usesenko.app.R
import com.usesenko.app.office.sheets.core.SheetInfo
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.core.SheetWarning
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** R3 Part 1's model logic without the engine: U-3, copies, CSV rules, the menu, the clipboard, the selection. */
class SheetEditingTest {
    private fun warning(code: String, effect: SheetWarning.Effect, summary: String?, message: String = code) =
        SheetWarning(code, message, effect, summary = summary)

    private val macrosKept = warning("macros_kept", SheetWarning.Effect.KEPT, "Macros")

    // U-3

    /** The screen's words: none for any code here, so each shows the engine's summary, except the macros it always names. */
    private fun text(list: List<SheetFiles.Listed>) = SheetFiles.shownText(list) { if (it == "macros_left_out") "Macros" else null }

    @Test fun theDroppedListHoldsEachDroppedCodeOnceInTheEnginesOrder() {
        val warnings = listOf(
            warning("charts", SheetWarning.Effect.DROPPED, "Chart formatting"),
            warning("external_links_kept", SheetWarning.Effect.KEPT, "Links to other workbooks"),
            warning("date_filters", SheetWarning.Effect.DROPPED, "Date filters"),
            warning("pivot_function", SheetWarning.Effect.CHANGED, "PivotTable summaries (changed to Sum)"),
            warning("cell_picture_count", SheetWarning.Effect.DROPPED, "Pictures in cells"),
            warning("cell_picture_types", SheetWarning.Effect.DROPPED, "Pictures in cells"),
            warning("charts", SheetWarning.Effect.DROPPED, "Chart formatting", message = "another chart"),
        )
        val list = SheetFiles.droppedList(warnings, "xlsx")
        assertEquals(listOf("charts", "date_filters", "cell_picture_count", "cell_picture_types"), list.map { it.code })
        // Shown: each text once.
        assertEquals(listOf("Chart formatting", "Date filters", "Pictures in cells"), text(list))
    }

    /** M1: the macros entry comes from the codes (`macros_kept` and the save format), never from a summary's words. */
    @Test fun aMacroXlsxListsMacrosByCodeAndAnXlsmKeepsThem() {
        val macros = SheetFiles.droppedList(listOf(macrosKept), "xlsx")
        assertEquals(listOf(SheetFiles.Listed("macros_left_out", null)), macros)
        assertEquals("the screen's own string names it", listOf("Makros"), SheetFiles.shownText(macros) { if (it == "macros_left_out") "Makros" else null })
        assertEquals("an .xlsm keeps its macros: no list", emptyList<SheetFiles.Listed>(), SheetFiles.droppedList(listOf(macrosKept), "xlsm"))
        assertEquals(emptyList<SheetFiles.Listed>(), SheetFiles.droppedList(listOf(macrosKept), "csv"))
        // A macro .xlsx that also loses charts: both, macros last.
        val both = listOf(warning("charts", SheetWarning.Effect.DROPPED, "Chart formatting"), macrosKept)
        assertEquals(listOf("charts", "macros_left_out"), SheetFiles.droppedList(both, "xlsx").map { it.code })
        // Macros a dropped warning already names aren't listed twice, whatever its words.
        val lost = listOf(warning("macros_unreadable", SheetWarning.Effect.DROPPED, "VBA"), macrosKept)
        assertEquals(listOf("macros_unreadable"), SheetFiles.droppedList(lost, "xlsx").map { it.code })
    }

    @Test fun anUnknownWarningIsDroppedAndListedByItsSummary() {
        val other = warning("other", SheetWarning.Effect.DROPPED, "Content Senko can't keep", "a new GridCraft warning")
        assertEquals(listOf("Content Senko can't keep"), text(SheetFiles.droppedList(listOf(other), "xlsx")))
        // No summary at all: the message, never nothing.
        val bare = warning("other", SheetWarning.Effect.DROPPED, null, "something new")
        assertEquals(listOf("something new"), text(SheetFiles.droppedList(listOf(bare), "xlsx")))
    }

    @Test fun noWarningsMeansNoList() {
        assertEquals(emptyList<SheetFiles.Listed>(), SheetFiles.droppedList(emptyList(), "xlsx"))
        assertEquals(emptyList<SheetFiles.Listed>(), SheetFiles.droppedList(listOf(warning("pivot_external_source", SheetWarning.Effect.KEPT, "x")), "xlsx"))
    }

    /** The one-time note is worded from summary and effect; the CSV formula note has its own toast. */
    @Test fun theNoteGroupsSummariesByEffect() {
        val summary = SheetFiles.summary(
            listOf(
                macrosKept,
                warning("charts", SheetWarning.Effect.DROPPED, "Chart formatting"),
                warning("data_tables", SheetWarning.Effect.CHANGED, "What-if data tables (kept as values)"),
                warning("csv_formulas_as_values", SheetWarning.Effect.CHANGED, "Formulas (saved as their values)"),
                warning("charts", SheetWarning.Effect.DROPPED, "Chart formatting"),
            ),
        )
        assertEquals(listOf("Macros"), text(summary.kept))
        assertEquals(listOf("What-if data tables (kept as values)"), text(summary.changed))
        assertEquals(listOf("Chart formatting"), text(summary.dropped))
        // In the user's language by code, never by the engine's English.
        val german = mapOf("macros_kept" to "Makros", "charts" to "Diagrammformatierung", "data_tables" to "Was-wäre-wenn-Datentabellen")
        assertEquals(listOf("Makros"), SheetFiles.shownText(summary.kept, german::get))
        assertEquals(listOf("Was-wäre-wenn-Datentabellen"), SheetFiles.shownText(summary.changed, german::get))
        assertEquals(listOf("Diagrammformatierung"), SheetFiles.shownText(summary.dropped, german::get))
        assertTrue(SheetFiles.summary(emptyList()).isEmpty)
    }

    /** A save's own warnings are noted when new: not the open's, not what U-3 accepted, not the CSV formula note. */
    @Test fun aSavesNewWarningsSkipTheOpensAndTheAcceptedOnes() {
        val open = listOf(warning("charts", SheetWarning.Effect.DROPPED, "Chart formatting"))
        val saved = open + listOf(
            warning("macros_left_out", SheetWarning.Effect.DROPPED, "Macros"),
            warning("csv_other_sheets", SheetWarning.Effect.DROPPED, "Other sheets"),
            warning("csv_formulas_as_values", SheetWarning.Effect.CHANGED, "Formulas (saved as their values)"),
        )
        assertEquals(listOf("macros_left_out", "csv_other_sheets"), SheetFiles.newSaveWarnings(open, saved, emptySet()).map { it.code })
        // M1: what U-3 accepted is matched by code; a reworded summary changes nothing.
        assertEquals(listOf("csv_other_sheets"), SheetFiles.newSaveWarnings(open, saved, setOf("charts", "macros_left_out")).map { it.code })
        val reworded = listOf(warning("macros_left_out", SheetWarning.Effect.DROPPED, "VBA projects"))
        assertTrue(SheetFiles.newSaveWarnings(open, reworded, setOf("macros_left_out")).isEmpty())
    }

    // Edit a Copy

    @Test fun aCopyIsNamedBesideTheFileInItsFormatAndAMacroXlsxBecomesXlsm() {
        assertEquals("Budget copy", SheetFiles.copyTitle(File("Budget.xlsx")))
        assertEquals("xlsx", SheetFiles.copyFormat(File("Budget.xlsx"), emptyList()))
        assertEquals("xlsx", SheetFiles.copyFormat(File("Budget.xlsx"), listOf(warning("charts", SheetWarning.Effect.DROPPED, "Chart formatting"))))
        assertEquals("xlsm", SheetFiles.copyFormat(File("Budget.xlsx"), listOf(macrosKept)))
        assertEquals("xlsm", SheetFiles.copyFormat(File("Macros.xlsm"), listOf(macrosKept)))
        assertEquals("csv", SheetFiles.copyFormat(File("Data.csv"), emptyList()))
    }

    // CSV and the sheet tabs

    private fun sheets(vararg names: String, hidden: Set<String> = emptySet()) = names.map {
        SheetInfo(it, if (it in hidden) SheetInfo.Visibility.HIDDEN else SheetInfo.Visibility.VISIBLE, null, SheetInfo.Kind.WORKSHEET)
    }

    @Test fun aCsvHoldsOneSheet() {
        val one = sheets("Data")
        val menu = SheetTabRules.menu(one, 0, csv = true, editable = true)
        assertTrue("Rename stays", menu.rename)
        assertFalse(menu.duplicate)
        assertTrue("the note says why", menu.csvNote)
        assertFalse("the last visible sheet", menu.delete)
        assertFalse(menu.hide)
        assertFalse(SheetTabRules.canAdd(csv = true, editable = true))
        assertFalse(SheetTabRules.canUnhide(csv = true, editable = true))
        assertTrue(SheetTabRules.canAdd(csv = false, editable = true))
        assertFalse(SheetTabRules.canAdd(csv = false, editable = false))
    }

    @Test fun tabMenusFollowGridCraftsRules() {
        val book = sheets("A", "B", "C", hidden = setOf("B"))
        val first = SheetTabRules.menu(book, 0, csv = false, editable = true)
        assertTrue(first.rename && first.duplicate && first.hide && first.delete)
        assertFalse(first.moveLeft)
        assertTrue(first.moveRight)
        assertFalse(first.csvNote)
        // A hidden sheet shown as a tab offers only Unhide.
        val hidden = SheetTabRules.menu(book, 1, csv = false, editable = true)
        assertEquals(SheetTabRules.TabMenu(false, false, false, false, false, false, unhide = true, csvNote = false), hidden)
        // One visible sheet: no Delete, no Hide.
        val last = SheetTabRules.menu(sheets("A", "B", hidden = setOf("B")), 0, csv = false, editable = true)
        assertFalse(last.delete)
        assertFalse(last.hide)
        // Read-only: nothing.
        assertFalse(SheetTabRules.menu(book, 0, csv = false, editable = false).rename)
    }

    @Test fun movesStepOverHiddenSheetsToTheNextTabsPlace() {
        val book = sheets("A", "B", "C", hidden = setOf("B"))
        assertEquals(2, SheetTabRules.moveTarget(book, 0, 1))
        assertEquals(0, SheetTabRules.moveTarget(book, 2, -1))
        assertNull(SheetTabRules.moveTarget(book, 2, 1))
        assertNull(SheetTabRules.moveTarget(book, 0, -1))
    }

    @Test fun afterADeleteTheNeighbourShows() {
        val before = sheets("A", "B", "C")
        assertEquals(1, SheetTabRules.neighbour(before, 1, sheets("A", "C")))
        assertEquals(1, SheetTabRules.neighbour(before, 2, sheets("A", "B")))
        assertEquals(0, SheetTabRules.neighbour(sheets("A", "B"), 0, sheets("B")))
    }

    @Test fun nameRefusalsReadAsSentencesAndUnknownReasonsFallBack() {
        assertEquals(R.string.sheets_name_empty, SheetNames.message("empty"))
        assertEquals(R.string.sheets_name_too_long, SheetNames.message("too_long"))
        assertEquals(R.string.sheets_name_invalid_char, SheetNames.message("invalid_char"))
        assertEquals(R.string.sheets_name_apostrophe, SheetNames.message("apostrophe"))
        assertEquals(R.string.sheets_name_reserved, SheetNames.message("reserved"))
        assertEquals(R.string.sheets_name_duplicate, SheetNames.message("duplicate"))
        assertNull("show the engine's message", SheetNames.message("something_new"))
        assertNull(SheetNames.message(null))
    }

    // The context menu

    private fun commands(vararg disabled: String, missing: Set<String> = emptySet()): SheetCommands {
        val array = JSONArray()
        for (id in FakeSheetsSession.ALL_COMMANDS) if (id !in missing) array.put(JSONObject().put("id", id).put("enabled", id !in disabled))
        array.put("not an object")
        array.put(JSONObject().put("enabled", true))
        return SheetCommands.parse(array.toString())
    }

    private fun List<SheetMenu.Item>.actions() = map { it.action }

    @Test fun theMenuFollowsSsCommands() {
        val cell = SheetSelection.cell(0, 0)
        val fresh = SheetMenu.items(cell, commands("edit.undo", "edit.redo", "edit.pasteSpecial"), editable = true)
        assertEquals(
            listOf(
                SheetAction.CUT, SheetAction.COPY, SheetAction.PASTE, SheetAction.FILL, SheetAction.FILL_SERIES, SheetAction.CLEAR,
                SheetAction.INSERT_CHOICE, SheetAction.DELETE_CHOICE, SheetAction.SORT_ASCENDING, SheetAction.SORT_DESCENDING, SheetAction.FILTER,
                SheetAction.INSERT_CHART, SheetAction.INSERT_PIVOT,
            ),
            fresh.actions(),
        )
        assertTrue(fresh.all { it.enabled })
        // After a copy GridCraft offers Paste Special: Paste Values shows.
        assertTrue(SheetAction.PASTE_VALUES in SheetMenu.items(cell, commands(), editable = true).actions())
        // A command missing from SS_COMMANDS is disabled.
        val noSort = SheetMenu.items(cell, commands(missing = setOf("data.sortAscending", "home.insertRows", "home.insertColumns")), editable = true)
        assertFalse(noSort.first { it.action == SheetAction.SORT_ASCENDING }.enabled)
        assertFalse("neither insert command: no choice", noSort.first { it.action == SheetAction.INSERT_CHOICE }.enabled)
        assertTrue(noSort.first { it.action == SheetAction.DELETE_CHOICE }.enabled)
        // A read-only file copies, nothing else.
        val readOnly = SheetMenu.items(cell, commands(), editable = false)
        assertEquals(listOf(SheetAction.COPY), readOnly.filter { it.enabled }.actions())
        // Before the first answer, everything is off.
        assertTrue(SheetMenu.items(cell, SheetCommands.NONE, editable = true).none { it.enabled })
    }

    @Test fun insertAndDeleteFollowTheSelectionsKind() {
        val all = commands()
        val rows = SheetMenu.items(SheetSelection.rows(1, 3), all, true).actions()
        assertTrue(SheetAction.INSERT_ROWS in rows && SheetAction.DELETE_ROWS in rows)
        assertFalse(SheetAction.INSERT_CHOICE in rows || SheetAction.INSERT_COLUMNS in rows)
        assertFalse("whole rows fill right, not down", SheetAction.FILL_DOWN in rows)
        assertTrue(SheetAction.FILL_RIGHT in rows)
        val cols = SheetMenu.items(SheetSelection.columns(1, 2), all, true).actions()
        assertTrue(SheetAction.INSERT_COLUMNS in cols && SheetAction.DELETE_COLUMNS in cols)
        assertFalse(SheetAction.FILL_RIGHT in cols)
        val range = SheetMenu.items(SheetSelection.between(0, 0, 2, 0), all, true).actions()
        assertTrue(SheetAction.FILL_DOWN in range)
        assertFalse("one column: no Fill Right", SheetAction.FILL_RIGHT in range)
        assertEquals(
            listOf(SheetAction.INSERT_ROWS, SheetAction.INSERT_COLUMNS),
            SheetMenu.choices(SheetAction.INSERT_CHOICE, all, true).actions(),
        )
        assertEquals(
            listOf(SheetAction.DELETE_ROWS, SheetAction.DELETE_COLUMNS),
            SheetMenu.choices(SheetAction.DELETE_CHOICE, all, true).actions(),
        )
        assertFalse(SheetAction.INSERT_CHOICE in SheetMenu.items(SheetSelection.all(), all, true).actions())
    }

    // The clipboard

    @Test fun copyPutsTextAndHtmlAsOneItem() {
        val copy = JSONObject().put("range", "A1:B2").put("text", "Tea\t3\nRice\t1.5\n").put("html", "<table></table>")
        assertEquals(SheetClipboard.Clip("Tea\t3\nRice\t1.5\n", "<table></table>"), SheetClipboard.fromCopy(copy))
        assertEquals(SheetClipboard.Clip("x\n", null), SheetClipboard.fromCopy(JSONObject().put("text", "x\n")))
        assertEquals(SheetClipboard.Clip("x\n", null), SheetClipboard.fromCopy(JSONObject().put("text", "x\n").put("html", "")))
        assertNull(SheetClipboard.fromCopy(JSONObject().put("range", "A1")))
        assertNull(SheetClipboard.fromCopy(null))
    }

    @Test fun pasteSendsTheActiveCellAndBothRepresentations() {
        val both = SheetClipboard.pasteParams("D1", SheetClipboard.Clip("a\tb\n", "<table/>"))
        assertEquals("D1", both.getString("at"))
        assertEquals("a\tb\n", both.getString("text"))
        assertEquals("<table/>", both.getString("html"))
        val text = SheetClipboard.pasteParams("D1", SheetClipboard.Clip("a", null))
        assertFalse(text.has("html"))
        val empty = SheetClipboard.pasteParams("D1", null)
        assertFalse("no text: GridCraft pastes its own copy", empty.has("text"))
    }

    @Test fun thePastedRangeComesFromEitherAnswer() {
        assertEquals(SheetRange(0, 3, 2, 2), SheetClipboard.pasted(JSONObject().put("pasted", "D1:E2"), 9, 9))
        assertEquals(SheetRange(3, 3, 2, 2), SheetClipboard.pasted(JSONObject().put("rows", 2).put("cols", 2), 3, 3))
        assertNull(SheetClipboard.pasted(JSONObject(), 0, 0))
        assertNull(SheetClipboard.pasted(null, 0, 0))
    }

    // The selection

    @Test fun selectionsNameTheirRangeRowsAndColumns() {
        val sel = SheetSelection.between(4, 3, 1, 1)
        assertEquals(SheetRange(1, 1, 4, 3), sel.range)
        assertEquals("B2:D5", sel.a1)
        assertEquals("2:5", sel.rowsSpec)
        assertEquals("B:D", sel.colsSpec)
        assertEquals("the first corner is active", "D5", sel.active)
        assertEquals("C3", SheetSelection.cell(2, 2).a1)
        val rows = SheetSelection.rows(5, 2)
        assertEquals(SheetSelection.Kind.ROWS, rows.kind)
        assertEquals("3:6", rows.rowsSpec)
        assertEquals("the first cell of the row first picked is active (Excel)", 5 to 0, rows.row to rows.col)
        val cols = SheetSelection.columns(3, 1)
        assertEquals("B:D", cols.colsSpec)
        assertEquals("row 1 of the column first picked", 0 to 3, cols.row to cols.col)
        assertEquals(SheetAxis.MAX_ROWS, cols.range.rows)
    }

    @Test fun aSelectionCoversEveryMergeItTouches() {
        val merges = listOf(SheetRange(0, 0, 1, 3), SheetRange(1, 0, 2, 1))
        // B1:B2 touches A1:C1, which grown takes in A2:A3 too.
        val grown = SheetSelection.between(0, 1, 1, 1).expanded(merges)
        assertEquals(SheetRange(0, 0, 3, 3), grown.range)
        assertEquals("the active cell moves to the merge's top-left", 0 to 0, grown.row to grown.col)
        assertEquals(SheetRange(5, 5, 1, 1), SheetSelection.cell(5, 5).expanded(merges).range)
        assertEquals("whole rows don't grow", SheetSelection.rows(0, 0), SheetSelection.rows(0, 0).expanded(merges))
    }

    @Test fun wholeRowsAndColumnsAreCutToTheUsedRangeForCommands() {
        // I2: data in C3:F10. Only the far end is cut; the start stays where the selection starts.
        val used = SheetRange(2, 2, 8, 4)
        assertEquals("column B: B1:B10", SheetRange(0, 1, 10, 1), SheetSelection.columns(1, 1).commandRange(used))
        assertEquals("rows 1:2, above the data: A1:F2", SheetRange(0, 0, 2, 6), SheetSelection.rows(0, 1).commandRange(used))
        assertEquals("rows 5:6: A5:F6", SheetRange(4, 0, 2, 6), SheetSelection.rows(4, 5).commandRange(used))
        assertEquals("all: A1:F10", SheetRange(0, 0, 10, 6), SheetSelection.all().commandRange(used))
        assertEquals("column Z: Z1:Z10, cut to the data's last row", SheetRange(0, 25, 10, 1), SheetSelection.columns(25, 25).commandRange(used))
        assertEquals(SheetRange(0, 0, 1, 1), SheetSelection.all().commandRange(null))
        assertEquals(SheetRange(0, 4, 1, 2), SheetSelection.columns(4, 5).commandRange(null))
        assertEquals(SheetRange(50, 50, 3, 3), SheetSelection.between(50, 50, 52, 52).commandRange(used))
    }

    @Test fun theFillHandleFillsDownOrRightWhicheverWentFurther() {
        val source = SheetRange(0, 0, 2, 1)
        assertEquals(SheetRange(0, 0, 5, 1), SheetSelection.fillTarget(source, 4, 0))
        assertEquals(SheetRange(0, 0, 2, 3), SheetSelection.fillTarget(source, 1, 2))
        assertEquals(SheetRange(0, 0, 6, 1), SheetSelection.fillTarget(source, 5, 2))
        assertNull("still over the source", SheetSelection.fillTarget(source, 1, 0))
        assertNull("up and left aren't filled", SheetSelection.fillTarget(SheetRange(5, 5, 1, 1), 2, 2))
    }

    @Test fun afterADeleteTheSelectionIsTheNearestCell() {
        assertEquals(SheetSelection.cell(2, 0), SheetSelection.afterDelete(SheetSelection.rows(2, 4)))
        assertEquals(SheetSelection.cell(1, 3), SheetSelection.afterDelete(SheetSelection.between(1, 3, 2, 5)))
    }

    // Geometry

    private fun geometry(scrollX: Double = 0.0) = SheetGeometry(
        rows = SheetAxis(20.0, emptyList(), SheetAxis.MAX_ROWS), cols = SheetAxis(50.0, emptyList(), SheetAxis.MAX_COLS),
        frozenRows = 1, frozenCols = 1, scrollX = scrollX, scrollY = 0.0, scale = 1.0,
        width = 400f, height = 300f, headerWidth = 30f, headerHeight = 20f,
    )

    /**
     * R2 parked minor: a merge A1:C1 across the frozen column is one rectangle in each pane, in that pane's own
     * mapping, so its outline is drawn whole (clipped) in both, wherever the sheet has scrolled.
     */
    @Test fun aMergeAcrossTheFreezeIsOneRectangleInEachPane() {
        val merge = SheetRange(0, 0, 1, 3)
        val g = geometry(scrollX = 30.0)
        val frozen = g.forPane(rowsFrozen = true, colsFrozen = true).rect(merge)
        assertEquals(30f, frozen[0])
        assertEquals(180f, frozen[2])
        val scrolling = g.forPane(rowsFrozen = true, colsFrozen = false).rect(merge)
        // B starts at the pane's edge (80) less the 30 scrolled; A sits one column before it.
        assertEquals(0f, scrolling[0])
        assertEquals(150f, scrolling[2])
        assertEquals("both panes agree on the width", frozen[2] - frozen[0], scrolling[2] - scrolling[0])
        // Unscrolled, both mappings match the plain one.
        val still = geometry()
        assertEquals(still.rect(merge)[2], still.forPane(true, false).rect(merge)[2])
    }

    @Test fun headersPickColumnsRowsAndTheCorner() {
        val g = geometry()
        assertEquals(SheetGeometry.Header.Corner, g.headerAt(10f, 10f))
        assertEquals(SheetGeometry.Header.Column(0), g.headerAt(40f, 10f))
        assertEquals(SheetGeometry.Header.Column(2), g.headerAt(140f, 10f))
        assertEquals(SheetGeometry.Header.Row(0), g.headerAt(10f, 30f))
        assertEquals(SheetGeometry.Header.Row(2), g.headerAt(10f, 65f))
        assertNull(g.headerAt(100f, 100f))
        val (start, end) = handlePoints(g, SheetRange(1, 1, 2, 2))
        assertEquals(80f, start[0])
        assertEquals(40f, start[1])
        assertEquals(180f, end[0])
        assertEquals(80f, end[1])
    }
}
