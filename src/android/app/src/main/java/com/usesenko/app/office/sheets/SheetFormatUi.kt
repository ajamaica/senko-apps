package com.usesenko.app.office.sheets

import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoAskButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialogMetrics
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuToolButton
import com.usesenko.app.ui.components.SenkoPanelHeader
import com.usesenko.app.ui.components.SenkoToolRow
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import androidx.compose.material.icons.outlined.Functions
import androidx.compose.material.icons.outlined.Pin
import androidx.compose.material.icons.automirrored.outlined.CallMerge
import androidx.compose.material.icons.automirrored.outlined.CallSplit
import androidx.compose.material.icons.outlined.MyLocation
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.LayersClear
import androidx.compose.material.icons.outlined.AccountTree
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.OpenWith
import androidx.compose.material.icons.outlined.Calculate
import androidx.compose.material.icons.outlined.Close
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material.icons.outlined.FormatAlignLeft
import androidx.compose.material.icons.outlined.FormatAlignRight
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.automirrored.outlined.WrapText
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material.icons.outlined.FilterList
// direction: absolute (fill toward the next column; the sheet grid stays left-to-right)
import androidx.compose.material.icons.outlined.KeyboardDoubleArrowRight
import androidx.compose.material.icons.outlined.LinearScale
import androidx.compose.material.icons.outlined.InsertChart
import androidx.compose.material.icons.outlined.PivotTableChart
import androidx.compose.material.icons.outlined.SettingsEthernet
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.TableRows
import androidx.compose.material.icons.outlined.UnfoldMore
import androidx.compose.material.icons.outlined.ViewColumn
import com.usesenko.app.office.editor.OfficeRibbonTabs
import com.usesenko.app.office.editor.TableButton
import androidx.compose.material.icons.outlined.BorderAll
import androidx.compose.material.icons.outlined.BorderBottom
import androidx.compose.material.icons.outlined.BorderClear
import androidx.compose.material.icons.outlined.BorderLeft
import androidx.compose.material.icons.outlined.BorderOuter
import androidx.compose.material.icons.outlined.BorderRight
import androidx.compose.material.icons.outlined.BorderTop
import androidx.compose.material.icons.outlined.CallMerge
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentCut
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.ContentPasteGo
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.FormatAlignCenter
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatClear
import androidx.compose.material.icons.outlined.FormatColorFill
import androidx.compose.material.icons.outlined.FormatColorText
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material.icons.outlined.Height
import androidx.compose.material.icons.outlined.KeyboardDoubleArrowDown
import androidx.compose.material.icons.outlined.Numbers
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.VerticalAlignBottom
import androidx.compose.material.icons.outlined.VerticalAlignCenter
import androidx.compose.material.icons.outlined.VerticalAlignTop
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.office.editor.FontMenu
import com.usesenko.app.office.editor.FormatButton
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.ui.components.SenkoMenuField
import com.usesenko.app.office.editor.OfficeFormatChoices
import com.usesenko.app.office.editor.OfficeFormatPalette
import com.usesenko.app.office.editor.OfficeRibbonRow
import com.usesenko.app.office.editor.RibbonEntry
import com.usesenko.app.office.editor.SizeField
import com.usesenko.app.office.editor.SizeStepper
import com.usesenko.app.office.editor.SwatchRow
import com.usesenko.app.office.editor.Swatches
import com.usesenko.app.office.editor.hand
import java.util.Locale
import kotlin.math.roundToInt
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuCheck

/**
 * The shared Office format controls in the Sheets screen's theme (light and dark): Docs' components read their
 * colours from [LocalOfficeFormatPalette]. The accent is Ember, lighter on dark so an active toggle stays readable.
 */
@Composable
internal fun sheetsFormatPalette(): OfficeFormatPalette = com.usesenko.app.office.editor.officeFormatPalette()

/** `RRGGBB` as an opaque ARGB colour, for the swatches. */
private fun swatch(rgb: String): Int? = rgb.toIntOrNull(16)?.let { it or (0xFF shl 24) }

/** Fill colours with their names (SheetFormats.FILLS); null is No Fill. */
private val FILL_CHOICES: List<Pair<Int, String?>> = listOf(
    R.string.office_color_none to null, R.string.office_color_yellow to "FFFF00", R.string.sheets_fill_peach to "FCE4D6",
    R.string.sheets_fill_light_green to "E2EFDA", R.string.sheets_fill_light_blue to "DDEBF7", R.string.sheets_fill_lavender to "EDE7F6",
    R.string.sheets_fill_light_gray to "D9D9D9", R.string.office_color_red to "C00000", R.string.office_color_blue to "4472C4",
)

private class BorderChoice(val border: SheetFormats.Border, val icon: ImageVector, @StringRes val label: Int)

private val BORDERS = listOf(
    BorderChoice(SheetFormats.Border.ALL, Icons.Outlined.BorderAll, R.string.sheets_border_all),
    BorderChoice(SheetFormats.Border.OUTSIDE, Icons.Outlined.BorderOuter, R.string.sheets_border_outside),
    BorderChoice(SheetFormats.Border.NONE, Icons.Outlined.BorderClear, R.string.sheets_border_none),
    BorderChoice(SheetFormats.Border.BOTTOM, Icons.Outlined.BorderBottom, R.string.sheets_border_bottom),
    BorderChoice(SheetFormats.Border.TOP, Icons.Outlined.BorderTop, R.string.sheets_border_top),
    BorderChoice(SheetFormats.Border.LEFT, Icons.Outlined.BorderLeft, R.string.sheets_border_left),
    BorderChoice(SheetFormats.Border.RIGHT, Icons.Outlined.BorderRight, R.string.sheets_border_right),
)

private class AlignChoice(val align: SheetFormats.Align, val icon: ImageVector, @StringRes val label: Int)

private val ALIGNS = listOf(
    // direction: absolute ("Align left" is the paragraph's or cell's physical alignment; documents keep their own direction)
    AlignChoice(SheetFormats.Align.LEFT, Icons.Outlined.FormatAlignLeft, R.string.office_align_left),
    AlignChoice(SheetFormats.Align.CENTER, Icons.Outlined.FormatAlignCenter, R.string.office_align_center),
    AlignChoice(SheetFormats.Align.RIGHT, Icons.Outlined.FormatAlignRight, R.string.office_align_right),
    AlignChoice(SheetFormats.Align.TOP, Icons.Outlined.VerticalAlignTop, R.string.sheets_align_top),
    AlignChoice(SheetFormats.Align.MIDDLE, Icons.Outlined.VerticalAlignCenter, R.string.sheets_align_middle),
    AlignChoice(SheetFormats.Align.BOTTOM, Icons.Outlined.VerticalAlignBottom, R.string.sheets_align_bottom),
)

private class ToggleChoice(val toggle: SheetFormats.Toggle, val icon: ImageVector, @StringRes val label: Int, val tag: String)

private val TOGGLES = listOf(
    ToggleChoice(SheetFormats.Toggle.BOLD, Icons.Outlined.FormatBold, R.string.office_bold, "bold"),
    ToggleChoice(SheetFormats.Toggle.ITALIC, Icons.Outlined.FormatItalic, R.string.office_italic, "italic"),
    ToggleChoice(SheetFormats.Toggle.UNDERLINE, Icons.Outlined.FormatUnderlined, R.string.office_underline, "underline"),
    ToggleChoice(SheetFormats.Toggle.STRIKE, Icons.Outlined.FormatStrikethrough, R.string.office_strike, "strike"),
)

@StringRes
internal fun categoryLabel(category: SheetNumberFormats.Category): Int = when (category) {
    SheetNumberFormats.Category.GENERAL -> R.string.sheets_number_general
    SheetNumberFormats.Category.NUMBER -> R.string.sheets_number_number
    SheetNumberFormats.Category.CURRENCY -> R.string.sheets_number_currency
    SheetNumberFormats.Category.ACCOUNTING -> R.string.sheets_number_accounting
    SheetNumberFormats.Category.PERCENT -> R.string.sheets_number_percent
    SheetNumberFormats.Category.DATE -> R.string.sheets_number_date
    SheetNumberFormats.Category.TIME -> R.string.sheets_number_time
    SheetNumberFormats.Category.TEXT -> R.string.sheets_number_text
    SheetNumberFormats.Category.CUSTOM -> R.string.sheets_number_custom
}

/** The sheet's three tabs: Text, Cell and Number. */
private val FORMAT_TABS = listOf(
    R.string.sheets_format_text to "sheets.format.tab.text",
    R.string.sheets_format_cell to "sheets.format.tab.cell",
    R.string.sheets_format_number to "sheets.format.tab.number",
)

/**
 * Phones (R3 Part 2): the format sheet, after Docs' OfficeFormatSheet: a modal bottom sheet with a light scrim, the
 * tabs (Text, Cell, Number) beside Undo, Redo and Close, over the open tab. Each control runs one command on the
 * selection through the model (the U-3 check, the lane, one undo step). [onTop] gets where the sheet starts on screen,
 * so the grid keeps the selection above it.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
internal fun SheetFormatSheet(model: SheetsModel, onTop: (Float) -> Unit) {
    val palette = sheetsFormatPalette()
    ModalBottomSheet(
        onDismissRequest = { model.formatOpen = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
        contentColor = palette.ink,
        scrimColor = LocalSenkoPalette.current.scrim,
        // The sheet is a window of its own: its tags are exposed there too.
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.format.sheet"),
        dragHandle = { SheetHandle(onTop) },
    ) {
        CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink) {
            var tab by rememberSaveable { mutableIntStateOf(0) }
            // The tabs scroll within at most about half the window, so the grid and its selection stay in view above.
            val maxContent = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() } * FORMAT_CONTENT_SHARE
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).imePadding()) {
                FormatHeader(model, tab) { tab = it }
                Spacer(Modifier.size(12.dp))
                Column(
                    Modifier.heightIn(max = maxContent).verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = 24.dp),
                ) {
                    when (tab) {
                        0 -> TextTab(model)
                        1 -> CellTab(model)
                        else -> NumberTab(model)
                    }
                }
            }
        }
    }
}

/** The share of the window's height the format sheet's tab content may take before it scrolls. */
private const val FORMAT_CONTENT_SHARE = 0.5f

@Composable
private fun FormatHeader(model: SheetsModel, tab: Int, onTab: (Int) -> Unit) {
    SenkoPanelHeader(tab, onTab, FORMAT_TABS.map { stringResource(it.first) to it.second }, "sheets.format.tab", 360.dp) {
        SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.sheets_undo), model::undo, selected = null,
            enabled = model.undoEnabled, modifier = Modifier.hand().testTag("sheets.format.undo"))
        SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.sheets_redo), model::redo, selected = null,
            enabled = model.redoEnabled, modifier = Modifier.hand().testTag("sheets.format.redo"))
        SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.office_close), { model.formatOpen = false }, selected = null,
            modifier = Modifier.hand().testTag("sheets.format.close"))
    }
}

/** A small label over a group of controls. */
@Composable
private fun GroupLabel(@StringRes text: Int) {
    Text(stringResource(text), color = MaterialTheme.colorScheme.onSurfaceVariant, style = SenkoType.footnote)
}

/** Whether the format [tool]'s command is enabled now (SS_COMMANDS) on an editable file. */
private fun SheetsModel.can(tool: SheetRibbon.Tool): Boolean = SheetRibbon.enabled(tool, commands, editable)

private fun SheetsModel.can(command: String): Boolean = SheetRibbon.enabled(command, commands, editable)

/** Text: the font and size, bold, italic, underline, strikethrough, and the text colour. */
@Composable
private fun TextTab(model: SheetsModel) {
    val format = model.format
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            FontMenu(format.font ?: model.layout?.fontFamily, { model.setFont(it) }, Modifier.weight(1f), tag = "sheets.format.font",
                enabled = model.can("home.fontName"))
            SizeStepper(fontPoints(model), { model.setFontSize(it?.toDouble()) }, tag = "sheets.format.size", enabled = model.can("home.fontSize"))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (t in TOGGLES) {
                FormatButton(t.icon, t.label, "sheets.format.${t.tag}", t.toggle.isOn(format), enabled = model.can(t.toggle.command)) { model.toggle(t.toggle) }
            }
        }
        SwatchRow(R.string.office_font_color, "sheets.format.color", OfficeFormatChoices.COLORS, format.color, ::swatch, model.can("home.fontColor")) {
            model.setFontColor(it)
        }
    }
}

/** The active cell's font size in whole points (the workbook's default when the cell has none). */
private fun fontPoints(model: SheetsModel): Int? = (model.format.size ?: model.layout?.fontSize)?.roundToInt()

/** Cell: fill and borders, alignment and wrap, merge, and the row height and column width. */
@Composable
private fun CellTab(model: SheetsModel) {
    val format = model.format
    var sizing by remember { mutableStateOf<SizeKind?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        SwatchRow(R.string.sheets_fill_color, "sheets.format.fill", FILL_CHOICES, format.fill, ::swatch, model.can("home.fillColor")) { model.setFill(it) }
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            GroupLabel(R.string.sheets_borders)
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (b in BORDERS) {
                    FormatButton(b.icon, b.label, "sheets.format.border.${b.border.preset}", null, enabled = model.can("home.borders")) { model.setBorders(b.border) }
                }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            GroupLabel(R.string.sheets_alignment)
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                for ((i, a) in ALIGNS.withIndex()) {
                    if (i == 3) Spacer(Modifier.width(8.dp))
                    FormatButton(a.icon, a.label, "sheets.format.align.${a.align.name.lowercase()}", a.align.isOn(format), enabled = model.can(a.align.command)) {
                        model.align(a.align)
                    }
                }
                Spacer(Modifier.width(8.dp))
                FormatButton(Icons.AutoMirrored.Outlined.WrapText, R.string.sheets_wrap, "sheets.format.wrap", format.wrap, enabled = model.can("home.wrapText")) {
                    model.toggle(SheetFormats.Toggle.WRAP)
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            LabeledButton(Icons.Outlined.CallMerge, R.string.sheets_merge, "sheets.format.merge", model.canMerge && model.can("home.mergeCells"), Modifier.weight(1f)) {
                model.merge()
            }
            LabeledButton(Icons.Outlined.BorderClear, R.string.sheets_unmerge, "sheets.format.unmerge", model.canUnmerge && model.can("home.unmergeCells"), Modifier.weight(1f)) {
                model.unmerge()
            }
        }
        SizeRow(R.string.sheets_row_height, R.string.sheets_row_smaller, R.string.sheets_row_larger, model.rowHeightPoints, "sheets.format.rowheight", model.can("home.rowHeight"),
            onStep = { model.setRowHeight((model.rowHeightPoints + it).coerceIn(SheetFormats.ROW_POINTS)) }) { sizing = SizeKind.ROW }
        SizeRow(R.string.sheets_column_width, R.string.sheets_column_smaller, R.string.sheets_column_larger, model.columnWidthPoints, "sheets.format.columnwidth", model.can("home.columnWidth"),
            onStep = { model.setColumnWidth((model.columnWidthPoints + it).coerceIn(SheetFormats.COLUMN_POINTS)) }) { sizing = SizeKind.COLUMN }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            LabeledButton(Icons.Outlined.Height, R.string.sheets_autofit_rows, "sheets.format.autofitrows", model.can("home.autofitRowHeight"), Modifier.weight(1f)) {
                model.autofitRows()
            }
            LabeledButton(Icons.Outlined.Height, R.string.sheets_autofit_columns, "sheets.format.autofitcolumns", model.can("home.autofitColumnWidth"), Modifier.weight(1f)) {
                model.autofitColumns()
            }
        }
    }
    sizing?.let { kind -> SizeDialog(model, kind) { sizing = null } }
}

internal enum class SizeKind { ROW, COLUMN }

/** "Row Height   − [15 pt] +": the steppers move 1 pt; the value opens a field for any size. */
@Composable
private fun SizeRow(
    @StringRes label: Int, @StringRes smaller: Int, @StringRes larger: Int, points: Double, tag: String, enabled: Boolean,
    onStep: (Double) -> Unit, onEdit: () -> Unit,
) {
    val palette = LocalOfficeFormatPalette.current
    val name = stringResource(label)
    Row(Modifier.fillMaxWidth().testTag(tag), verticalAlignment = Alignment.CenterVertically) {
        Text(name, color = palette.ink, modifier = Modifier.weight(1f))
        FormatButton(Icons.Outlined.Remove, smaller, "$tag.smaller", null, enabled = enabled && points > 0) { onStep(-1.0) }
        Spacer(Modifier.width(6.dp))
        val value = stringResource(R.string.sheets_points, pointsText(points))
        SenkoMenuField(value, Modifier.widthIn(min = 92.dp).semantics { contentDescription = "$name, $value" }.testTag("$tag.value"), fitText = true) {
            if (enabled) onEdit()
        }
        Spacer(Modifier.width(6.dp))
        FormatButton(Icons.Outlined.Add, larger, "$tag.larger", null, enabled = enabled) { onStep(1.0) }
    }
}

/** Points as the UI shows them: "15", "15.75". */
internal fun pointsText(points: Double): String {
    val rounded = Math.round(points * 100) / 100.0
    return if (rounded == Math.floor(rounded)) rounded.toLong().toString() else String.format(Locale.getDefault(), "%.2f", rounded).trimEnd('0')
}

/** Number: each category with its example from the active cell; Custom with its code field. */
@Composable
private fun NumberTab(model: SheetsModel) {
    val palette = LocalOfficeFormatPalette.current
    val money = model.money
    val current = SheetNumberFormats.category(model.format.numberCode, money)
    var customOpen by remember { mutableStateOf(false) }
    LaunchedEffect(model.row, model.col, model.cellValue, model.format.numberCode) { model.loadExamples() }
    Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        for (category in SheetNumberFormats.Category.entries) {
            val selected = current == category
            val example = model.numberExamples[category]
            Row(
                Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(SenkoRadius.md))
                    .background(if (selected) palette.accent.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
                    .selectable(selected = selected, enabled = model.can("home.numberFormat"), role = Role.RadioButton) {
                        if (category == SheetNumberFormats.Category.CUSTOM) customOpen = true else model.setNumberFormat(category)
                    }.hand()
                    .padding(horizontal = 12.dp)
                    .testTag("sheets.format.number.${category.tag}"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(stringResource(categoryLabel(category)), color = if (selected) palette.accent else palette.ink, modifier = Modifier.weight(1f))
                if (example != null) {
                    Text(example, color = palette.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 180.dp).testTag("sheets.format.number.${category.tag}.example"))
                }
                if (selected) Icon(Icons.Outlined.Check, null, tint = palette.accent, modifier = Modifier.padding(start = 8.dp))
            }
        }
        if (customOpen || current == SheetNumberFormats.Category.CUSTOM) {
            Spacer(Modifier.size(8.dp))
            CustomCodeField(model, Modifier.fillMaxWidth())
        }
    }
}

/**
 * Custom's code field: the active cell's code to start with; Apply sends it as typed ([onApply] runs first); a refusal
 * shows under it, whenever it comes (the field tells the model it is on screen).
 */
// style: exception (Style composition: composes SenkoField and SenkoActionButton; draws no control look of its own)
@Composable private fun CustomCodeField(model: SheetsModel, modifier: Modifier, onApply: () -> Unit = {}) {
    var code by remember(model.format.numberCode) { mutableStateOf(model.format.numberCode) }
    val error = model.customError
    // R5 wave 2: the refusal's reason as the app's own words, else the engine's.
    val reasonText = SheetNumberFormats.refusal(model.customReason)?.let { stringResource(it) }
    DisposableEffect(model) {
        model.customField(shown = true)
        onDispose { model.customField(shown = false) }
    }
    fun apply() {
        if (code.isBlank()) return
        onApply()
        model.setNumberFormat(SheetNumberFormats.Category.CUSTOM, code)
    }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        Column {
            SenkoField(stringResource(R.string.sheets_number_code), code, { code = it; model.clearCustomError() },
                isError = error != null,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done, autoCorrectEnabled = false),
                keyboardActions = KeyboardActions(onDone = { apply() }),
                testTag = "sheets.format.custom.field")
            error?.let { message ->
                SheetsFieldError(reasonText ?: message.ifBlank { stringResource(R.string.sheets_number_refused) }, "sheets.format.custom.error")
            }
        }
        SenkoActionButton(stringResource(R.string.sheets_number_apply), Icons.Outlined.Check, ::apply, kind = SenkoActionKind.Secondary,
            size = SenkoActionSize.Compact, enabled = code.isNotBlank() && model.can("home.numberFormat"),
            modifier = Modifier.align(Alignment.End).testTag("sheets.format.custom.apply"))
    }
}

/** An icon and a label on a 48 dp tool row (Merge, Auto-fit). */
// style: exception (Style composition: composes SenkoToolRow; draws no control look of its own)
@Composable private fun LabeledButton(icon: ImageVector, @StringRes label: Int, tag: String, enabled: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) =
    SenkoToolRow(icon, stringResource(label), onClick, modifier.testTag(tag), enabled = enabled, compact = true)

/** Row Height… / Column Width…: a size in points, checked here (0–409 pt rows, 0–1,790 pt columns). */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog and SenkoField; draws no control look of its own)
@Composable internal fun SizeDialog(model: SheetsModel, kind: SizeKind, onDismiss: () -> Unit) {
    val current = if (kind == SizeKind.ROW) model.rowHeightPoints else model.columnWidthPoints
    val range = if (kind == SizeKind.ROW) SheetFormats.ROW_POINTS else SheetFormats.COLUMN_POINTS
    var text by remember { mutableStateOf(pointsText(current)) }
    var invalid by remember { mutableStateOf(false) }
    val title = stringResource(if (kind == SizeKind.ROW) R.string.sheets_row_height else R.string.sheets_column_width)
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    fun apply() {
        val points = SheetFormats.parsePoints(text, range)
        if (points == null) {
            invalid = true
            return
        }
        if (kind == SizeKind.ROW) model.setRowHeight(points) else model.setColumnWidth(points)
        onDismiss()
    }
    SenkoDialog(
        title, null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.sheets_size_apply), Icons.Outlined.Check, SenkoActionKind.Primary, tag = "sheets.size.apply", onClick = ::apply),
        ),
        onDismiss = onDismiss,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.size"),
    ) {
        Column {
            // The unit is the field's own trailing text ("pt"), as the old field's suffix.
            SenkoField(stringResource(R.string.sheets_size_points_label, title), text, { text = it; invalid = false },
                isError = invalid, textStyle = SenkoType.body.leftToRight(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { apply() }),
                modifier = Modifier.focusRequester(focus), testTag = "sheets.size.field",
                trailing = {
                    Text(stringResource(R.string.sheets_points_unit), color = MaterialTheme.colorScheme.onSurfaceVariant, style = SenkoType.body,
                        modifier = Modifier.padding(end = SenkoSpace.s14))
                })
            if (invalid) SheetsFieldError(stringResource(R.string.sheets_size_invalid, range.endInclusive.toInt()), "sheets.size.error")
        }
    }
}

/** "Merging keeps only the upper-left value.": Merge or Cancel (GridCraft would drop the others without asking). */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog; draws no control look of its own)
@Composable internal fun MergeDialog(model: SheetsModel) {
    SenkoDialog(
        stringResource(R.string.sheets_merge_title), stringResource(R.string.sheets_merge_message),
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, tag = "sheets.merge.cancel", onClick = model::cancelMerge),
            SenkoDialogAction(stringResource(R.string.sheets_merge_confirm), Icons.Outlined.CallMerge, SenkoActionKind.Primary,
                tag = "sheets.merge.confirm", onClick = model::confirmMerge),
        ),
        onDismiss = model::cancelMerge,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.merge"),
    )
}

/**
 * The ribbon's Custom…: the code field in a dialog. It closes when GridCraft took the code (the model's count of
 * taken codes moved past the one at Apply, which the model keeps, so a configuration change in between loses
 * nothing), after the U-3 prompt and a busy lane alike; a refusal stays under the field, and Cancel on the prompt
 * leaves the dialog open (review I1, re-review minor 3).
 */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoDialog and the custom code field; draws no control look of its own)
@Composable private fun CustomFormatDialog(model: SheetsModel, onDismiss: () -> Unit) {
    LaunchedEffect(model.customDone) {
        if (model.customDone) {
            model.customAwaiting = null
            onDismiss()
        }
    }
    val close = { model.customAwaiting = null; onDismiss() }
    SenkoDialog(
        stringResource(R.string.sheets_number_custom), null,
        listOf(SenkoDialogAction(stringResource(R.string.office_close), Icons.Outlined.Close, onClick = close)),
        onDismiss = close,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.custom"),
    ) {
        CustomCodeField(model, Modifier.widthIn(min = SenkoDialogMetrics.fieldMinWidth)) { model.customAwaiting = model.customApplied }
    }
}

// The ribbon

/**
 * One item of a ribbon control's menu. [checked] (a format the active cell has, R5): null for a command; true or false
 * for a toggle or a choice, shown with a tick and an accent and read as on or off.
 */
private class MenuEntry(
    @StringRes val label: Int, val tag: String, val enabled: Boolean, val icon: ImageVector? = null, val checked: Boolean? = null, val action: () -> Unit,
)

/**
 * A ribbon control that opens a menu: its icon and ▾, [SheetRibbon.MENU] wide (its label is what TalkBack reads, as
 * Docs' swatch buttons do); disabled when no item of it is. Each item is enabled by its own command. [on] (R5): one
 * of its toggles is on for the active cell (underline or strikethrough, wrap), so the button shows Docs' on state, a
 * tinted field and an accent icon, and reads "On"; inside, each toggle shows its own state ([MenuEntry.checked]).
 */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoMenuToolButton and SenkoMenu; draws no control look of its own)
@Composable private fun RibbonMenu(icon: ImageVector, @StringRes label: Int, tag: String, enabled: Boolean, entries: List<MenuEntry>, on: Boolean = false) {
    val palette = LocalOfficeFormatPalette.current
    var open by remember { mutableStateOf(false) }
    val text = stringResource(label)
    val expanded = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
    val state = if (on) stringResource(R.string.office_toggle_on) + ", " + expanded else expanded
    val active = on && enabled
    Box {
        SenkoMenuToolButton(icon, text, state, { open = true }, Modifier.height(SenkoControl.hitArea).width(SheetRibbon.MENU.dp).testTag(tag),
            on = active, enabled = enabled)
        SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("$tag.menu"), minWidth = MENU_MIN_WIDTH) {
            for (entry in entries) {
                val itemState = entry.checked?.let { stringResource(if (it) R.string.office_toggle_on else R.string.office_toggle_off) }
                SenkoMenuItem(
                    stringResource(entry.label),
                    onClick = { open = false; entry.action() },
                    modifier = Modifier.hand()
                        .then(if (itemState != null) Modifier.semantics { stateDescription = itemState } else Modifier)
                        .testTag("$tag.${entry.tag}"),
                    icon = entry.icon,
                    enabled = entry.enabled,
                    selected = entry.checked,
                    check = SenkoMenuCheck.Highlight,
                )
            }
        }
    }
}

/** The ribbon's tabs: Home, Cells, Data and Analyze. */
private val RIBBON_TABS = listOf(
    R.string.sheets_tab_home to "sheets.ribbon.tab.home",
    R.string.sheets_tab_cells to "sheets.ribbon.tab.cells",
    R.string.sheets_tab_data to "sheets.ribbon.tab.data",
    R.string.sheets_tab_analyze to "sheets.ribbon.tab.analyze",
)

/**
 * Wide windows (R3 Part 2; tabs by the user's decision of 2026-10-13): Docs' ribbon, its tabs ([OfficeRibbonTabs])
 * over the open tab's row ([OfficeRibbonRow]), above the grid. Home holds Clipboard, Font, Alignment and Number;
 * Cells inserts and deletes rows, columns and sheets and sizes them; Data sorts, filters, fills and clears. The open
 * tab is remembered per window, as Docs' is. Groups collapse into More through OfficeRibbonFit, below 884 dp. Every
 * control runs its command on the selection and is disabled while that command isn't enabled in `SS_COMMANDS`.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun SheetsRibbon(model: SheetsModel, tab: SheetRibbon.Tab, onTab: (SheetRibbon.Tab) -> Unit, modifier: Modifier = Modifier, askWorking: Boolean = false) {
    val palette = sheetsFormatPalette()
    var sizing by rememberSaveable { mutableStateOf<SizeKind?>(null) }
    var custom by rememberSaveable { mutableStateOf(false) }
    var deleting by rememberSaveable { mutableStateOf(false) }
    CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink) {
        Surface(color = palette.surface, modifier = modifier.fillMaxWidth().testTag("sheets.ribbon")) {
            Column {
                // R4: Ask Senko on Home's tab row, at its end. Home's row already fills the open Fold (884 dp), so
                // the button sits beside the tabs rather than in the row, where it would push a group into More.
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OfficeRibbonTabs(tab.ordinal, { onTab(SheetRibbon.Tab.entries[it]) }, RIBBON_TABS, groupTag = "sheets.ribbon.tab")
                    Spacer(Modifier.weight(1f))
                    if (tab == SheetRibbon.Tab.HOME) {
                        // The panel minimized while Senko works: a ring turns around the mark.
                        val ask = stringResource(R.string.sheets_ask)
                        SenkoAskButton(ask, { model.requestAsk(withSelection = false) }, label = ask, enabled = model.canAsk, working = askWorking,
                            modifier = Modifier.padding(end = 8.dp).askSenkoWorkingState(askWorking).testTag("sheets.ribbon.ask"))
                    }
                }
                val groups = SheetRibbon.TABS.getValue(tab).map { (_, tools) ->
                    tools.map { tool ->
                        RibbonEntry(tool.tag) {
                            RibbonTool(model, tool, onSize = { sizing = it }, onCustom = { model.resetCustom(); custom = true },
                                onDeleteSheet = { model.ask { deleting = true } })
                        }
                    }
                }
                // Large text: the row grows, so two-line labels keep their room (Docs' row is 56 dp).
                val rowHeight = if (LocalDensity.current.fontScale > 1.1f) 64.dp else 56.dp
                OfficeRibbonRow(groups, Modifier.fillMaxWidth().height(rowHeight), moreTag = "sheets.ribbon.more")
                HorizontalDivider(color = palette.rule)
            }
        }
    }
    sizing?.let { kind -> SizeDialog(model, kind) { sizing = null } }
    if (custom) CustomFormatDialog(model) { custom = false }
    if (deleting) DeleteSheetDialog(model, model.sheet) { deleting = false }
}

/** The phone shell's tools sheets (the bottom tool bar's Cells, Data and Insert; iOS twin `SheetsToolsSheet`). */
internal enum class SheetsToolsKind(val tag: String, val title: Int) {
    CELLS("cells", R.string.sheets_tab_cells), DATA("data", R.string.sheets_tab_data), INSERT("insert", R.string.sheets_short_insert);

    /** Data also holds the Analyze tab's groups, under their own heading (the bottom bar has no room for a fifth button). */
    val more: List<List<SheetRibbon.Tool>> get() =
        if (this == DATA) SheetRibbon.TABS.getValue(SheetRibbon.Tab.ANALYZE).map { it.second } else emptyList()

    /** The ribbon tab's groups; Insert gathers the inserts from Cells and Data. */
    val groups: List<List<SheetRibbon.Tool>> get() = when (this) {
        CELLS -> SheetRibbon.TABS.getValue(SheetRibbon.Tab.CELLS).map { it.second }
        DATA -> SheetRibbon.TABS.getValue(SheetRibbon.Tab.DATA).map { it.second }.filter { it != listOf(SheetRibbon.Tool.INSERT) }
        INSERT -> listOf(listOf(SheetRibbon.Tool.INSERT_ROWS, SheetRibbon.Tool.INSERT_COLUMNS), listOf(SheetRibbon.Tool.INSERT_SHEET),
            listOf(SheetRibbon.Tool.INSERT))
    }
}

/** One of the phone shell's tools sheets: the ribbon's controls for [kind], group by group, over the grid. */
@OptIn(ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
internal fun SheetsToolsSheet(model: SheetsModel, kind: SheetsToolsKind, onTop: (Float) -> Unit, onDismiss: () -> Unit) {
    val palette = sheetsFormatPalette()
    var sizing by rememberSaveable { mutableStateOf<SizeKind?>(null) }
    var custom by rememberSaveable { mutableStateOf(false) }
    var deleting by rememberSaveable { mutableStateOf(false) }
    val rowHeight = if (LocalDensity.current.fontScale > 1.1f) 64.dp else 56.dp
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
        contentColor = palette.ink,
        scrimColor = LocalSenkoPalette.current.scrim,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.tools.${kind.tag}"),
        dragHandle = { SheetHandle(onTop) },
    ) {
        CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding().padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(stringResource(kind.title), style = SenkoType.emphasis(SenkoType.headline), color = palette.ink,
                    modifier = Modifier.semantics { heading() })
                @Composable
                fun groups(list: List<List<SheetRibbon.Tool>>) = list.forEach { tools ->
                    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        tools.forEach { tool ->
                            // The ribbon row's height: its tools fill their row's height, which a sheet leaves unbounded.
                            Box(Modifier.height(rowHeight), contentAlignment = Alignment.Center) {
                                RibbonTool(model, tool, onSize = { sizing = it }, onCustom = { model.resetCustom(); custom = true },
                                    onDeleteSheet = { model.ask { deleting = true } }, onDone = onDismiss)
                            }
                        }
                    }
                }
                groups(kind.groups)
                if (kind.more.isNotEmpty()) {
                    Text(stringResource(R.string.sheets_tab_analyze), style = SenkoType.emphasis(SenkoType.headline), color = palette.ink,
                        modifier = Modifier.semantics { heading() }.testTag("sheets.tools.analyze"))
                    groups(kind.more)
                }
            }
        }
    }
    sizing?.let { size -> SizeDialog(model, size) { sizing = null } }
    if (custom) CustomFormatDialog(model) { custom = false }
    if (deleting) DeleteSheetDialog(model, model.sheet) { deleting = false }
}

/** A Cells or Data control: Docs' table button (its icon over a short label), [SheetRibbon.LABELLED] wide. */
@Composable
private fun Labelled(icon: ImageVector, @StringRes label: Int, @StringRes description: Int, tag: String, enabled: Boolean, onClick: () -> Unit) {
    TableButton(icon, label, description, tag, enabled, Modifier.width(SheetRibbon.LABELLED.dp), alignTop = true, onClick = onClick)
}

@Composable
private fun RibbonTool(
    model: SheetsModel, tool: SheetRibbon.Tool, onSize: (SizeKind) -> Unit, onCustom: () -> Unit, onDeleteSheet: () -> Unit,
    /** Phones: an Analyze tool that opens a dialog or draws on the grid closes the tools sheet first. */
    onDone: () -> Unit = {},
) {
    val format = model.format
    val enabled = model.can(tool)
    val tag = "sheets.ribbon.${tool.tag}"
    when (tool) {
        SheetRibbon.Tool.CUT -> FormatButton(Icons.Outlined.ContentCut, R.string.sheets_menu_cut, tag, null, filled = false, enabled = enabled) { model.perform(SheetAction.CUT) }
        SheetRibbon.Tool.COPY -> FormatButton(Icons.Outlined.ContentCopy, R.string.sheets_menu_copy, tag, null, filled = false, enabled = enabled) { model.perform(SheetAction.COPY) }
        SheetRibbon.Tool.PASTE -> RibbonMenu(Icons.Outlined.ContentPaste, R.string.sheets_menu_paste, tag,
            (model.can("edit.paste") && model.clipboardHasText) || model.can("edit.pasteSpecial"), listOf(
            MenuEntry(R.string.sheets_menu_paste, "paste", model.can("edit.paste") && model.clipboardHasText, Icons.Outlined.ContentPaste) {
                model.perform(SheetAction.PASTE)
            },
            MenuEntry(R.string.sheets_menu_paste_values, "values", model.can("edit.pasteSpecial"), Icons.Outlined.ContentPasteGo) {
                model.perform(SheetAction.PASTE_VALUES)
            },
        ))
        // The fields grow with their text from their minimum widths, so "Calibri" and "11" are never cut.
        SheetRibbon.Tool.FONT -> FontMenu(format.font ?: model.layout?.fontFamily, { model.setFont(it) }, Modifier.widthIn(min = SheetRibbon.FONT_FIELD.dp),
            fitText = true, tag = tag, enabled = enabled)
        SheetRibbon.Tool.SIZE -> SizeField(fontPoints(model), { model.setFontSize(it?.toDouble()) }, Modifier.widthIn(min = SheetRibbon.SIZE_FIELD.dp),
            fitText = true, tag = tag, enabled = enabled, numberOnly = true)
        SheetRibbon.Tool.BOLD, SheetRibbon.Tool.ITALIC -> {
            val t = TOGGLES.first { it.tag == tool.tag }
            FormatButton(t.icon, t.label, tag, t.toggle.isOn(format), filled = false, enabled = enabled) { model.toggle(t.toggle) }
        }
        SheetRibbon.Tool.UNDERLINE -> RibbonMenu(
            if (format.strike && !format.underline) Icons.Outlined.FormatStrikethrough else Icons.Outlined.FormatUnderlined, R.string.office_underline, tag, enabled,
            TOGGLES.filter { it.toggle == SheetFormats.Toggle.UNDERLINE || it.toggle == SheetFormats.Toggle.STRIKE }.map { t ->
                MenuEntry(t.label, t.tag, model.can(t.toggle.command), t.icon, checked = t.toggle.isOn(format)) { model.toggle(t.toggle) }
            },
            on = SheetRibbon.underlineOn(format),
        )
        SheetRibbon.Tool.FONT_COLOR -> Swatches(true, R.string.office_font_color, tag, Icons.Outlined.FormatColorText, OfficeFormatChoices.COLORS, format.color, ::swatch, enabled) {
            model.setFontColor(it)
        }
        SheetRibbon.Tool.FILL_COLOR -> Swatches(true, R.string.sheets_fill_color, tag, Icons.Outlined.FormatColorFill, FILL_CHOICES, format.fill, ::swatch, enabled) {
            model.setFill(it)
        }
        SheetRibbon.Tool.BORDERS -> RibbonMenu(Icons.Outlined.BorderAll, R.string.sheets_borders, tag, enabled,
            BORDERS.map { b -> MenuEntry(b.label, b.border.preset, enabled, b.icon) { model.setBorders(b.border) } })
        SheetRibbon.Tool.ALIGN -> {
            // The menu's icon is the active cell's horizontal alignment; the items tick what the cell has.
            val current = ALIGNS.take(3).firstOrNull { it.align.isOn(format) } ?: ALIGNS.first()
            RibbonMenu(current.icon, R.string.sheets_alignment, tag, enabled, ALIGNS.map { a ->
                MenuEntry(a.label, a.align.name.lowercase(), model.can(a.align.command), a.icon, checked = a.align.isOn(format)) {
                    model.align(a.align)
                }
            } + MenuEntry(R.string.sheets_wrap, "wrap", model.can("home.wrapText"), Icons.AutoMirrored.Outlined.WrapText, checked = format.wrap) {
                model.toggle(SheetFormats.Toggle.WRAP)
            }, on = SheetRibbon.alignOn(format))
        }
        SheetRibbon.Tool.MERGE -> RibbonMenu(Icons.Outlined.CallMerge, R.string.sheets_merge, tag, enabled, listOf(
            MenuEntry(R.string.sheets_merge, "merge", model.canMerge && model.can("home.mergeCells")) { model.merge() },
            MenuEntry(R.string.sheets_unmerge, "unmerge", model.canUnmerge && model.can("home.unmergeCells")) { model.unmerge() },
        ))
        SheetRibbon.Tool.NUMBER_FORMAT -> NumberFormatMenu(model, tag, enabled, onCustom)
        SheetRibbon.Tool.INSERT_ROWS -> Labelled(Icons.Outlined.BorderTop, R.string.sheets_short_insert_rows, R.string.sheets_menu_insert_rows, tag, enabled) {
            model.perform(SheetAction.INSERT_ROWS)
        }
        SheetRibbon.Tool.DELETE_ROWS -> Labelled(Icons.Outlined.TableRows, R.string.sheets_menu_delete_rows, R.string.sheets_menu_delete_rows, tag, enabled) {
            model.perform(SheetAction.DELETE_ROWS)
        }
        SheetRibbon.Tool.INSERT_COLUMNS -> Labelled(Icons.Outlined.BorderLeft, R.string.sheets_short_insert_columns, R.string.sheets_menu_insert_columns, tag, enabled) {
            model.perform(SheetAction.INSERT_COLUMNS)
        }
        SheetRibbon.Tool.DELETE_COLUMNS -> Labelled(Icons.Outlined.ViewColumn, R.string.sheets_menu_delete_columns, R.string.sheets_menu_delete_columns, tag, enabled) {
            model.perform(SheetAction.DELETE_COLUMNS)
        }
        SheetRibbon.Tool.INSERT_SHEET -> Labelled(Icons.Outlined.Add, R.string.sheets_short_insert_sheet, R.string.sheets_short_insert_sheet, tag,
            enabled && SheetTabRules.canAdd(model.csv, model.editable)) { model.addSheet() }
        SheetRibbon.Tool.DELETE_SHEET -> Labelled(Icons.Outlined.DeleteOutline, R.string.sheets_short_delete_sheet, R.string.sheets_short_delete_sheet, tag,
            enabled && SheetTabRules.menu(model.sheets, model.sheet, model.csv, model.editable).delete) { onDeleteSheet() }
        SheetRibbon.Tool.ROW_HEIGHT -> Labelled(Icons.Outlined.Height, R.string.sheets_row_height, R.string.sheets_row_height, tag, enabled) { onSize(SizeKind.ROW) }
        SheetRibbon.Tool.COLUMN_WIDTH -> Labelled(Icons.Outlined.SwapHoriz, R.string.sheets_column_width, R.string.sheets_column_width, tag, enabled) {
            onSize(SizeKind.COLUMN)
        }
        SheetRibbon.Tool.AUTOFIT_ROWS -> Labelled(Icons.Outlined.UnfoldMore, R.string.sheets_short_fit_rows, R.string.sheets_autofit_rows, tag, enabled) {
            model.autofitRows()
        }
        SheetRibbon.Tool.AUTOFIT_COLUMNS -> Labelled(Icons.Outlined.SettingsEthernet, R.string.sheets_short_fit_columns, R.string.sheets_autofit_columns, tag, enabled) {
            model.autofitColumns()
        }
        SheetRibbon.Tool.SORT_ASCENDING -> Labelled(Icons.Outlined.ArrowUpward, R.string.sheets_short_ascending, R.string.sheets_menu_sort_ascending, tag, enabled) {
            model.perform(SheetAction.SORT_ASCENDING)
        }
        SheetRibbon.Tool.SORT_DESCENDING -> Labelled(Icons.Outlined.ArrowDownward, R.string.sheets_short_descending, R.string.sheets_menu_sort_descending, tag, enabled) {
            model.perform(SheetAction.SORT_DESCENDING)
        }
        SheetRibbon.Tool.FILTER -> Labelled(Icons.Outlined.FilterList, R.string.sheets_menu_filter, R.string.sheets_menu_filter, tag, enabled) {
            model.perform(SheetAction.FILTER)
        }
        SheetRibbon.Tool.FILL_DOWN -> Labelled(Icons.Outlined.KeyboardDoubleArrowDown, R.string.sheets_menu_fill_down, R.string.sheets_menu_fill_down, tag, enabled) {
            model.perform(SheetAction.FILL_DOWN)
        }
        // direction: absolute (fill toward the next column; the sheet grid stays left-to-right)
        SheetRibbon.Tool.FILL_RIGHT -> Labelled(Icons.Outlined.KeyboardDoubleArrowRight, R.string.sheets_menu_fill_right, R.string.sheets_menu_fill_right, tag, enabled) {
            model.perform(SheetAction.FILL_RIGHT)
        }
        SheetRibbon.Tool.FILL_SERIES -> Labelled(Icons.Outlined.LinearScale, R.string.sheets_menu_fill_series, R.string.sheets_menu_fill_series, tag, enabled) {
            model.openSeries()
        }
        SheetRibbon.Tool.INSERT -> RibbonMenu(Icons.Outlined.InsertChart, R.string.sheets_short_insert, tag, enabled, listOf(
            MenuEntry(R.string.sheets_insert_chart, "chart", model.can("insert.chart"), Icons.Outlined.InsertChart) { model.openInsertChart() },
            MenuEntry(R.string.sheets_insert_pivot, "pivot", model.can("insert.pivotTable"), Icons.Outlined.PivotTableChart) { model.insertPivot() },
        ))
        SheetRibbon.Tool.CLEAR_CONTENTS -> Labelled(Icons.AutoMirrored.Outlined.Backspace, R.string.sheets_short_contents, R.string.sheets_menu_clear, tag, enabled) { model.clear() }
        SheetRibbon.Tool.CLEAR_FORMATS -> Labelled(Icons.Outlined.FormatClear, R.string.sheets_short_formats, R.string.sheets_clear_formats, tag, enabled) {
            model.clearFormats()
        }
        SheetRibbon.Tool.CLEAR_ALL -> Labelled(Icons.Outlined.DeleteSweep, R.string.sheets_short_all, R.string.sheets_clear_all, tag, enabled) { model.clearAll() }
        SheetRibbon.Tool.TOTALS -> Labelled(Icons.Outlined.Functions, R.string.sheets_totals_title, R.string.sheets_tools_totals, tag, enabled) {
            onDone(); model.openTotals()
        }
        SheetRibbon.Tool.TO_NUMBERS -> Labelled(Icons.Outlined.Pin, R.string.sheets_short_to_numbers, R.string.sheets_tools_to_numbers, tag, enabled) {
            onDone(); model.convertToNumbers()
        }
        SheetRibbon.Tool.PRECEDENTS -> RibbonMenu(Icons.AutoMirrored.Outlined.CallMerge, R.string.sheets_tools_precedents, tag, enabled, listOf(
            MenuEntry(R.string.sheets_tools_trace_precedents, "trace", model.commands.enabled("formulas.tracePrecedents"), Icons.AutoMirrored.Outlined.CallMerge) {
                onDone(); model.trace(SheetTools.Arrow.Kind.PRECEDENT)
            },
            MenuEntry(R.string.sheets_tools_goto_precedents, "goto", model.commands.enabled("formulas.selectPrecedents"), Icons.Outlined.MyLocation) {
                onDone(); model.goToTraced(SheetTools.Arrow.Kind.PRECEDENT)
            },
        ))
        SheetRibbon.Tool.DEPENDENTS -> RibbonMenu(Icons.AutoMirrored.Outlined.CallSplit, R.string.sheets_tools_dependents, tag, enabled, listOf(
            MenuEntry(R.string.sheets_tools_trace_dependents, "trace", model.commands.enabled("formulas.traceDependents"), Icons.AutoMirrored.Outlined.CallSplit) {
                onDone(); model.trace(SheetTools.Arrow.Kind.DEPENDENT)
            },
            MenuEntry(R.string.sheets_tools_goto_dependents, "goto", model.commands.enabled("formulas.selectDependents"), Icons.Outlined.MyLocation) {
                onDone(); model.goToTraced(SheetTools.Arrow.Kind.DEPENDENT)
            },
        ))
        SheetRibbon.Tool.TRACE_ERROR -> Labelled(Icons.Outlined.ErrorOutline, R.string.sheets_tools_trace_error, R.string.sheets_tools_trace_error, tag, enabled) {
            onDone(); model.trace(SheetTools.Arrow.Kind.ERROR)
        }
        SheetRibbon.Tool.REMOVE_ARROWS -> Labelled(Icons.Outlined.LayersClear, R.string.sheets_tools_remove_arrows, R.string.sheets_tools_remove_arrows, tag,
            enabled && model.trace != null) {
            onDone(); model.removeArrows()
        }
        SheetRibbon.Tool.OUTLINE -> Labelled(Icons.Outlined.AccountTree, R.string.sheets_outline_title, R.string.sheets_tools_outline, tag, enabled) {
            onDone(); model.ask { model.outlineOpen = true }
        }
        SheetRibbon.Tool.PICK_LIST -> Labelled(Icons.Outlined.Checklist, R.string.sheets_short_pick_list, R.string.sheets_tools_pick_list, tag, enabled) {
            onDone(); model.openPickList()
        }
        SheetRibbon.Tool.MOVE_CELLS -> Labelled(Icons.Outlined.OpenWith, R.string.sheets_move_title, R.string.sheets_tools_move, tag, enabled) {
            onDone(); model.openMove()
        }
        SheetRibbon.Tool.SOLVER -> Labelled(Icons.Outlined.Calculate, R.string.sheets_solver_title, R.string.sheets_tools_solver, tag, enabled) {
            onDone(); model.openSolver()
        }
    }
}

/** The number-format menu's two columns: the format's name (at least this wide), then its example ("1,234.50"), which ends in "…". */
private val NUMBER_NAME_MIN = 120.dp

/**
 * The ribbon's number format: a compact icon menu (review M1), read as "Number Format, ‹the active cell's category›";
 * its menu lists each category with its example (the current one ticked), then Custom….
 */
@OptIn(ExperimentalComposeUiApi::class)
// style: exception (Style composition: composes SenkoMenuToolButton and SenkoMenu; draws no control look of its own)
@Composable private fun NumberFormatMenu(model: SheetsModel, tag: String, enabled: Boolean, onCustom: () -> Unit) {
    val palette = LocalOfficeFormatPalette.current
    var open by remember { mutableStateOf(false) }
    val current = SheetNumberFormats.category(model.format.numberCode, model.money)
    val name = stringResource(R.string.sheets_number_format)
    val value = stringResource(categoryLabel(current))
    val state = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
    LaunchedEffect(open, model.row, model.col, model.cellValue, model.format.numberCode) { if (open) model.loadExamples() }
    Box {
        SenkoMenuToolButton(Icons.Outlined.Numbers, "$name, $value", state, { open = true }, Modifier.testTag(tag), enabled = enabled)
        SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("$tag.menu"), minWidth = MENU_MIN_WIDTH) {
            for (category in SheetNumberFormats.Category.entries) {
                val example = model.numberExamples[category]
                SenkoMenuItem(
                    stringResource(if (category == SheetNumberFormats.Category.CUSTOM) R.string.sheets_number_custom_dialog else categoryLabel(category)),
                    value = example?.takeIf { category != SheetNumberFormats.Category.CUSTOM },
                    labelMinWidth = NUMBER_NAME_MIN,
                    selected = current == category,
                    check = SenkoMenuCheck.Trailing,
                    onClick = {
                        open = false
                        if (category == SheetNumberFormats.Category.CUSTOM) onCustom() else model.setNumberFormat(category)
                    },
                    modifier = Modifier.hand().testTag("$tag.${category.tag}"),
                )
            }
        }
    }
}
