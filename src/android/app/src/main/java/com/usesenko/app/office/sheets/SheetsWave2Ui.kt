package com.usesenko.app.office.sheets

import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.outlined.Functions
import androidx.compose.material.icons.outlined.GridOn
import androidx.compose.material.icons.automirrored.outlined.ListAlt
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoChipRole
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.Print
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.TableChart
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.InsertChart
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.Title
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import java.util.Locale
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuCheck
import com.usesenko.app.ui.theme.SenkoIconSize

/*
 * R5 wave 2 on the Sheets screen: the selected chart's menu, the chart type picker and Title dialog, the PivotTable
 * field panel and its prompts, and the PDF options. Each change goes through the model (U-3, the lane, one undo step).
 * iOS mirrors: SheetsChartsView.swift, SheetsPivotPanel.swift, SheetsPdfOptionsView.swift.
 */

/** The selected chart's commands, in the context menu (phones: its sheet; wide: the dropdown). */
@Composable
internal fun ChartMenuItems(model: SheetsModel, onDone: () -> Unit = {}) {
    @Composable
    fun item(@StringRes label: Int, tag: String, icon: androidx.compose.ui.graphics.vector.ImageVector, enabled: Boolean = model.editable, action: () -> Unit) {
        SenkoMenuItem(
            stringResource(label),
            onClick = { action(); onDone() },
            modifier = Modifier.testTag("sheets.chartmenu.$tag"),
            icon = icon,
            enabled = enabled,
        )
    }
    item(R.string.sheets_chart_change_type, "type", Icons.Outlined.InsertChart) { model.openChangeChartType() }
    item(R.string.sheets_chart_title, "title", Icons.Outlined.Title) { model.openChartTitle() }
    item(R.string.sheets_chart_data_range, "datarange", Icons.Outlined.GridOn, enabled = model.editable && model.commands.enabled("chart.setValuesRange")) {
        model.openChartRange()
    }
    item(R.string.sheets_chart_legend_on, "legendon", Icons.Outlined.Visibility) { model.menuOpen = false; model.setChartLegend(true) }
    item(R.string.sheets_chart_legend_off, "legendoff", Icons.Outlined.VisibilityOff) { model.menuOpen = false; model.setChartLegend(false) }
    // Only a chart whose source cells this session knows (it inserted it) can show them: the chart list has no range (R5 ruling).
    if (model.canShowChartData(model.selectedChart)) {
        item(R.string.sheets_chart_show_data, "showdata", Icons.Outlined.TableChart, enabled = true) {
            if (!model.showChartData()) model.alert = SheetsModel.Alert(R.string.sheets_chart_show_data, null, detailRes = R.string.sheets_chart_no_source)
        }
    }
    item(R.string.sheets_chart_delete, "delete", Icons.Outlined.DeleteOutline) { model.menuOpen = false; model.deleteChart() }
}

/**
 * A chart type's name in the user's language, by type and subtype (R5 wave 3); the engine's English label only for a type
 * the app has no name for.
 */
@Composable
internal fun chartChoiceName(type: SheetChartTypes.Type): String = when (type.key) {
    "column/" -> stringResource(R.string.sheets_chart_type_column)
    "bar/" -> stringResource(R.string.sheets_chart_type_bar)
    "column/stacked" -> stringResource(R.string.sheets_chart_type_column_stacked)
    "bar/stacked" -> stringResource(R.string.sheets_chart_type_bar_stacked)
    "line/" -> stringResource(R.string.sheets_chart_type_line)
    "line/markers" -> stringResource(R.string.sheets_chart_type_line_markers)
    "pie/" -> stringResource(R.string.sheets_chart_type_pie)
    "doughnut/" -> stringResource(R.string.sheets_chart_type_doughnut)
    "area/" -> stringResource(R.string.sheets_chart_type_area)
    "scatter/" -> stringResource(R.string.sheets_chart_type_scatter)
    "radar/" -> stringResource(R.string.sheets_chart_type_radar)
    else -> type.label ?: type.type
}

/** Insert › Chart's or Change Type's picker: one row per type, the engine's recommendations first. */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog and SenkoChoiceRow; draws no control look of its own)
@Composable internal fun ChartTypeDialog(model: SheetsModel) {
    val (mode, choices) = model.chartPicker ?: return
    SenkoDialog(
        stringResource(if (mode == SheetsModel.ChartPicker.INSERT) R.string.sheets_insert_chart_title else R.string.sheets_chart_change_type), null,
        listOf(SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close) { model.chartPicker = null }),
        onDismiss = { model.chartPicker = null },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.charttype"),
    ) {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            for ((i, choice) in choices.withIndex()) {
                // An action row: the tap inserts (or changes to) this type and closes; a button, not a choice.
                SenkoChoiceRow(chartChoiceName(choice), onClick = {
                    model.chartPicker = null
                    if (mode == SheetsModel.ChartPicker.INSERT) model.insertChart(choice) else model.setChartType(choice)
                }, modifier = Modifier.testTag("sheets.charttype.$i"), icon = Icons.Outlined.InsertChart)
            }
        }
    }
}

/** Title…: the chart's title, prefilled; empty removes it (`chart.set {title: ""}`). */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog and SenkoField; draws no control look of its own)
@Composable internal fun ChartTitleDialog(model: SheetsModel) {
    if (!model.chartTitleOpen) return
    var text by rememberSaveable { mutableStateOf(model.selectedChartInfo?.title.orEmpty()) }
    fun save() {
        model.chartTitleOpen = false
        model.setChartTitle(text)
    }
    SenkoDialog(
        stringResource(R.string.sheets_chart_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close) { model.chartTitleOpen = false },
            SenkoDialogAction(stringResource(R.string.sheets_rename_save), Icons.Outlined.Check, SenkoActionKind.Primary, tag = "sheets.charttitle.save", onClick = ::save),
        ),
        onDismiss = { model.chartTitleOpen = false },
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.charttitle"),
    ) {
        SenkoField(stringResource(R.string.sheets_chart_title_field), text, { text = it },
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { save() }),
            testTag = "sheets.charttitle.field")
    }
}

// PivotTables

private val AREAS = listOf(
    SheetPivots.Area.ROWS to R.string.sheets_pivot_rows,
    SheetPivots.Area.COLUMNS to R.string.sheets_pivot_columns,
    SheetPivots.Area.VALUES to R.string.sheets_pivot_values,
    SheetPivots.Area.FILTERS to R.string.sheets_pivot_filters,
)

private val FUNCS = listOf(
    SheetPivots.Func.SUM to R.string.sheets_pivot_sum,
    SheetPivots.Func.COUNT to R.string.sheets_pivot_count,
    SheetPivots.Func.AVERAGE to R.string.sheets_pivot_average,
    SheetPivots.Func.MIN to R.string.sheets_pivot_min,
    SheetPivots.Func.MAX to R.string.sheets_pivot_max,
    SheetPivots.Func.PRODUCT to R.string.sheets_pivot_product,
    SheetPivots.Func.COUNT_NUMBERS to R.string.sheets_pivot_count_numbers,
    SheetPivots.Func.STD_DEV to R.string.sheets_pivot_std_dev,
    SheetPivots.Func.STD_DEV_P to R.string.sheets_pivot_std_dev_p,
    SheetPivots.Func.VAR to R.string.sheets_pivot_var,
    SheetPivots.Func.VAR_P to R.string.sheets_pivot_var_p,
)

/**
 * The PivotTable field panel's content: the source fields, each with the area it is in (a tap adds it to Rows, or to
 * Values when it holds numbers; its menu picks the area), the four areas with each field's remove, move up and down,
 * and each value's aggregation; then Refresh, Change Source (the selection) and Remove.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun PivotPanelContent(model: SheetsModel, onClose: () -> Unit, modifier: Modifier = Modifier) {
    val pivot = model.activePivot
    LaunchedEffect(pivot?.name, pivot?.range) { if (pivot != null) model.loadPivotFields() }
    val colors = MaterialTheme.colorScheme
    Column(modifier.testTag("sheets.pivot.panel")) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                pivot?.name ?: stringResource(R.string.sheets_pivot_fields),
                style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f).semantics { heading() },
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_dismiss), onClose, selected = null, modifier = Modifier.testTag("sheets.pivot.close"))
        }
        if (pivot == null) {
            Text(stringResource(R.string.sheets_pivot_select), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant,
                modifier = Modifier.padding(16.dp))
            return@Column
        }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SectionLabel(R.string.sheets_pivot_source_fields)
            for (field in model.pivotFields) {
                var menu by remember { mutableStateOf(false) }
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(enabled = model.editable) {
                        if (field.areas.isEmpty()) {
                            model.addPivotField(field.name, if (field.numeric && !field.date) SheetPivots.Area.VALUES else SheetPivots.Area.ROWS)
                        } else {
                            menu = true
                        }
                    }.testTag("sheets.pivot.field.${field.name}"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(if (field.areas.isNotEmpty()) Icons.Outlined.Check else Icons.Outlined.Edit, null,
                        tint = if (field.areas.isNotEmpty()) colors.primary else colors.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
                    Spacer(Modifier.width(12.dp))
                    Text(field.name, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    SenkoIconButton(Icons.Outlined.Edit, stringResource(R.string.sheets_pivot_add_to, field.name), { menu = true }, selected = null,
                        enabled = model.editable, modifier = Modifier.testTag("sheets.pivot.field.${field.name}.menu"))
                    SenkoMenu(menu, { menu = false }, minWidth = MENU_MIN_WIDTH, alignEnd = true) {
                        for ((area, label) in AREAS) {
                            SenkoMenuItem(
                                stringResource(label),
                                onClick = { menu = false; model.addPivotField(field.name, area) },
                                modifier = Modifier.testTag("sheets.pivot.field.${field.name}.to.${area.id}"),
                            )
                        }
                        if (field.areas.isNotEmpty()) {
                            SenkoMenuDivider()
                            SenkoMenuItem(
                                stringResource(R.string.sheets_pivot_remove_field),
                                onClick = { menu = false; model.removePivotField(field.name, null) },
                                modifier = Modifier.testTag("sheets.pivot.field.${field.name}.remove"),
                            )
                        }
                    }
                }
            }
            for ((area, label) in AREAS) {
                SectionLabel(label)
                val names = pivot.fields(area)
                if (names.isEmpty()) Text(stringResource(R.string.sheets_pivot_empty_area), color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
                for ((i, name) in names.withIndex()) {
                    AreaRow(model, pivot, area, name, i, names.size)
                }
            }
            HorizontalDivider(Modifier.padding(vertical = 4.dp))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SenkoActionButton(stringResource(R.string.sheets_pivot_refresh), Icons.Outlined.Refresh, model::refreshPivot,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = model.editable, modifier = Modifier.testTag("sheets.pivot.refresh"))
                SenkoActionButton(stringResource(R.string.sheets_pivot_change_source), Icons.Outlined.TableChart,
                    { model.changePivotSource(SheetSelection.a1(model.selection.commandRange(model.layout?.used)).let { "${model.shownSheet?.let { s -> quote(s) + "!" } ?: ""}$it" }) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = model.editable && !model.selection.isSingleCell,
                    modifier = Modifier.testTag("sheets.pivot.source"))
                SenkoActionButton(stringResource(R.string.sheets_pivot_remove), Icons.Outlined.DeleteOutline, model::deletePivot,
                    kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact, enabled = model.editable, modifier = Modifier.testTag("sheets.pivot.delete"))
            }
            // Show Details (GridCraft v0.20.0): the source rows behind the selected value, on a new sheet.
            HorizontalDivider(Modifier.padding(vertical = 4.dp))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SenkoActionButton(stringResource(R.string.sheets_pivot_show_details), Icons.AutoMirrored.Outlined.ListAlt, model::showPivotDetails,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = model.canShowPivotDetails && pivot.enableShowDetails,
                    modifier = Modifier.testTag("sheets.pivot.showDetails"))
                SenkoChip(stringResource(R.string.sheets_pivot_allow_details), Icons.Outlined.Checklist, pivot.enableShowDetails,
                    { if (model.editable) model.setPivotShowDetails(!pivot.enableShowDetails) }, Modifier.testTag("sheets.pivot.allowDetails"), role = SenkoChipRole.Switch)
            }
            Text(stringResource(R.string.sheets_pivot_details_note), color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        }
    }
}

/** A sheet name as a reference takes it: quoted when it needs to be. */
private fun quote(sheet: String): String = if (sheet.all { it.isLetterOrDigit() || it == '_' }) sheet else "'" + sheet.replace("'", "''") + "'"

@Composable
private fun SectionLabel(@StringRes label: Int) {
    Text(stringResource(label), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = 8.dp).semantics { heading() })
}

/** One field in an area: move up and down, its aggregation (values), remove. */
@Composable
private fun AreaRow(model: SheetsModel, pivot: SheetPivots.Pivot, area: SheetPivots.Area, name: String, index: Int, count: Int) {
    var funcs by remember { mutableStateOf(false) }
    val value = if (area == SheetPivots.Area.VALUES) pivot.values.getOrNull(index) else null
    // A value field is moved by its caption ("Sum of Sales", "Sum of Sales2"): unique, where its source field may be in Values twice.
    val field = name
    Surface(color = MaterialTheme.colorScheme.surfaceContainerHigh, shape = MaterialTheme.shapes.small, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.heightIn(min = 48.dp).padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(name, modifier = Modifier.weight(1f).testTag("sheets.pivot.${area.id}.$index"), maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (value != null) {
                Box {
                    // Every function GridCraft has is named; one this app doesn't know shows GridCraft's own id.
                    val known = SheetPivots.func(value.func)?.let { f -> FUNCS.first { it.first == f }.second }
                    SenkoActionButton(if (known != null) stringResource(known) else value.func, Icons.Outlined.Functions, { funcs = true },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = model.editable, singleLine = true,
                        modifier = Modifier.testTag("sheets.pivot.values.$index.func"))
                    SenkoMenu(funcs, { funcs = false }, minWidth = MENU_MIN_WIDTH) {
                        for ((func, label) in FUNCS) {
                            SenkoMenuItem(
                                stringResource(label),
                                onClick = { funcs = false; model.setPivotAggregation(value.name, func) },
                                modifier = Modifier.testTag("sheets.pivot.values.$index.func.${func.id}"),
                                selected = func.id.equals(value.func, ignoreCase = true),
                                check = SenkoMenuCheck.Trailing,
                            )
                        }
                    }
                }
            }
            SenkoIconButton(Icons.Outlined.ArrowUpward, stringResource(R.string.sheets_pivot_move_up, name),
                { model.movePivotField(field, area, area, index - 1) }, selected = null, enabled = model.editable && index > 0)
            SenkoIconButton(Icons.Outlined.ArrowDownward, stringResource(R.string.sheets_pivot_move_down, name),
                { model.movePivotField(field, area, area, index + 1) }, selected = null, enabled = model.editable && index < count - 1)
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.sheets_pivot_remove_named, name), { model.removePivotField(field, area) },
                selected = null, enabled = model.editable, modifier = Modifier.testTag("sheets.pivot.${area.id}.$index.remove"))
        }
    }
}

/** Phones: the field panel as a bottom sheet. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
internal fun PivotPanelSheet(model: SheetsModel, onTop: (Float) -> Unit) {
    ModalBottomSheet(
        onDismissRequest = { model.pivotPanelOpen = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        scrimColor = LocalSenkoPalette.current.scrim,
        modifier = Modifier.semantics { testTagsAsResourceId = true },
        dragHandle = { SheetHandle(onTop) },
    ) {
        PivotPanelContent(model, onClose = { model.pivotPanelOpen = false }, modifier = Modifier.navigationBarsPadding())
    }
}

/** "Replace the data?" for a PivotTable report that would cover cells holding data; and a refusal, by its reason. */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun PivotDialogs(model: SheetsModel) {
    if (model.pivotReplace != null) {
        SenkoDialog(
            stringResource(R.string.sheets_pivot_replace_title), stringResource(R.string.sheets_pivot_replace_message),
            listOf(
                SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close) { model.confirmPivotReplace(false) },
                SenkoDialogAction(stringResource(R.string.sheets_pivot_replace), Icons.Outlined.SwapHoriz, SenkoActionKind.Primary,
                    tag = "sheets.pivot.replace.confirm") { model.confirmPivotReplace(true) },
            ),
            onDismiss = { model.confirmPivotReplace(false) },
            modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.pivot.replace"),
        )
    }
    model.pivotRefusal?.let { refusal ->
        val text = when (refusal.refusal) {
            SheetPivots.Refusal.NO_ROOM -> stringResource(R.string.sheets_pivot_no_room)
            SheetPivots.Refusal.NO_SOURCE -> stringResource(R.string.sheets_pivot_no_source)
            SheetPivots.Refusal.TOO_LARGE -> stringResource(R.string.sheets_pivot_too_large)
            SheetPivots.Refusal.GONE -> stringResource(R.string.sheets_pivot_gone)
            SheetPivots.Refusal.BAD_FIELD -> stringResource(R.string.sheets_pivot_bad_field)
            SheetPivots.Refusal.TOO_MANY_FIELDS -> stringResource(R.string.sheets_pivot_too_many_fields)
            SheetPivots.Refusal.PROTECTED -> stringResource(R.string.sheets_pivot_protected)
            SheetPivots.Refusal.REPLACE, SheetPivots.Refusal.OTHER -> refusal.message.ifBlank { stringResource(R.string.sheets_error_action) }
        }
        SenkoDialog(
            stringResource(R.string.sheets_pivot_refused_title), text,
            listOf(SenkoDialogAction(stringResource(R.string.sheets_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { model.pivotRefusal = null }),
            onDismiss = { model.pivotRefusal = null },
            modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.pivot.refused"),
        )
    }
}

// PDF options

/**
 * Export as PDF's and Print's options: the whole workbook or this sheet (or the selection, when there is one), fit to
 * the page or its width, the orientation, and the paper (Letter or A4, defaulting to the region's).
 */
@OptIn(ExperimentalComposeUiApi::class, ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
// style: exception (Style composition: composes SenkoDialog, SenkoChoiceRow and SenkoSegmented; draws no control look of its own)
@Composable internal fun PdfOptionsDialog(model: SheetsModel, print: Boolean, onDismiss: () -> Unit, onGo: (SheetPdfOptions) -> Unit) {
    var scope by rememberSaveable { mutableStateOf(SheetPdfOptions.Scope.WORKBOOK) }
    var fit by rememberSaveable { mutableStateOf(SheetPdfOptions.Fit.PAGE) }
    var orientation by rememberSaveable { mutableStateOf(SheetPdfOptions.Orientation.PORTRAIT) }
    var paper by rememberSaveable { mutableStateOf(SheetPdfOptions.defaultPaper(Locale.getDefault())) }
    val scopes = listOfNotNull(
        SheetPdfOptions.Scope.WORKBOOK to R.string.sheets_pdf_workbook,
        SheetPdfOptions.Scope.SHEET to R.string.sheets_pdf_sheet,
        (SheetPdfOptions.Scope.SELECTION to R.string.sheets_pdf_selection).takeIf { model.hasRangeSelection },
    )
    SenkoDialog(
        stringResource(if (print) R.string.sheets_print else R.string.sheets_export_pdf), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(if (print) R.string.sheets_print else R.string.sheets_pdf_export),
                if (print) Icons.Outlined.Print else Icons.Outlined.PictureAsPdf, SenkoActionKind.Primary, tag = "sheets.pdf.go") {
                onGo(SheetPdfOptions(scope, fit, orientation, paper))
            },
        ),
        onDismiss = onDismiss,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.pdf"),
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
            SectionLabel(R.string.sheets_pdf_what)
            Column(Modifier.selectableGroup()) {
                for ((value, label) in scopes) {
                    SenkoChoiceRow(stringResource(label), scope == value, { scope = value },
                        Modifier.testTag("sheets.pdf.scope.${value.name.lowercase()}"))
                }
            }
            SectionLabel(R.string.sheets_pdf_fit)
            Segments(listOf(SheetPdfOptions.Fit.PAGE to R.string.sheets_pdf_fit_page, SheetPdfOptions.Fit.WIDTH to R.string.sheets_pdf_fit_width), fit, "fit") { fit = it }
            SectionLabel(R.string.sheets_pdf_orientation)
            Segments(listOf(SheetPdfOptions.Orientation.PORTRAIT to R.string.sheets_pdf_portrait, SheetPdfOptions.Orientation.LANDSCAPE to R.string.sheets_pdf_landscape),
                orientation, "orientation") { orientation = it }
            SectionLabel(R.string.sheets_pdf_paper)
            Segments(listOf(SheetPdfOptions.Paper.LETTER to R.string.sheets_pdf_letter, SheetPdfOptions.Paper.A4 to R.string.sheets_pdf_a4), paper, "paper") { paper = it }
        }
    }
}

@Composable
private fun <T : Enum<T>> Segments(choices: List<Pair<T, Int>>, selected: T, tag: String, onPick: (T) -> Unit) =
    SenkoSegmented(choices.map { (value, label) -> value to stringResource(label) }, selected, onPick,
        optionTag = { "sheets.pdf.$tag.${it.name.lowercase()}" })
