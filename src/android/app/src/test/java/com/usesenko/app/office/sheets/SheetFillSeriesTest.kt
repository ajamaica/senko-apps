package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.util.Locale

/** R5: Fill › Series…'s params and plan (editing-commands.md `edit.fillSeries`), and how its fields are read. */
class SheetFillSeriesTest {
    private val columns = SheetFillSeries.Options(SheetFillSeries.Direction.COLUMNS)

    @Test fun theDirectionFollowsTheRangesShapeAsExcelDoes() {
        assertEquals(SheetFillSeries.Direction.COLUMNS, SheetFillSeries.defaultDirection(SheetRange(0, 0, 5, 1)))
        assertEquals(SheetFillSeries.Direction.ROWS, SheetFillSeries.defaultDirection(SheetRange(0, 0, 1, 5)))
        assertEquals("square: columns", SheetFillSeries.Direction.COLUMNS, SheetFillSeries.defaultDirection(SheetRange(0, 0, 3, 3)))
        assertEquals(SheetFillSeries.Direction.COLUMNS, SheetFillSeries.defaultDirection(SheetRange(0, 0, 1, 1)))
    }

    /** The golden case's shape: `{range, direction, type, step}`; a stop only when given, a date unit only for dates. */
    @Test fun paramsCarryOnlyWhatTheDialogSet() {
        val linear = SheetFillSeries.params("A1:A4", columns.copy(step = 2.0))
        assertEquals("A1:A4", linear.getString("range"))
        assertEquals("columns", linear.getString("direction"))
        assertEquals("linear", linear.getString("type"))
        assertEquals(2.0, linear.getDouble("step"), 0.0)
        assertFalse(linear.has("stop"))
        assertFalse(linear.has("dateUnit"))

        val dates = SheetFillSeries.params("B2:F2", SheetFillSeries.Options(SheetFillSeries.Direction.ROWS, SheetFillSeries.Type.DATE, 1.0, 46000.0, SheetFillSeries.DateUnit.MONTH))
        assertEquals("rows", dates.getString("direction"))
        assertEquals("date", dates.getString("type"))
        assertEquals("month", dates.getString("dateUnit"))
        assertEquals(46000.0, dates.getDouble("stop"), 0.0)
        assertEquals("growth", SheetFillSeries.params("A1:A3", columns.copy(type = SheetFillSeries.Type.GROWTH)).getString("type"))
        assertEquals("autofill", SheetFillSeries.params("A1:A3", columns.copy(type = SheetFillSeries.Type.AUTOFILL)).getString("type"))
    }

    @Test fun aRangeFillsAsItIs() {
        val plan = SheetFillSeries.plan(SheetRange(0, 0, 4, 1), columns.copy(step = 2.0), starts = emptyList())
        plan as SheetFillSeries.Plan.Fill
        assertEquals(SheetRange(0, 0, 4, 1), plan.range)
        assertEquals("A1:A4", plan.params.getString("range"))
        // A wide range in rows is long enough too, whatever its height.
        val rows = SheetFillSeries.plan(SheetRange(2, 1, 3, 6), SheetFillSeries.Options(SheetFillSeries.Direction.ROWS), starts = emptyList())
        assertEquals("B3:G5", (rows as SheetFillSeries.Plan.Fill).params.getString("range"))
    }

    /** Excel fills past one cell up to the stop value; GridCraft fills only inside the range, so it grows first. */
    @Test fun oneCellGrowsToReachTheStop() {
        val down = SheetFillSeries.plan(SheetRange(1, 0, 1, 1), columns.copy(step = 2.0, stop = 9.0), starts = listOf(1.0)) as SheetFillSeries.Plan.Fill
        assertEquals("1, 3, 5, 7, 9: five cells", SheetRange(1, 0, 5, 1), down.range)
        assertEquals("A2:A6", down.params.getString("range"))
        assertEquals(9.0, down.params.getDouble("stop"), 0.0)

        val right = SheetFillSeries.plan(SheetRange(0, 2, 1, 1), SheetFillSeries.Options(SheetFillSeries.Direction.ROWS, step = 10.0, stop = 35.0), starts = listOf(5.0))
        assertEquals("5, 15, 25, 35", SheetRange(0, 2, 1, 4), (right as SheetFillSeries.Plan.Fill).range)

        val growth = SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(type = SheetFillSeries.Type.GROWTH, step = 2.0, stop = 100.0), starts = listOf(3.0))
        assertEquals("3, 6, 12, 24, 48, 96", 6, (growth as SheetFillSeries.Plan.Fill).range.rows)

        val down10 = SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(step = -1.0, stop = 0.0), starts = listOf(10.0))
        assertEquals("10 down to 0", 11, (down10 as SheetFillSeries.Plan.Fill).range.rows)
    }

    @Test fun oneCellNeedsAStopAndAStart() {
        assertEquals(SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.NEEDS_STOP), SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns, starts = listOf(1.0)))
        assertEquals(SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.NEEDS_START), SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(stop = 5.0), starts = emptyList()))
        assertEquals("a step of 0 never gets there", SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.STEP),
            SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(step = 0.0, stop = 5.0), starts = listOf(1.0)))
        assertEquals("growth by 1 never gets there", SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.STEP),
            SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(type = SheetFillSeries.Type.GROWTH, step = 1.0, stop = 5.0), starts = listOf(1.0)))
        assertEquals(SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.STEP),
            SheetFillSeries.plan(SheetRange(0, 0, 4, 1), columns.copy(step = Double.NaN), starts = emptyList()))
    }

    /** A stop behind the start (or the step going away from it) fills nothing more: the one cell stays as it is. */
    @Test fun aStopBehindTheStartLeavesTheCell() {
        val plan = SheetFillSeries.plan(SheetRange(4, 1, 1, 1), columns.copy(step = 1.0, stop = 2.0), starts = listOf(10.0)) as SheetFillSeries.Plan.Fill
        assertEquals(SheetRange(4, 1, 1, 1), plan.range)
    }

    /**
     * The count must fit from here: the sheet's edge and [SheetFillSeries.MAX_LENGTH]. A series that would need more is
     * refused (the dialog says how many fit); one that ends just at the edge fills it.
     */
    @Test fun aSeriesMustFitTheSheet() {
        val last = SheetFillSeries.plan(SheetRange(SheetAxis.MAX_ROWS - 3, 0, 1, 1), columns.copy(stop = 1e9), starts = listOf(1.0))
        assertEquals(SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.TOO_MANY, 3), last)
        val edge = SheetFillSeries.plan(SheetRange(SheetAxis.MAX_ROWS - 3, 0, 1, 1), columns.copy(stop = 3.0), starts = listOf(1.0))
        assertEquals("1, 2, 3 end just at the last row", 3, (edge as SheetFillSeries.Plan.Fill).range.rows)
        val long = SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(stop = 1e9), starts = listOf(1.0))
        assertEquals(SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.TOO_MANY, SheetFillSeries.MAX_LENGTH), long)
        val wide = SheetFillSeries.plan(SheetRange(0, SheetAxis.MAX_COLS - 2, 1, 1), SheetFillSeries.Options(SheetFillSeries.Direction.ROWS, stop = 50.0), starts = listOf(1.0))
        assertEquals(SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.TOO_MANY, 2), wide)
    }

    /**
     * Huge steps never crash or hang (each check returns at once): a step of 1e20 or 1e9 fills its one or two cells as
     * numbers, and as dates is refused for leaving the sheet's dates; 1e9 toward a stop of 1e20 is too many cells.
     */
    @Test fun hugeStepsAreBoundedAndNeverHang() {
        val started = System.nanoTime()
        val one = SheetRange(0, 0, 1, 1)
        val big = SheetFillSeries.plan(one, columns.copy(step = 1e20, stop = 5e19), listOf(1.0))
        assertEquals("1, then 1e20 passes the stop: one cell", one, (big as SheetFillSeries.Plan.Fill).range)
        val billion = SheetFillSeries.plan(one, columns.copy(step = 1e9, stop = 3e9), listOf(0.0))
        assertEquals("0, 1e9, 2e9, 3e9", 4, (billion as SheetFillSeries.Plan.Fill).range.rows)
        assertEquals(SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.TOO_MANY, SheetFillSeries.MAX_LENGTH),
            SheetFillSeries.plan(one, columns.copy(step = 1e9, stop = 1e20), listOf(0.0)))
        val growth = SheetFillSeries.plan(one, columns.copy(type = SheetFillSeries.Type.GROWTH, step = 1e20, stop = 1e300), listOf(2.0))
        assertTrue("growth by 1e20 reaches overflow, never a hang: $growth", growth is SheetFillSeries.Plan.Fill || growth is SheetFillSeries.Plan.Refused)
        val today = SheetFillSeries.serial(LocalDate.of(2026, 10, 13))
        for (unit in SheetFillSeries.DateUnit.entries) {
            for (step in listOf(1e20, 1e9, -1e20, -1e9)) {
                val dates = columns.copy(type = SheetFillSeries.Type.DATE, dateUnit = unit, step = step)
                val fromOne = SheetFillSeries.plan(one, dates.copy(stop = if (step > 0) SheetFillSeries.LAST_SERIAL else 1.0), listOf(today))
                // Days add plainly: the first step passes the stop, so the one cell stays. The others can't step that far.
                if (unit == SheetFillSeries.DateUnit.DAY) assertEquals("$unit by $step from one cell", one, (fromOne as SheetFillSeries.Plan.Fill).range)
                else assertEquals("$unit by $step from one cell", SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.DATE_RANGE), fromOne)
                assertEquals("$unit by $step over a range", SheetFillSeries.Plan.Refused(SheetFillSeries.Problem.DATE_RANGE),
                    SheetFillSeries.plan(SheetRange(0, 0, 5, 1), dates, listOf(today)))
            }
        }
        // Weekdays far apart jump whole weeks, exactly as walking them day by day.
        val weekdays = columns.copy(type = SheetFillSeries.Type.DATE, dateUnit = SheetFillSeries.DateUnit.WEEKDAY, step = 520.0)
        assertEquals("520 weekdays are 104 weeks", SheetFillSeries.Count.Cells(2),
            SheetFillSeries.count(today, today + 728.0, weekdays))
        assertTrue("all of it in well under a second", System.nanoTime() - started < 2_000_000_000L)
    }

    /**
     * R5c review I3: date series are counted exactly, as GridCraft fills them, so the grown range is exactly what gets
     * filled: weekdays skip weekends, months and years keep the start's day (clamped to short months).
     */
    @Test fun dateSeriesAreCountedExactly() {
        val start = SheetFillSeries.serial(LocalDate.of(2026, 1, 1))
        val stop = SheetFillSeries.serial(LocalDate.of(2026, 12, 31))
        fun count(unit: SheetFillSeries.DateUnit, step: Double = 1.0, to: Double = stop, from: Double = start) =
            (SheetFillSeries.count(from, to, columns.copy(type = SheetFillSeries.Type.DATE, dateUnit = unit, step = step)) as? SheetFillSeries.Count.Cells)?.n
        assertEquals(365, count(SheetFillSeries.DateUnit.DAY))
        assertEquals("2026 has 261 weekdays, the start (a Thursday) included", 261, count(SheetFillSeries.DateUnit.WEEKDAY))
        assertEquals(12, count(SheetFillSeries.DateUnit.MONTH))
        assertEquals(4, count(SheetFillSeries.DateUnit.MONTH, step = 3.0))
        assertEquals(1, count(SheetFillSeries.DateUnit.YEAR))
        assertEquals("ten years of months", 121, count(SheetFillSeries.DateUnit.MONTH, to = SheetFillSeries.serial(LocalDate.of(2036, 1, 1))))
        // Jan 31 → Feb 28 → Mar 31: the start's day, clamped, so Mar 31 still counts up to a stop on Mar 31.
        val jan31 = SheetFillSeries.serial(LocalDate.of(2026, 1, 31))
        assertEquals(3, count(SheetFillSeries.DateUnit.MONTH, from = jan31, to = SheetFillSeries.serial(LocalDate.of(2026, 3, 31))))
        // A weekday series from a Friday: Mon is next, so up to the next Monday is two cells.
        val friday = SheetFillSeries.serial(LocalDate.of(2026, 10, 9))
        assertEquals(2, count(SheetFillSeries.DateUnit.WEEKDAY, from = friday, to = SheetFillSeries.serial(LocalDate.of(2026, 10, 12))))
        assertEquals("backwards", 6, count(SheetFillSeries.DateUnit.WEEKDAY, step = -1.0, from = friday, to = SheetFillSeries.serial(LocalDate.of(2026, 10, 2))))
        assertNull("a month step under 1 never moves", count(SheetFillSeries.DateUnit.MONTH, step = 0.5))
    }

    /** The grown range is the filled one: a weekday series over 2026 grows to 261 rows, not 365. */
    @Test fun aOneCellDateSeriesGrowsToExactlyWhatIsFilled() {
        val start = SheetFillSeries.serial(LocalDate.of(2026, 1, 1))
        val stop = SheetFillSeries.serial(LocalDate.of(2026, 12, 31))
        val weekdays = SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(type = SheetFillSeries.Type.DATE, dateUnit = SheetFillSeries.DateUnit.WEEKDAY, stop = stop), listOf(start))
        assertEquals(SheetRange(0, 0, 261, 1), (weekdays as SheetFillSeries.Plan.Fill).range)
        val months = SheetFillSeries.plan(SheetRange(0, 0, 1, 1), columns.copy(type = SheetFillSeries.Type.DATE, dateUnit = SheetFillSeries.DateUnit.MONTH, stop = stop), listOf(start))
        assertEquals(SheetRange(0, 0, 12, 1), (months as SheetFillSeries.Plan.Fill).range)
    }

    /** R5c review M5: one row filled down grows to its longest column, each counted from its own first value. */
    @Test fun eachLaneCountsFromItsOwnStart() {
        val plan = SheetFillSeries.plan(SheetRange(0, 0, 1, 3), columns.copy(stop = 10.0), listOf(8.0, 1.0, null))
        assertEquals("1 to 10 is ten cells; 8 to 10 three; the empty lane none", SheetRange(0, 0, 10, 3), (plan as SheetFillSeries.Plan.Fill).range)
        // Steps add up as GridCraft adds them: 0.1 ten times is 0.9999999999999999, so a stop of 1 still takes eleven cells.
        assertEquals(SheetFillSeries.Count.Cells(11), SheetFillSeries.count(0.0, 1.0, columns.copy(step = 0.1)))
    }

    @Test fun numbersAreReadInTheDevicesNotation() {
        assertEquals(2.5, SheetFillSeries.parseNumber("2.5", Locale.US)!!, 0.0)
        assertEquals(2.5, SheetFillSeries.parseNumber("2,5", Locale.GERMANY)!!, 0.0)
        assertEquals("the C notation always works", 2.5, SheetFillSeries.parseNumber("2.5", Locale.GERMANY)!!, 0.0)
        assertEquals(-3.0, SheetFillSeries.parseNumber(" −3 ", Locale.US)!!, 0.0)
        assertEquals(1200.0, SheetFillSeries.parseNumber("1,200", Locale.US)!!, 0.0)
        assertNull(SheetFillSeries.parseNumber("", Locale.US))
        assertNull(SheetFillSeries.parseNumber("2x", Locale.US))
        assertNull(SheetFillSeries.parseNumber("NaN", Locale.US))
        assertEquals("2,5", SheetFillSeries.format(2.5, Locale.GERMANY))
        assertEquals("1", SheetFillSeries.format(1.0, Locale.US))
    }

    /** A date stop is a date's serial in the 1900 system (2026-10-13 is 46,308), typed ISO or in the device's short form. */
    @Test fun aDateStopIsItsSerial() {
        assertEquals(46308.0, SheetFillSeries.serial(LocalDate.of(2026, 10, 13)), 0.0)
        assertEquals("1900-03-01 is 61, as Excel counts", 61.0, SheetFillSeries.serial(LocalDate.of(1900, 3, 1)), 0.0)
        // R5c review M6: before Excel's 1900-02-29, serials are one less: 1900-01-01 is 1, 1900-02-28 is 59.
        assertEquals(1.0, SheetFillSeries.serial(LocalDate.of(1900, 1, 1)), 0.0)
        assertEquals(59.0, SheetFillSeries.serial(LocalDate.of(1900, 2, 28)), 0.0)
        assertEquals(LocalDate.of(1900, 1, 1), SheetFillSeries.date(1.0))
        assertEquals(LocalDate.of(1900, 3, 1), SheetFillSeries.date(61.0))
        assertEquals(LocalDate.of(2026, 10, 13), SheetFillSeries.date(46308.0))
        assertEquals(46308.0, SheetFillSeries.parseStop("2026-10-13", SheetFillSeries.Type.DATE, Locale.US)!!, 0.0)
        assertEquals(46308.0, SheetFillSeries.parseStop("10/13/26", SheetFillSeries.Type.DATE, Locale.US)!!, 0.0)
        assertEquals(46308.0, SheetFillSeries.parseStop("13.10.26", SheetFillSeries.Type.DATE, Locale.GERMANY)!!, 0.0)
        assertEquals("a number is a number", 46308.0, SheetFillSeries.parseStop("46308", SheetFillSeries.Type.DATE, Locale.US)!!, 0.0)
        assertNull("not a date unless the series is", SheetFillSeries.parseStop("2026-10-13", SheetFillSeries.Type.LINEAR, Locale.US))
        assertNull(SheetFillSeries.parseStop("soon", SheetFillSeries.Type.DATE, Locale.US))
    }
}
