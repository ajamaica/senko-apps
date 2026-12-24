package com.usesenko.app.office.sheets

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AlignHorizontalRight
import androidx.compose.material.icons.outlined.VerticalAlignBottom
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.FileDownload
import androidx.compose.material.icons.outlined.FileUpload
import androidx.compose.material.icons.outlined.Functions
import androidx.compose.material.icons.outlined.OpenWith
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.TouchApp
import androidx.compose.material.icons.outlined.UnfoldLess
import androidx.compose.material.icons.outlined.UnfoldMore
import androidx.compose.material.icons.outlined.Workspaces
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoChipRole
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import java.text.NumberFormat
import java.util.Locale

/*
 * The Analyze tools on the Sheets screen (GridCraft v0.20.0): Totals, Pick from List, a chart's Data Range, Move Cells,
 * Outline and Solver, with "Replace the data?" and a refusal by its reason. Each change goes through the model (U-3,
 * the lane, one undo step). iOS mirror: SheetsToolsUI.swift.
 */

/** Every Analyze dialog, and the prompts they share; the screen hosts it once. */
@Composable
internal fun SheetsToolsDialogs(model: SheetsModel) {
    if (model.totalsOpen) TotalsDialog(model)
    model.pickList?.let { PickListDialog(model, it) }
    if (model.chartRangeOpen) ChartRangeDialog(model)
    if (model.moveOpen) MoveDialog(model)
    if (model.outlineOpen) OutlineDialog(model)
    if (model.solver != null) SolverDialog(model)
    ToolPrompts(model)
}

/** A cell reference or range field: capitals, no suggestions, always left-to-right. */
// style: exception (Style composition: composes SenkoField; draws no control look of its own)
@Composable private fun ReferenceField(
    label: String, value: String, onChange: (String) -> Unit, tag: String, placeholder: String = "", capitals: Boolean = true,
    last: Boolean = false, onDone: () -> Unit = {},
) {
    SenkoField(label, value, onChange, placeholder = placeholder, textStyle = SenkoType.body.leftToRight(),
        keyboardOptions = KeyboardOptions(
            capitalization = if (capitals) KeyboardCapitalization.Characters else KeyboardCapitalization.None,
            autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii, imeAction = if (last) ImeAction.Done else ImeAction.Next,
        ),
        keyboardActions = KeyboardActions(onDone = { onDone() }),
        testTag = tag)
}

@Composable
private fun Heading(@StringRes text: Int) {
    Text(stringResource(text), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.semantics { heading() })
}

@Composable
private fun Note(text: String, tag: String? = null) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = if (tag != null) Modifier.testTag(tag) else Modifier)
}

/** "Replace the data?" for a tool that would write over cells holding data; and a refusal, by its reason. */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun ToolPrompts(model: SheetsModel) {
    if (model.toolReplace != null) {
        SenkoDialog(
            stringResource(R.string.sheets_tools_replace_title), stringResource(R.string.sheets_tools_replace_message),
            listOf(
                SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close) { model.confirmToolReplace(false) },
                SenkoDialogAction(stringResource(R.string.sheets_pivot_replace), Icons.Outlined.SwapHoriz, SenkoActionKind.Primary,
                    tag = "sheets.tools.replace.confirm") { model.confirmToolReplace(true) },
            ),
            onDismiss = { model.confirmToolReplace(false) },
            modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.tools.replace"),
        )
    }
    model.toolRefusal?.let { refusal ->
        val text = when (refusal.refusal) {
            SheetTools.Refusal.NO_NUMBERS -> stringResource(R.string.sheets_tools_no_numbers)
            SheetTools.Refusal.NO_LIST -> stringResource(R.string.sheets_tools_no_list)
            SheetTools.Refusal.NO_CELLS -> stringResource(R.string.sheets_tools_no_cells)
            SheetTools.Refusal.NO_VALUE_CELL -> stringResource(R.string.sheets_tools_no_value_cell)
            SheetTools.Refusal.DETAILS_OFF -> stringResource(R.string.sheets_tools_details_off)
            SheetTools.Refusal.REPLACE -> stringResource(R.string.sheets_tools_replace_message)
            SheetTools.Refusal.OTHER -> refusal.message.ifBlank { stringResource(R.string.sheets_error_action) }
        }
        SenkoDialog(
            stringResource(R.string.sheets_error_action), text,
            listOf(SenkoDialogAction(stringResource(R.string.sheets_ok), Icons.Outlined.Check, SenkoActionKind.Primary,
                tag = "sheets.tools.refused.ok") { model.toolRefusal = null }),
            onDismiss = { model.toolRefusal = null },
            modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.tools.refused"),
        )
    }
}

private val TOTALS = listOf(
    SheetTools.Total.SUM to R.string.sheets_pivot_sum,
    SheetTools.Total.AVERAGE to R.string.sheets_pivot_average,
    SheetTools.Total.COUNT to R.string.sheets_pivot_count,
    SheetTools.Total.MIN to R.string.sheets_pivot_min,
    SheetTools.Total.MAX to R.string.sheets_pivot_max,
    SheetTools.Total.PERCENT_TOTAL to R.string.sheets_totals_percent,
    SheetTools.Total.RUNNING_TOTAL to R.string.sheets_totals_running,
)

/** Totals…: each column or each row, and the function; a tap on a function writes the totals beside the block. */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog, SenkoSegmented and SenkoChoiceRow; draws no control look of its own)
@Composable private fun TotalsDialog(model: SheetsModel) {
    var direction by rememberSaveable { mutableStateOf(SheetTools.Direction.COLUMNS) }
    SenkoDialog(
        stringResource(R.string.sheets_totals_title), null,
        listOf(SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, tag = "sheets.totals.cancel") { model.totalsOpen = false }),
        onDismiss = { model.totalsOpen = false },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.totals"),
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Heading(R.string.sheets_totals_total)
            SenkoSegmented(
                listOf(SheetTools.Direction.COLUMNS to stringResource(R.string.sheets_totals_each_column),
                    SheetTools.Direction.ROWS to stringResource(R.string.sheets_totals_each_row)),
                direction, { direction = it }, optionTag = { "sheets.totals.direction.${it.id}" },
            )
            Note(stringResource(R.string.sheets_totals_adds, model.totalsRange))
            Heading(R.string.sheets_totals_function)
            for ((total, label) in TOTALS) {
                SenkoChoiceRow(stringResource(label), onClick = { model.addTotal(total, direction) },
                    modifier = Modifier.testTag("sheets.totals.${total.id}"), icon = Icons.Outlined.Functions)
            }
        }
    }
}

/** Pick from List…: the cell's list entries, searched by the engine; a tap puts one in the cell. */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog, SenkoSearchField and SenkoChoiceRow; draws no control look of its own)
@Composable private fun PickListDialog(model: SheetsModel, list: SheetsModel.PickList) {
    var search by rememberSaveable { mutableStateOf("") }
    SenkoDialog(
        stringResource(R.string.sheets_pick_title, cellName(list.row, list.col)), null,
        listOf(SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, tag = "sheets.pickList.cancel") { model.pickList = null }),
        onDismiss = { model.pickList = null },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.pickList"),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoSearchField(search, { search = it; model.searchPickList(it) }, stringResource(R.string.sheets_pick_search),
                testTag = "sheets.pickList.search")
            Column(Modifier.heightIn(max = 320.dp).verticalScroll(rememberScrollState())) {
                for ((i, item) in list.items.withIndex()) {
                    SenkoChoiceRow(item, onClick = { model.pick(item) }, modifier = Modifier.testTag("sheets.pickList.item.$i"), userContent = true)
                }
            }
            if (list.items.isEmpty()) Note(stringResource(R.string.sheets_pick_none), "sheets.pickList.empty")
            if (list.truncated) Note(stringResource(R.string.sheets_pick_long))
        }
    }
}

/** A chart's Data Range…: the block every series' values come from. */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog and SenkoField; draws no control look of its own)
@Composable private fun ChartRangeDialog(model: SheetsModel) {
    var range by rememberSaveable { mutableStateOf("") }
    val ready = SheetTools.range(range.trim().uppercase()) != null
    SenkoDialog(
        stringResource(R.string.sheets_chart_range_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close) { model.chartRangeOpen = false },
            SenkoDialogAction(stringResource(R.string.office_save), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = ready,
                tag = "sheets.chartRange.save") { model.setChartRange(range.uppercase()) },
        ),
        onDismiss = { model.chartRangeOpen = false },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.chartRange"),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            ReferenceField(stringResource(R.string.sheets_chart_range_title), range, { range = it }, "sheets.chartRange.field",
                placeholder = stringResource(R.string.sheets_chart_range_hint), last = true) { if (ready) model.setChartRange(range.uppercase()) }
            Note(stringResource(R.string.sheets_chart_range_note))
        }
    }
}

/** Move Cells…: a typed top-left cell, or Drag on the Sheet (move mode). */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog, SenkoField and SenkoActionButton; draws no control look of its own)
@Composable private fun MoveDialog(model: SheetsModel) {
    val source = remember { model.moveSource }
    var destination by rememberSaveable { mutableStateOf("") }
    val target = SheetTools.destination(destination)
    fun move() {
        target?.let { (r, c) -> model.moveCells(source, r, c) }
    }
    SenkoDialog(
        stringResource(R.string.sheets_move_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close) { model.moveOpen = false },
            SenkoDialogAction(stringResource(R.string.sheets_move_title), Icons.Outlined.OpenWith, SenkoActionKind.Primary, enabled = target != null,
                tag = "sheets.move.go", onClick = ::move),
        ),
        onDismiss = { model.moveOpen = false },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.move"),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            ReferenceField(stringResource(R.string.sheets_move_to), destination, { destination = it }, "sheets.move.field",
                placeholder = stringResource(R.string.sheets_move_hint), last = true, onDone = ::move)
            Note(stringResource(R.string.sheets_move_note, SheetSelection.a1(source)))
            SenkoActionButton(stringResource(R.string.sheets_move_drag), Icons.Outlined.TouchApp, model::startMoving,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, modifier = Modifier.testTag("sheets.move.drag"))
        }
    }
}

/** Outline…: group and ungroup the selection's rows or columns, hide and show their detail, the levels, the summary lines. */
@OptIn(ExperimentalComposeUiApi::class, ExperimentalLayoutApi::class)
// style: exception (Style composition: composes SenkoDialog, SenkoActionButtons and SenkoChips; draws no control look of its own)
@Composable private fun OutlineDialog(model: SheetsModel) {
    val outline = model.layout?.outline
    SenkoDialog(
        stringResource(R.string.sheets_outline_title), null,
        listOf(SenkoDialogAction(stringResource(R.string.office_done), Icons.Outlined.Check, SenkoActionKind.Primary, tag = "sheets.outline.done") { model.outlineOpen = false }),
        onDismiss = { model.outlineOpen = false },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.outline"),
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            for (axis in SheetTools.Axis.entries) {
                val rows = axis == SheetTools.Axis.ROWS
                Text(
                    if (rows) stringResource(R.string.sheets_outline_rows, model.selection.rowsSpec) else stringResource(R.string.sheets_outline_columns, model.selection.colsSpec),
                    style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.semantics { heading() },
                )
                FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    @Composable
                    fun action(@StringRes label: Int, icon: androidx.compose.ui.graphics.vector.ImageVector, tag: String, run: () -> Unit) {
                        SenkoActionButton(stringResource(label), icon, run, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                            enabled = model.editable, modifier = Modifier.testTag("sheets.outline.$tag.${axis.id}"))
                    }
                    action(R.string.sheets_outline_group, Icons.Outlined.Workspaces, "group") { model.group(axis) }
                    action(R.string.sheets_outline_ungroup, Icons.Outlined.GridView, "ungroup") { model.ungroup(axis) }
                    action(R.string.sheets_outline_hide, Icons.Outlined.UnfoldLess, "hide") { model.setDetail(axis, false) }
                    action(R.string.sheets_outline_show, Icons.Outlined.UnfoldMore, "show") { model.setDetail(axis, true) }
                }
                val levels = SheetTools.levels(if (rows) outline?.rows ?: 0 else outline?.cols ?: 0)
                if (levels.isNotEmpty()) {
                    Note(stringResource(R.string.sheets_outline_show_level))
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                        for (level in levels) {
                            val name = stringResource(R.string.sheets_outline_level, level)
                            SenkoChip(NumberFormat.getIntegerInstance(Locale.getDefault()).format(level), null, null, { model.showLevel(axis, level) },
                                Modifier.semantics { contentDescription = name }.testTag("sheets.outline.level.${axis.id}.$level"), value = true)
                        }
                    }
                }
            }
            if (outline != null) {
                Heading(R.string.sheets_outline_summary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    SenkoChip(stringResource(R.string.sheets_outline_summary_below), Icons.Outlined.VerticalAlignBottom, outline.summaryBelow, { model.setSummary(below = !outline.summaryBelow) },
                        Modifier.testTag("sheets.outline.summaryBelow"), role = SenkoChipRole.Switch)
                    SenkoChip(stringResource(R.string.sheets_outline_summary_right), Icons.Outlined.AlignHorizontalRight, outline.summaryRight, { model.setSummary(right = !outline.summaryRight) },
                        Modifier.testTag("sheets.outline.summaryRight"), role = SenkoChipRole.Switch)
                }
            }
        }
    }
}

private val GOALS = listOf(
    SheetTools.Goal.MAX to R.string.sheets_pivot_max,
    SheetTools.Goal.MIN to R.string.sheets_pivot_min,
    SheetTools.Goal.VALUE to R.string.sheets_solver_value_of,
)

private val METHODS = listOf(
    SheetTools.Method.GRG to R.string.sheets_solver_grg,
    SheetTools.Method.SIMPLEX to R.string.sheets_solver_simplex,
    SheetTools.Method.EVOLUTIONARY to R.string.sheets_solver_evolutionary,
)

@StringRes
private fun outcomeText(status: String): Int = when (status) {
    "optimal" -> R.string.sheets_solver_optimal
    "converged" -> R.string.sheets_solver_converged
    "cannotImprove" -> R.string.sheets_solver_cannot_improve
    "iterationLimit" -> R.string.sheets_solver_limit
    "infeasible" -> R.string.sheets_solver_infeasible
    "unbounded" -> R.string.sheets_solver_unbounded
    "notLinear" -> R.string.sheets_solver_not_linear
    else -> R.string.sheets_solver_finished
}

/**
 * Solver…: the objective cell and goal, the cells to change, the constraints and the method; Solve writes the solution
 * into the cells (one undo step). Then the Answer Report, and the model saved to, loaded from or reset on the sheet.
 */
@OptIn(ExperimentalComposeUiApi::class, ExperimentalLayoutApi::class)
// style: exception (Style composition: composes SenkoDialog, SenkoFields, SenkoSegmented, SenkoChips and SenkoActionButtons; draws no control look of its own)
@Composable private fun SolverDialog(model: SheetsModel) {
    val solver = model.solver ?: return
    var objective by remember { mutableStateOf(solver.model.objective) }
    var goal by remember { mutableStateOf(solver.model.goal) }
    var value by remember { mutableStateOf(solver.model.value) }
    var variables by remember { mutableStateOf(solver.model.variables) }
    var constraints by remember { mutableStateOf(solver.model.constraints) }
    var method by remember { mutableStateOf(solver.model.method) }
    var modelCell by rememberSaveable { mutableStateOf("") }
    // The engine gave a model (Load Model, Reset): the form takes it in.
    LaunchedEffect(solver.loaded) {
        if (solver.loaded > 0) {
            objective = solver.model.objective
            goal = solver.model.goal
            value = solver.model.value
            variables = solver.model.variables
            constraints = solver.model.constraints
            method = solver.model.method
        }
    }
    val form = SheetTools.SolverModel(objective, goal, value, variables, constraints, method)
    val cell = modelCell.trim().uppercase()
    val cellReady = SheetTools.destination(cell) != null
    SenkoDialog(
        stringResource(R.string.sheets_solver_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_dismiss), Icons.Outlined.Close, tag = "sheets.solver.close") { model.closeSolver() },
            SenkoDialogAction(stringResource(R.string.sheets_solver_solve), Icons.Outlined.PlayArrow, SenkoActionKind.Primary,
                enabled = form.isComplete && !solver.busy && model.editable, loading = solver.busy, tag = "sheets.solver.solve") { model.solve(form) },
        ),
        onDismiss = { model.closeSolver() },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.solver"),
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            ReferenceField(stringResource(R.string.sheets_solver_objective), objective, { objective = it }, "sheets.solver.objective",
                placeholder = stringResource(R.string.sheets_solver_objective_hint))
            Heading(R.string.sheets_solver_goal)
            SenkoSegmented(GOALS.map { (g, label) -> g to stringResource(label) }, goal, { goal = it }, optionTag = { "sheets.solver.goal.${it.id}" })
            if (goal == SheetTools.Goal.VALUE) {
                SenkoField(stringResource(R.string.sheets_solver_value), value, { value = it }, textStyle = SenkoType.body.leftToRight(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Next), testTag = "sheets.solver.value")
            }
            ReferenceField(stringResource(R.string.sheets_solver_variables), variables, { variables = it }, "sheets.solver.variables",
                placeholder = stringResource(R.string.sheets_solver_variables_hint))
            Heading(R.string.sheets_solver_constraints)
            for ((i, text) in constraints.withIndex()) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        ReferenceField(stringResource(R.string.sheets_solver_constraint), text,
                            { new -> constraints = constraints.toMutableList().also { it[i] = new } }, "sheets.solver.constraint.$i", capitals = false)
                    }
                    SenkoIconButton(Icons.Outlined.RemoveCircleOutline, stringResource(R.string.sheets_solver_remove_constraint),
                        { constraints = constraints.filterIndexed { j, _ -> j != i } }, selected = null,
                        modifier = Modifier.testTag("sheets.solver.removeConstraint.$i"))
                }
            }
            SenkoActionButton(stringResource(R.string.sheets_solver_add_constraint), Icons.Outlined.Add, { constraints = constraints + "" },
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, modifier = Modifier.testTag("sheets.solver.addConstraint"))
            Note(stringResource(R.string.sheets_solver_constraints_note))
            Heading(R.string.sheets_solver_method)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                for ((m, label) in METHODS) {
                    SenkoChip(stringResource(label), null, method == m, { method = m }, Modifier.testTag("sheets.solver.method.${m.id}"), value = true)
                }
            }
            solver.outcome?.let { outcome ->
                Text(stringResource(outcomeText(outcome.status)), style = MaterialTheme.typography.bodyMedium,
                    color = if (outcome.solved) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.error,
                    modifier = Modifier.testTag("sheets.solver.outcome"))
                outcome.objective?.let { number ->
                    val shown = NumberFormat.getNumberInstance(Locale.getDefault()).apply { maximumFractionDigits = 6 }.format(number)
                    Note(stringResource(R.string.sheets_solver_objective_value, shown), "sheets.solver.objectiveValue")
                }
                SenkoActionButton(stringResource(R.string.sheets_solver_report), Icons.Outlined.Description, model::solverReport,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = outcome.solved && !solver.busy,
                    modifier = Modifier.testTag("sheets.solver.report"))
            }
            if (solver.failed) {
                Text(solver.problem ?: stringResource(R.string.sheets_error_action), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.error, modifier = Modifier.testTag("sheets.solver.problem"))
            }
            Heading(R.string.sheets_solver_model)
            ReferenceField(stringResource(R.string.sheets_solver_model_cell_hint), modelCell, { modelCell = it }, "sheets.solver.modelCell", last = true)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoActionButton(stringResource(R.string.sheets_solver_save), Icons.Outlined.FileDownload, { model.saveSolverModel(cell) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = cellReady && !solver.busy,
                    modifier = Modifier.testTag("sheets.solver.save"))
                SenkoActionButton(stringResource(R.string.sheets_solver_load), Icons.Outlined.FileUpload, { model.loadSolverModel(cell) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = cellReady && !solver.busy,
                    modifier = Modifier.testTag("sheets.solver.load"))
                SenkoActionButton(stringResource(R.string.sheets_solver_reset), Icons.Outlined.RestartAlt, model::resetSolver,
                    kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact, enabled = !solver.busy,
                    modifier = Modifier.testTag("sheets.solver.reset"))
            }
            solver.note?.let { note ->
                Note(if (note.arg != null) stringResource(note.text, note.arg) else stringResource(note.text), "sheets.solver.note")
            }
        }
    }
}

/** Move mode's hint, with ✕ to leave it without moving. */
@Composable
internal fun MoveHint(model: SheetsModel) {
    val colors = MaterialTheme.colorScheme
    Surface(color = colors.surfaceContainerHigh, modifier = Modifier.fillMaxWidth().testTag("sheets.movehint")) {
        Row(Modifier.padding(start = SenkoSpace.s16, end = SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.sheets_move_drag_hint), style = MaterialTheme.typography.bodySmall, color = colors.onSurface, modifier = Modifier.weight(1f))
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_dismiss), model::endMoving, selected = null,
                modifier = Modifier.testTag("sheets.movehint.close"))
        }
    }
}
