package com.usesenko.app.office.sheets

import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import com.usesenko.app.R
import java.util.Locale
import com.usesenko.app.ui.direction.leftToRight

/**
 * Fill › Series… (R5): Excel's Series dialog over the selection. Series in rows or columns, the type (linear, growth,
 * date, AutoFill), the date unit for dates, the step and an optional stop value; Fill sends one `edit.fillSeries`
 * (one undo step) through the model, which asked U-3 before the dialog opened. A field that can't be read, or a
 * single cell without a stop value, says so under its field and the dialog stays. iOS mirror: SheetsFillSeriesView.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class, ExperimentalLayoutApi::class)
// style: exception (Style composition: composes SenkoDialog, SenkoSegmented, value SenkoChips and SenkoFields; draws no control look of its own)
@Composable internal fun FillSeriesDialog(model: SheetsModel, onDismiss: () -> Unit) {
    val locale = Locale.getDefault()
    val range = model.seriesRange
    var direction by rememberSaveable { mutableStateOf(SheetFillSeries.defaultDirection(range)) }
    val dated = SheetNumberFormats.category(model.format.numberCode, model.money) == SheetNumberFormats.Category.DATE
    var type by rememberSaveable { mutableStateOf(if (dated) SheetFillSeries.Type.DATE else SheetFillSeries.Type.LINEAR) }
    var unit by rememberSaveable { mutableStateOf(SheetFillSeries.DateUnit.DAY) }
    var step by rememberSaveable { mutableStateOf(SheetFillSeries.format(1.0, locale)) }
    var stop by rememberSaveable { mutableStateOf("") }
    var stepError by remember { mutableStateOf<Int?>(null) }
    var stopError by remember { mutableStateOf<Int?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun fill() {
        val stepValue = SheetFillSeries.parseNumber(step, locale)
        val stopValue = if (stop.isBlank()) null else SheetFillSeries.parseStop(stop, type, locale)
        stepError = if (stepValue == null) R.string.sheets_series_bad_number else null
        stopError = if (stop.isNotBlank() && stopValue == null) {
            if (type == SheetFillSeries.Type.DATE) R.string.sheets_series_bad_stop else R.string.sheets_series_bad_number
        } else null
        if (stepValue == null || stopError != null || busy) return
        busy = true
        // The lanes' first values are read in the engine's lane before the plan is made.
        scope.launch {
            val problem = model.fillSeries(SheetFillSeries.Options(direction, type, stepValue, stopValue, unit))
            busy = false
            when (problem) {
                null -> onDismiss()
                SheetFillSeries.Problem.STEP -> stepError = R.string.sheets_series_never_stops
                SheetFillSeries.Problem.STOP -> stopError = R.string.sheets_series_bad_stop
                SheetFillSeries.Problem.NEEDS_STOP -> stopError = R.string.sheets_series_needs_stop
                SheetFillSeries.Problem.NEEDS_START -> stopError = R.string.sheets_series_needs_start
                SheetFillSeries.Problem.TOO_MANY -> stopError = R.string.sheets_series_too_many
                SheetFillSeries.Problem.DATE_RANGE -> stepError = R.string.sheets_series_date_range
            }
        }
    }

    SenkoDialog(
        stringResource(R.string.sheets_series_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.sheets_cancel), Icons.Outlined.Close, tag = "sheets.series.cancel", onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.sheets_series_fill), Icons.Outlined.Check, SenkoActionKind.Primary,
                enabled = model.editable && !busy, loading = busy, tag = "sheets.series.fill", onClick = ::fill),
        ),
        onDismiss = onDismiss,
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("sheets.series"),
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            Label(R.string.sheets_series_in)
            SenkoSegmented(
                listOf(SheetFillSeries.Direction.ROWS to stringResource(R.string.sheets_series_rows),
                    SheetFillSeries.Direction.COLUMNS to stringResource(R.string.sheets_series_columns)),
                direction, { direction = it; stopError = null }, optionTag = { "sheets.series.${it.id}" },
            )
            Label(R.string.sheets_series_type)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                for ((value, label) in TYPES) {
                    SenkoChip(stringResource(label), null, type == value, { type = value; stopError = null },
                        Modifier.testTag("sheets.series.type.${value.id}"), value = true)
                }
            }
            if (type == SheetFillSeries.Type.DATE) {
                Label(R.string.sheets_series_date_unit)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    for ((value, label) in UNITS) {
                        SenkoChip(stringResource(label), null, unit == value, { unit = value },
                            Modifier.testTag("sheets.series.unit.${value.id}"), value = true)
                    }
                }
            }
            Column {
                SenkoField(stringResource(R.string.sheets_series_step), step, { step = it; stepError = null },
                    isError = stepError != null, textStyle = SenkoType.body.leftToRight(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Next),
                    testTag = "sheets.series.step")
                stepError?.let { SheetsFieldError(stringResource(it), "sheets.series.step.error") }
            }
            Column {
                SenkoField(stringResource(R.string.sheets_series_stop), stop, { stop = it; stopError = null },
                    placeholder = stringResource(R.string.sheets_series_stop_hint), isError = stopError != null,
                    // Dates and numbers both read left-to-right (a date's digits and separators).
                    textStyle = SenkoType.body.leftToRight(),
                    keyboardOptions = KeyboardOptions(
                        keyboardType = if (type == SheetFillSeries.Type.DATE) KeyboardType.Text else KeyboardType.Decimal,
                        imeAction = ImeAction.Done,
                    ),
                    keyboardActions = KeyboardActions(onDone = { fill() }),
                    testTag = "sheets.series.stop")
                stopError?.let { error ->
                    val text = if (error == R.string.sheets_series_too_many) {
                        stringResource(error, java.text.NumberFormat.getIntegerInstance(locale).format(model.seriesLimit))
                    } else stringResource(error)
                    SheetsFieldError(text, "sheets.series.stop.error")
                }
            }
        }
    }
}

@Composable
private fun Label(@StringRes text: Int) {
    Text(
        stringResource(text),
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.semantics { heading() },
    )
}

private val TYPES = listOf(
    SheetFillSeries.Type.LINEAR to R.string.sheets_series_linear,
    SheetFillSeries.Type.GROWTH to R.string.sheets_series_growth,
    SheetFillSeries.Type.DATE to R.string.sheets_series_date,
    SheetFillSeries.Type.AUTOFILL to R.string.sheets_series_autofill,
)

private val UNITS = listOf(
    SheetFillSeries.DateUnit.DAY to R.string.sheets_series_day,
    SheetFillSeries.DateUnit.WEEKDAY to R.string.sheets_series_weekday,
    SheetFillSeries.DateUnit.MONTH to R.string.sheets_series_month,
    SheetFillSeries.DateUnit.YEAR to R.string.sheets_series_year,
)
