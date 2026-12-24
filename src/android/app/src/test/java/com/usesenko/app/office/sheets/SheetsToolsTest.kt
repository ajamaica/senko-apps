package com.usesenko.app.office.sheets

import com.usesenko.app.R
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.core.SheetRange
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
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The Analyze tools (GridCraft v0.20.0) on Android: the command shapes, the answers, and the model's flows against the fake session. */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsToolsTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val store = DocumentStore(File(root, "Documents"))

    @After fun tearDown() {
        Dispatchers.resetMain()
        SheetsSaves.reset()
        root.deleteRecursively()
    }

    private fun TestScope.opened(fake: FakeSheetsSession): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Budget", byteArrayOf(1), "xlsx")
        return SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" })
    }

    private fun TestScope.settle() {
        repeat(3) {
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
    }

    private fun assertJson(expected: String, actual: JSONObject) =
        assertTrue("$actual is $expected", JSONObject(expected).similar(actual))

    // The table

    @Test fun refusalsAreReadByReason() {
        assertEquals(SheetTools.Refusal.REPLACE, SheetTools.refusal("would_overwrite"))
        assertEquals(SheetTools.Refusal.NO_NUMBERS, SheetTools.refusal("no_numbers"))
        assertEquals(SheetTools.Refusal.NO_LIST, SheetTools.refusal("no_list"))
        assertEquals(SheetTools.Refusal.NO_CELLS, SheetTools.refusal("no_cells"))
        assertEquals(SheetTools.Refusal.NO_VALUE_CELL, SheetTools.refusal("no_value_cell"))
        assertEquals(SheetTools.Refusal.DETAILS_OFF, SheetTools.refusal("details_off"))
        assertEquals(SheetTools.Refusal.OTHER, SheetTools.refusal("something_new"))
        assertEquals(SheetTools.Refusal.OTHER, SheetTools.refusal(null))
        val params = JSONObject().put("range", "A1:B2")
        assertJson("""{"range":"A1:B2","overwrite":true}""", SheetTools.replacing(params))
        assertFalse("the first command is left as it was", params.has("overwrite"))
    }

    @Test fun commandsHaveTheDocumentedShapes() {
        assertJson("""{"range":"B2:C4","function":"runningTotal","direction":"rows"}""",
            SheetTools.total("B2:C4", SheetTools.Total.RUNNING_TOTAL, SheetTools.Direction.ROWS))
        assertEquals(listOf("sum", "average", "count", "min", "max", "percentTotal", "runningTotal"), SheetTools.Total.entries.map { it.id })
        val selection = SheetSelection(SheetRange(1, 1, 4, 3), 1, 1)
        assertJson("""{"rows":"2:5"}""", SheetTools.lines(selection, SheetTools.Axis.ROWS))
        assertJson("""{"cols":"B:D"}""", SheetTools.lines(selection, SheetTools.Axis.COLS))
        assertJson("""{"range":"B2:C3","to":"E6"}""", SheetTools.move(SheetRange(1, 1, 2, 2), 5, 4))
        assertEquals(3 to 3, SheetTools.destination(" d4 "))
        assertEquals(4 to 3, SheetTools.destination("\$D\$5"))
        assertEquals(1 to 1, SheetTools.destination("B2:C9"))
        assertNull(SheetTools.destination("nowhere at all"))
        assertNull(SheetTools.destination(""))
    }

    @Test fun aDraggedBlockStaysOnTheSheet() {
        val source = SheetRange(2, 2, 2, 3)
        assertEquals(SheetRange(5, 4, 2, 3), SheetTools.moveTarget(source, 3, 3, 6, 5))
        assertEquals("the drag can't push it past the top-left corner", SheetRange(0, 0, 2, 3), SheetTools.moveTarget(source, 3, 3, 0, 0))
        val far = SheetTools.moveTarget(source, 2, 2, SheetAxis.MAX_ROWS - 1, SheetAxis.MAX_COLS - 1)
        assertEquals(SheetAxis.MAX_ROWS - 2, far.row)
        assertEquals(SheetAxis.MAX_COLS - 3, far.col)
        assertTrue(SheetTools.holds(source, 3, 4))
        assertFalse(SheetTools.holds(source, 4, 4))
        assertFalse(SheetTools.holds(source, 2, 5))
    }

    @Test fun tracesBecomeArrowsOnTheShownSheet() {
        val precedents = JSONArray()
            .put(JSONObject().put("sheet", "Sheet1").put("range", "\$B\$2:\$C\$3"))
            .put(JSONObject().put("sheet", "Other").put("range", "A1"))
            .put(JSONObject().put("range", "E1"))
        val found = SheetTools.precedents(precedents, 4, 4, 0, "Sheet1")
        assertEquals(listOf(SheetRange(1, 1, 2, 2), SheetRange(0, 4, 1, 1)), found.arrows.map { it.from })
        assertTrue(found.arrows.all { it.toRow == 4 && it.toCol == 4 && it.kind == SheetTools.Arrow.Kind.PRECEDENT })
        assertEquals(1, found.elsewhere)
        assertFalse(found.isEmpty)

        val dependents = SheetTools.dependents(JSONArray().put(JSONObject().put("sheet", "Sheet1").put("cell", "D9")), 1, 1, 0, "Sheet1")
        assertEquals(SheetTools.Arrow(SheetRange(1, 1, 1, 1), 8, 3, SheetTools.Arrow.Kind.DEPENDENT), dependents.arrows.single())
        assertTrue(SheetTools.dependents(JSONArray(), 1, 1, 0, "Sheet1").isEmpty)
        assertTrue(SheetTools.precedents(null, 1, 1, 0, "Sheet1").isEmpty)

        val error = JSONObject().put("error", "#DIV/0!").put("source", JSONObject().put("sheet", "Sheet1").put("cell", "A1"))
            .put("arrows", JSONArray()
                .put(JSONObject().put("from", JSONObject().put("sheet", "Sheet1").put("range", "A1")).put("to", JSONObject().put("sheet", "Sheet1").put("cell", "B1")).put("kind", "error"))
                .put(JSONObject().put("from", JSONObject().put("sheet", "Sheet1").put("range", "B1")).put("to", JSONObject().put("sheet", "Sheet1").put("cell", "C1")).put("kind", "precedent"))
                .put(JSONObject().put("from", JSONObject().put("sheet", "Far").put("range", "B1")).put("to", JSONObject().put("sheet", "Sheet1").put("cell", "C1")).put("kind", "error")))
        val traced = SheetTools.errorTrace(error, 0, 2, 0, "Sheet1")
        assertEquals("#DIV/0!", traced.error)
        assertEquals(0 to 0, traced.source)
        assertEquals(listOf(SheetTools.Arrow.Kind.ERROR, SheetTools.Arrow.Kind.PRECEDENT), traced.arrows.map { it.kind })
        assertEquals(1, traced.elsewhere)
        assertNull(SheetTools.errorTrace(JSONObject(), 0, 0, 0, "Sheet1").error)

        val many = JSONArray()
        repeat(SheetTools.MAX_ARROWS + 50) { many.put(JSONObject().put("cell", cellName(it, 0))) }
        assertEquals("a hub cell draws at most MAX_ARROWS", SheetTools.MAX_ARROWS, SheetTools.dependents(many, 0, 1, 0, "Sheet1").arrows.size)
    }

    @Test fun selectionsListsAndLevelsParse() {
        assertEquals(listOf(SheetRange(1, 1, 1, 1), SheetRange(0, 4, 2, 1)), SheetTools.areas(JSONObject().put("active", "B2").put("selection", "B2,E1:E2")))
        assertTrue(SheetTools.areas(JSONObject()).isEmpty())
        assertTrue(SheetTools.areas(null).isEmpty())
        assertEquals(listOf("North", "South") to true, SheetTools.listItems(JSONObject().put("items", JSONArray().put("North").put("South")).put("truncated", true)))
        assertEquals(emptyList<String>() to false, SheetTools.listItems(null))
        assertEquals(emptyList<Int>(), SheetTools.levels(0))
        assertEquals(listOf(1, 2), SheetTools.levels(1))
        assertEquals(listOf(1, 2, 3, 4), SheetTools.levels(3))
        assertEquals("never more than Excel's eight", 8, SheetTools.levels(12).size)
        assertEquals("A3", SheetTools.local("Sheet1!\$A\$3"))
        assertEquals(SheetRange(1, 1, 2, 2), SheetTools.range("'My Sheet'!\$B\$2:\$C\$3"))
        assertNull(SheetTools.range(""))
    }

    @Test fun theSolverFormReadsAndWritesTheModel() {
        val json = JSONObject().put("objective", "Sheet1!\$B\$10").put("goal", "value").put("value", 12.5).put("variables", "Sheet1!\$B\$2:\$B\$4")
            .put("constraints", JSONArray().put("B5 <= 10").put("B2 int")).put("method", "simplex")
        val model = SheetTools.SolverModel.parse(json)!!
        assertEquals(SheetTools.SolverModel("B10", SheetTools.Goal.VALUE, "12.5", "B2:B4", listOf("B5 <= 10", "B2 int"), SheetTools.Method.SIMPLEX), model)
        assertJson("""{"objective":"B10","goal":"value","value":12.5,"variables":"B2:B4","constraints":["B5 <= 10","B2 int"],"method":"simplex"}""", model.params)
        assertNull("no model on the sheet", SheetTools.SolverModel.parse(JSONObject.NULL))
        assertNull(SheetTools.SolverModel.parse(JSONObject()))
        assertEquals("a whole value has no decimals", "40", SheetTools.SolverModel.parse(JSONObject(json.toString()).put("value", 40.0))!!.value)

        val form = SheetTools.SolverModel(objective = " B10 ", variables = "B2:B4", constraints = listOf(" B5 <= 10 ", "", "  "))
        assertTrue(form.isComplete)
        assertJson("""{"objective":"B10","goal":"max","variables":"B2:B4","constraints":["B5 <= 10"],"method":"grg"}""", form.params)
        assertFalse(form.copy(variables = " ").isComplete)
        assertFalse(form.copy(objective = "").isComplete)
        assertFalse("Value Of needs a number", form.copy(goal = SheetTools.Goal.VALUE, value = "soon").isComplete)
        assertTrue(form.copy(goal = SheetTools.Goal.VALUE, value = "3").isComplete)

        val solved = SheetTools.SolverOutcome.parse(JSONObject().put("status", "optimal").put("objective", 42.0).put("changed", true))
        assertTrue(solved.solved)
        assertEquals(42.0, solved.objective!!, 0.0)
        assertTrue(solved.changed)
        for (status in listOf("converged", "cannotImprove")) assertTrue(status, SheetTools.SolverOutcome(status, null, false).solved)
        for (status in listOf("infeasible", "unbounded", "iterationLimit", "notLinear", "")) assertFalse(status, SheetTools.SolverOutcome(status, null, false).solved)
        assertNull(SheetTools.SolverOutcome.parse(JSONObject().put("status", "infeasible")).objective)
    }

    // The ribbon

    @Test fun theAnalyzeTabIsBoundToItsCommands() {
        val groups = SheetRibbon.TABS.getValue(SheetRibbon.Tab.ANALYZE)
        assertEquals(listOf("ANALYSIS", "AUDIT", "STRUCTURE", "SOLVE"), groups.map { it.first.name })
        val ids = groups.flatMap { it.second }.flatMap { it.commands }.toSet()
        assertEquals(setOf(
            "analysis.addTotal", "formulas.convertToNumber", "formulas.tracePrecedents", "formulas.selectPrecedents", "formulas.traceDependents",
            "formulas.selectDependents", "formulas.traceError", "formulas.removeArrows", "data.group", "data.ungroup", "data.hideDetail",
            "data.showDetail", "data.showLevels", "data.outlineSettings", "data.validationList", "range.move", "data.solver",
        ), ids)
        // Tracing only reads, so a file that can't be edited still traces; the rest need an editable file.
        val all = SheetCommands(FakeSheetsSession.ALL_COMMANDS.associateWith { true })
        for (tool in listOf(SheetRibbon.Tool.PRECEDENTS, SheetRibbon.Tool.DEPENDENTS, SheetRibbon.Tool.TRACE_ERROR, SheetRibbon.Tool.REMOVE_ARROWS)) {
            assertTrue(tool.name, SheetRibbon.enabled(tool, all, editable = false))
        }
        for (tool in listOf(SheetRibbon.Tool.TOTALS, SheetRibbon.Tool.TO_NUMBERS, SheetRibbon.Tool.OUTLINE, SheetRibbon.Tool.PICK_LIST, SheetRibbon.Tool.MOVE_CELLS, SheetRibbon.Tool.SOLVER)) {
            assertFalse(tool.name, SheetRibbon.enabled(tool, all, editable = false))
            assertTrue(tool.name, SheetRibbon.enabled(tool, all, editable = true))
            assertFalse("${tool.name} without its command", SheetRibbon.enabled(tool, SheetCommands.NONE, editable = true))
        }
        // Phones: the Data tools sheet also holds Analyze's groups.
        assertEquals(groups.map { it.second }, SheetsToolsKind.DATA.more)
        assertTrue(SheetsToolsKind.CELLS.more.isEmpty())
    }

    // The model

    @Test fun totalsAskBeforeTheyReplaceData() = runTest {
        val fake = FakeSheetsSession().apply { cells["A1"] = "1"; cells["A2"] = "2"; cells["B1"] = "3"; cells["B2"] = "4" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(0, 0)
        model.extendTo(1, 1)
        settle()
        model.openTotals()
        settle()
        assertTrue(model.totalsOpen)
        assertEquals("A1:B2", model.totalsRange)
        fake.refuseNext["analysis.addTotal"] = "would_overwrite"
        fake.toolAnswers["analysis.addTotal"] = JSONObject().put("output", "A3:B3")
        model.addTotal(SheetTools.Total.SUM, SheetTools.Direction.COLUMNS)
        settle()
        assertFalse(model.totalsOpen)
        assertNotNull("Replace the data? waits", model.toolReplace)
        assertNull(model.toolRefusal)
        model.confirmToolReplace(true)
        settle()
        val sent = fake.sent("analysis.addTotal")
        assertEquals(2, sent.size)
        assertFalse(sent[0].has("overwrite"))
        assertJson("""{"range":"A1:B2","function":"sum","direction":"columns","overwrite":true}""", sent[1])
        assertEquals("the totals are selected", "A3:B3", model.selection.a1)
        assertNull(model.toolReplace)

        // Cancel drops the command; any other refusal shows by its reason.
        fake.refuseNext["analysis.addTotal"] = "would_overwrite"
        model.openTotals()
        settle()
        model.addTotal(SheetTools.Total.AVERAGE, SheetTools.Direction.ROWS)
        settle()
        model.confirmToolReplace(false)
        settle()
        assertEquals(3, fake.sent("analysis.addTotal").size)
        fake.refuseNext["analysis.addTotal"] = "no_numbers"
        model.openTotals()
        settle()
        model.addTotal(SheetTools.Total.COUNT, SheetTools.Direction.ROWS)
        settle()
        assertEquals(SheetTools.Refusal.NO_NUMBERS, model.toolRefusal?.refusal)
        assertNull(model.toolReplace)
    }

    @Test fun textToNumbersSaysHowManyCellsChanged() = runTest {
        val fake = FakeSheetsSession().apply { cells["A1"] = "12" }
        val model = opened(fake)
        model.load()
        settle()
        fake.toolAnswers["formulas.convertToNumber"] = JSONObject().put("converted", 3)
        model.convertToNumbers()
        settle()
        assertEquals(SheetsModel.ToolNote(R.string.sheets_tools_converted, 3), model.toolNote)
        assertEquals("A1", fake.sent("formulas.convertToNumber").single().getString("range"))
        fake.toolAnswers["formulas.convertToNumber"] = JSONObject().put("converted", 0)
        model.convertToNumbers()
        settle()
        assertEquals(SheetsModel.ToolNote(R.string.sheets_tools_no_text_numbers), model.toolNote)
    }

    @Test fun aTraceDrawsArrowsUntilTheNextEdit() = runTest {
        val fake = FakeSheetsSession().apply { cells["A1"] = "1"; cells["B1"] = "=A1" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(0, 1)
        settle()
        val before = fake.revision
        fake.toolAnswers["formulas.tracePrecedents"] = JSONArray().put(JSONObject().put("sheet", "Sheet1").put("range", "A1"))
            .put(JSONObject().put("sheet", "Other").put("range", "C3"))
        model.trace(SheetTools.Arrow.Kind.PRECEDENT)
        settle()
        assertEquals("B1", fake.sent("formulas.tracePrecedents").single().getString("cell"))
        assertEquals(listOf(SheetTools.Arrow(SheetRange(0, 0, 1, 1), 0, 1, SheetTools.Arrow.Kind.PRECEDENT)), model.traceArrows)
        assertEquals(SheetsModel.ToolNote(R.string.sheets_tools_other_sheets, 1), model.toolNote)
        assertEquals("a trace is a read", before, fake.revision)

        // An edit: the arrows were read for the old cells, so they go.
        model.perform(SheetAction.CLEAR)
        settle()
        assertTrue(model.traceArrows.isEmpty())

        // Nothing found: a note, and no arrows.
        model.toolNote = null
        fake.toolAnswers["formulas.traceDependents"] = JSONArray()
        model.trace(SheetTools.Arrow.Kind.DEPENDENT)
        settle()
        assertEquals(SheetsModel.ToolNote(R.string.sheets_tools_no_dependents), model.toolNote)
        assertTrue(model.traceArrows.isEmpty())

        // Trace Error names the cell the error starts in; Remove Arrows clears the grid and tells the engine.
        fake.toolAnswers["formulas.traceError"] = JSONObject().put("error", "#DIV/0!").put("source", JSONObject().put("sheet", "Sheet1").put("cell", "A1"))
            .put("arrows", JSONArray().put(JSONObject().put("from", JSONObject().put("sheet", "Sheet1").put("range", "A1"))
                .put("to", JSONObject().put("sheet", "Sheet1").put("cell", "B1")).put("kind", "error")))
        model.trace(SheetTools.Arrow.Kind.ERROR)
        settle()
        assertEquals(SheetTools.Arrow.Kind.ERROR, model.traceArrows.single().kind)
        assertEquals(SheetsModel.ToolNote(R.string.sheets_tools_error_starts, "A1"), model.toolNote)
        model.removeArrows()
        settle()
        assertNull(model.trace)
        assertEquals(1, fake.sent("formulas.removeArrows").size)

        // Go to Precedents selects the first block and says there are more.
        fake.toolAnswers["formulas.selectPrecedents"] = JSONObject().put("active", "A1").put("selection", "A1:A2,D4")
        model.goToTraced(SheetTools.Arrow.Kind.PRECEDENT)
        settle()
        assertEquals("A1:A2", model.selection.a1)
        assertEquals(SheetsModel.ToolNote(R.string.sheets_tools_first_of, 2), model.toolNote)
        fake.refuseNext["formulas.selectDependents"] = "no_cells"
        model.goToTraced(SheetTools.Arrow.Kind.DEPENDENT)
        settle()
        assertEquals(SheetTools.Refusal.NO_CELLS, model.toolRefusal?.refusal)
    }

    @Test fun pickFromListSearchesAndSetsTheCell() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        model.select(2, 1)
        settle()
        fake.toolAnswers["data.validationList"] = JSONObject().put("items", JSONArray().put("North").put("South")).put("truncated", false)
        model.openPickList()
        settle()
        assertEquals(SheetsModel.PickList(2, 1, 0, listOf("North", "South"), false), model.pickList)
        assertFalse(fake.sent("data.validationList").single().has("search"))
        fake.toolAnswers["data.validationList"] = JSONObject().put("items", JSONArray().put("South")).put("truncated", false)
        model.searchPickList(" so ")
        settle()
        assertEquals("so", fake.sent("data.validationList").last().getString("search"))
        assertEquals(listOf("South"), model.pickList?.items)
        model.pick("South")
        settle()
        assertNull(model.pickList)
        assertEquals("0!B3=South", fake.sets.single())

        fake.refuseNext["data.validationList"] = "no_list"
        model.openPickList()
        settle()
        assertNull(model.pickList)
        assertEquals(SheetTools.Refusal.NO_LIST, model.toolRefusal?.refusal)
    }

    @Test fun outlineMoveAndChartRangeSendTheirCommands() = runTest {
        val fake = FakeSheetsSession().apply { cells["B2"] = "1"; cells["C3"] = "2" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(1, 1)
        model.extendTo(2, 2)
        settle()
        model.group(SheetTools.Axis.ROWS)
        model.ungroup(SheetTools.Axis.COLS)
        model.setDetail(SheetTools.Axis.ROWS, false)
        model.setDetail(SheetTools.Axis.COLS, true)
        model.showLevel(SheetTools.Axis.ROWS, 2)
        model.setSummary(below = false)
        model.setSummary()
        settle()
        assertJson("""{"rows":"2:3"}""", fake.sent("data.group").single())
        assertJson("""{"cols":"B:C"}""", fake.sent("data.ungroup").single())
        assertJson("""{"rows":"2:3"}""", fake.sent("data.hideDetail").single())
        assertJson("""{"cols":"B:C"}""", fake.sent("data.showDetail").single())
        assertJson("""{"rows":2}""", fake.sent("data.showLevels").single())
        assertJson("""{"summaryBelow":false}""", fake.sent("data.outlineSettings").single())

        // Move mode: on until one move; the moved block is selected.
        model.openMove()
        settle()
        assertTrue(model.moveOpen)
        val source = model.moveSource
        assertEquals(SheetRange(1, 1, 2, 2), source)
        model.startMoving()
        assertTrue(model.moving)
        assertFalse(model.moveOpen)
        fake.toolAnswers["range.move"] = JSONObject().put("pasted", "E6:F7")
        model.moveCells(source, 5, 4)
        settle()
        assertFalse(model.moving)
        assertJson("""{"range":"B2:C3","to":"E6"}""", fake.sent("range.move").single())
        assertEquals("E6:F7", model.selection.a1)
        // Let go where it was: nothing is sent.
        model.startMoving()
        model.moveCells(SheetRange(5, 4, 2, 2), 5, 4)
        settle()
        assertEquals(1, fake.sent("range.move").size)
        assertFalse(model.moving)
        model.startMoving()
        model.escape()
        assertFalse("Escape leaves move mode", model.moving)
    }

    @Test fun solverSolvesSavesLoadsAndReports() = runTest {
        val fake = FakeSheetsSession().apply { cells["B10"] = "=B2+B3" }
        val model = opened(fake)
        model.load()
        settle()
        model.select(9, 1)
        settle()
        fake.toolAnswers["data.solver"] = JSONObject().put("model", JSONObject.NULL)
        model.openSolver()
        settle()
        assertEquals("no model on the sheet: the active cell is the objective", SheetTools.SolverModel(objective = "B10"), model.solver?.model)
        assertEquals("the open only reads", 0, fake.sent("data.solver").single().length())

        val form = SheetTools.SolverModel("B10", SheetTools.Goal.MAX, "", "B2:B3", listOf("B2 <= 4"), SheetTools.Method.SIMPLEX)
        fake.toolAnswers["data.solver"] = JSONObject().put("status", "optimal").put("objective", 9.0).put("changed", true)
        model.solve(form)
        settle()
        assertJson("""{"objective":"B10","goal":"max","variables":"B2:B3","constraints":["B2 <= 4"],"method":"simplex"}""", fake.sent("data.solver").last())
        assertEquals(SheetTools.SolverOutcome("optimal", 9.0, true), model.solver?.outcome)
        assertFalse(model.solver!!.busy)

        // A refusal shows in the form.
        fake.refuseNext["data.solver"] = "bad_model"
        model.solve(form)
        settle()
        assertTrue(model.solver!!.failed)
        assertEquals("refused: bad_model", model.solver!!.problem)
        assertNull(model.solver!!.outcome)

        // Save asks before it writes over data; Load fills the form; Reset empties it.
        fake.refuseNext["data.solverSaveModel"] = "would_overwrite"
        fake.toolAnswers["data.solverSaveModel"] = JSONObject().put("range", "Sheet1!\$H\$1:\$H\$5")
        model.saveSolverModel(" H1 ")
        settle()
        assertNotNull(model.toolReplace)
        model.confirmToolReplace(true)
        settle()
        assertJson("""{"to":"H1","overwrite":true}""", fake.sent("data.solverSaveModel").last())
        assertEquals(SheetsModel.ToolNote(R.string.sheets_solver_saved, "H1:H5"), model.solver?.note)
        fake.toolAnswers["data.solverLoadModel"] = JSONObject().put("model", JSONObject().put("objective", "Sheet1!\$C\$9").put("goal", "min")
            .put("variables", "Sheet1!\$C\$2:\$C\$4").put("constraints", JSONArray()).put("method", "grg"))
        val loaded = model.solver!!.loaded
        model.loadSolverModel("H1")
        settle()
        assertEquals(SheetTools.SolverModel("C9", SheetTools.Goal.MIN, "", "C2:C4"), model.solver?.model)
        assertEquals(loaded + 1, model.solver!!.loaded)
        model.resetSolver()
        settle()
        assertEquals(SheetTools.SolverModel(), model.solver?.model)
        assertEquals(1, fake.sent("data.solverReset").size)

        // The Answer Report is a new sheet, which shows; the form goes.
        fake.toolAnswers["data.solverReport"] = JSONObject().put("sheets", JSONArray().put("Answer Report 1"))
        model.solverReport()
        settle()
        assertNull(model.solver)
        assertEquals("Answer Report 1", model.shownSheet)
        assertJson("""{"reports":["answer"]}""", fake.sent("data.solverReport").single())
    }

    @Test fun showDetailsOpensTheNewSheetAndCanBeTurnedOff() = runTest {
        val pivot = JSONObject().put("id", 4).put("name", "PivotTable1").put("sheet", "Sheet1").put("anchor", "A3").put("range", "A3:C8")
            .put("source", "Sheet1!A1:B9").put("rows", JSONArray()).put("columns", JSONArray()).put("values", JSONArray()).put("filters", JSONArray())
        val fake = FakeSheetsSession().apply { cells["A3"] = "x"; pivotList = JSONArray().put(pivot) }
        val model = opened(fake)
        model.load()
        settle()
        model.select(4, 1)
        model.perform(SheetAction.CLEAR) // any change reads pivot.list again
        settle()
        assertNotNull(model.activePivot)
        assertTrue("Show Details is on unless the list says otherwise", model.activePivot!!.enableShowDetails)
        assertTrue(model.canShowPivotDetails)
        model.setPivotShowDetails(false)
        settle()
        assertJson("""{"pivot":"PivotTable1","enableShowDetails":false}""", fake.sent("pivot.options").single())

        fake.refuseNext["pivot.showDetails"] = "details_off"
        model.showPivotDetails()
        settle()
        assertEquals(SheetTools.Refusal.DETAILS_OFF, model.toolRefusal?.refusal)
        fake.toolAnswers["pivot.showDetails"] = JSONObject().put("sheet", "Sheet2").put("records", 3)
        model.showPivotDetails()
        settle()
        assertEquals("B5", fake.sent("pivot.showDetails").last().getString("cell"))
        assertEquals("the details sheet shows", "Sheet2", model.shownSheet)
        assertEquals(SheetPivots.list(JSONArray().put(JSONObject(pivot.toString()).put("enableShowDetails", false))).single().enableShowDetails, false)
    }
}
