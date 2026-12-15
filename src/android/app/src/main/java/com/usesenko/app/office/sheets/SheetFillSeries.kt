package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import org.json.JSONObject
import java.text.NumberFormat
import java.text.ParsePosition
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor

/**
 * Fill › Series… (R5): what the dialog sends as `edit.fillSeries` (editing-commands.md, Clipboard and fill:
 * `{range, direction?, type?, step?, stop?, dateUnit?}`), and how it reads its fields. No Android types (JVM tests).
 * iOS mirror: SheetsFillSeries.swift.
 *
 * GridCraft fills each row (or column) of the range from its first cell, step by step, and stops early at the stop
 * value. Excel also fills past a single selected cell up to the stop value; GridCraft only fills inside the range, so
 * for one cell the range is first grown to cover every value up to the stop ([plan]), and GridCraft stops there.
 */
object SheetFillSeries {
    enum class Direction(val id: String) { ROWS("rows"), COLUMNS("columns") }

    enum class Type(val id: String) { LINEAR("linear"), GROWTH("growth"), DATE("date"), AUTOFILL("autofill") }

    enum class DateUnit(val id: String) { DAY("day"), WEEKDAY("weekday"), MONTH("month"), YEAR("year") }

    /** The dialog's choices: [stop] null leaves the series to the range. */
    data class Options(
        val direction: Direction,
        val type: Type = Type.LINEAR,
        val step: Double = 1.0,
        val stop: Double? = null,
        val dateUnit: DateUnit = DateUnit.DAY,
    )

    /** Why the dialog can't fill yet: the field to mark. */
    enum class Problem {
        /** The step isn't a number (or is 0 where that would never reach the stop). */
        STEP,

        /** The stop isn't a number or a date. */
        STOP,

        /** One cell is selected and no stop value says how far to go. */
        NEEDS_STOP,

        /** The selected cell has no number to start from. */
        NEEDS_START,

        /** The series would fill more cells than fit from here (the sheet's edge, or [MAX_LENGTH]): [Plan.Refused.limit]. */
        TOO_MANY,

        /** A date series would leave the dates a sheet holds (1900-01-01 to 9999-12-31). */
        DATE_RANGE,
    }

    sealed interface Plan {
        /** Send `edit.fillSeries` with [params] on [range]. */
        data class Fill(val range: SheetRange, val params: JSONObject) : Plan

        /** [limit]: for [Problem.TOO_MANY], how many cells fit. */
        data class Refused(val problem: Problem, val limit: Int = 0) : Plan
    }

    /** At most this many cells a one-cell series grows to (GridCraft stops at the stop value anyway). */
    const val MAX_LENGTH = 100_000

    /** Excel's default: a series in rows when the range is wider than tall, else in columns (GridCraft's rule too). */
    fun defaultDirection(range: SheetRange): Direction = if (range.cols > range.rows) Direction.ROWS else Direction.COLUMNS

    /** `edit.fillSeries`' params for [range] (A1): the date unit only for dates, the stop only when given. */
    fun params(a1: String, options: Options): JSONObject = JSONObject().apply {
        put("range", a1)
        put("direction", options.direction.id)
        put("type", options.type.id)
        put("step", options.step)
        options.stop?.let { put("stop", it) }
        if (options.type == Type.DATE) put("dateUnit", options.dateUnit.id)
    }

    /**
     * What the dialog sends for [range] with [options]. [starts] are the first cells' values of the range's lanes (its
     * columns for a series in columns, its rows for a series in rows): a number or a date's serial, null for a lane with
     * none (GridCraft skips it). They are needed for a range one cell long in the series' direction with a stop value,
     * and for any date series.
     * - A longer range fills as it is. A date series in it must stay within the sheet's dates ([Problem.DATE_RANGE]),
     *   where GridCraft's weekday stepping would otherwise never end.
     * - A one-cell-long range needs a stop and at least one number to start from. It grows to the longest lane's series,
     *   counted exactly as GridCraft fills it ([count]), so the range is exactly what gets filled. A series that needs
     *   more cells than fit from here (the sheet's edge, or [MAX_LENGTH]) is refused ([Problem.TOO_MANY]).
     *
     * Every count is bounded and overflow-safe: no step or stop, however large, crashes or hangs.
     */
    fun plan(range: SheetRange, options: Options, starts: List<Double?>): Plan {
        if (options.step.isNaN() || options.step.isInfinite()) return Plan.Refused(Problem.STEP)
        if (options.stop?.let { it.isNaN() || it.isInfinite() } == true) return Plan.Refused(Problem.STOP)
        val length = if (options.direction == Direction.ROWS) range.cols else range.rows
        val given = starts.filterNotNull()
        if (length > 1) {
            if (options.type == Type.DATE) {
                for (start in given) {
                    if (count(start, options.stop, options, length) == Count.DateRange) return Plan.Refused(Problem.DATE_RANGE)
                }
            }
            return Plan.Fill(range, params(SheetSelection.a1(range), options))
        }
        val stop = options.stop ?: return Plan.Refused(Problem.NEEDS_STOP)
        if (given.isEmpty()) return Plan.Refused(Problem.NEEDS_START)
        val room = if (options.direction == Direction.ROWS) SheetAxis.MAX_COLS - range.col else SheetAxis.MAX_ROWS - range.row
        val cap = minOf(room, MAX_LENGTH)
        var n = 0
        var moves = false
        for (start in given) {
            when (val c = count(start, stop, options, cap)) {
                is Count.Cells -> {
                    moves = true
                    n = maxOf(n, c.n)
                }
                Count.Never -> {}
                Count.TooMany -> return Plan.Refused(Problem.TOO_MANY, cap)
                Count.DateRange -> return Plan.Refused(Problem.DATE_RANGE)
            }
        }
        if (!moves) return Plan.Refused(Problem.STEP)
        if (n < 2) return Plan.Fill(range, params(SheetSelection.a1(range), options))
        val grown = if (options.direction == Direction.ROWS) range.copy(cols = n) else range.copy(rows = n)
        return Plan.Fill(grown, params(SheetSelection.a1(grown), options))
    }

    /** What [count] found. */
    sealed interface Count {
        /** The series fills [n] cells, the start included. */
        data class Cells(val n: Int) : Count

        /** It never moves toward the stop: a step of 0, a growth that can't move, a month or year step under 1. */
        data object Never : Count

        /** It reaches the limit before the stop. */
        data object TooMany : Count

        /** A date leaves the sheet's dates on the way. */
        data object DateRange : Count
    }

    /** The last serial a 1900-system sheet holds: 9999-12-31. */
    const val LAST_SERIAL = 2_958_465.0

    /**
     * How many cells a series from [start] fills, the start included, before a value passes [stop], with the same
     * arithmetic as GridCraft's fill (`fill::series`, 1900 date system), at most [limit] cells. Each value comes from the
     * one before (`+ step`, `× step`, or a number of weekdays), or for months and years from the start (`start + step × i`
     * months, the day clamped to the month). Without a stop, it checks [limit] cells (a range as it is) and answers
     * [limit]. Overflow-safe and bounded: a weekday step jumps whole weeks, and month arithmetic is checked against the
     * sheet's years before it is done.
     */
    fun count(start: Double, stop: Double?, options: Options, limit: Int = MAX_LENGTH): Count {
        val step = options.step
        val dates = options.type == Type.DATE
        val byMonths = dates && (options.dateUnit == DateUnit.MONTH || options.dateUnit == DateUnit.YEAR)
        val byWeekdays = dates && options.dateUnit == DateUnit.WEEKDAY
        val months: Long = when {
            !byMonths -> 0L
            abs(step) >= MAX_MONTHS -> return Count.DateRange
            options.dateUnit == DateUnit.MONTH -> step.toLong()
            else -> step.toLong() * 12
        }
        when {
            options.type == Type.GROWTH -> if (start == 0.0 || step <= 0.0 || step == 1.0) return Count.Never
            byMonths -> if (months == 0L) return Count.Never
            byWeekdays -> {
                if (abs(step) < 1.0) return Count.Never
                if (abs(step) > LAST_SERIAL) return Count.DateRange
            }
            else -> if (step == 0.0) return Count.Never
        }
        if (dates && date(start) == null) return Count.DateRange
        fun next(previous: Double, i: Int): Double? = when {
            options.type == Type.GROWTH -> previous * step
            byMonths -> addMonths(start, months * i)
            byWeekdays -> weekdays(previous, step)
            else -> previous + step
        }
        fun passes(v: Double) = stop != null && ((step >= 0.0 && v > stop) || (step < 0.0 && v < stop))
        var v = start
        var n = 1
        while (n < limit) {
            v = next(v, n) ?: return Count.DateRange
            if (passes(v)) return Count.Cells(n)
            if (dates && date(v) == null) return Count.DateRange
            n++
        }
        if (stop == null) return Count.Cells(limit)
        // At the limit: one more value says whether the series stops just there or would go on.
        val after = next(v, n) ?: return Count.TooMany
        return if (passes(after)) Count.Cells(n) else Count.TooMany
    }

    /** A month step this large always leaves the sheet's dates (more months than 1900–9999 holds). */
    private const val MAX_MONTHS = 12.0 * 8_100

    /**
     * GridCraft's weekday step: from [v], [step] days that are not Saturday or Sunday, counted one day at a time. Seven
     * days always hold five weekdays, so whole weeks are jumped and only the last days walked. Null when it leaves the
     * sheet's dates (where GridCraft's walk would never end).
     */
    private fun weekdays(v: Double, step: Double): Double? {
        val k = abs(step).toLong()
        val dir = if (step < 0) -1.0 else 1.0
        val weeks = maxOf(0L, (k - 5) / 5)
        var n = v + dir * 7.0 * weeks
        var left = k - 5 * weeks
        while (left > 0) {
            n += dir
            if (date(n) == null) return null
            if (weekday(n) != 0 && weekday(n) != 6) left--
        }
        return n
    }

    /** Excel's weekday of a serial in the 1900 system: 0 is Sunday; serial 1 (1900-01-01) is a Sunday there. */
    private fun weekday(serial: Double): Int = ((floor(serial).toLong() + 6) % 7).toInt()

    /**
     * A serial's date in Excel's 1900 system, null outside it (GridCraft's `datetime_from_serial`): day 60 is Excel's
     * fictitious 1900-02-29, which [LocalDate] can't hold, so it reads as 1900-02-28 for adding months.
     */
    fun date(serial: Double): LocalDate? {
        if (serial.isNaN() || serial < 0.0 || serial >= 2_958_466.0) return null
        val day = floor(serial).toLong()
        if (day == 0L) return null
        if (day == 60L) return LocalDate.of(1900, 2, 28)
        return EPOCH.plusDays(if (day < 60) day + 1 else day)
    }

    /**
     * [serial] plus [months], the day clamped to the new month (GridCraft's `add_months_clamped`); whole days. Null when
     * it leaves 1900–9999, checked before any date arithmetic, so a huge month count can't overflow or throw.
     */
    private fun addMonths(serial: Double, months: Long): Double? {
        val d = date(serial) ?: return null
        val day = if (floor(serial).toLong() == 60L) 29 else d.dayOfMonth
        if (abs(months) > 12L * 10_000) return null
        val total = d.year * 12L + (d.monthValue - 1) + months
        if (total < 1900 * 12L || total > 9999 * 12L + 11) return null
        val month = java.time.YearMonth.of((total / 12).toInt(), (total % 12).toInt() + 1)
        return serial(month.atDay(minOf(day, month.lengthOfMonth())))
    }

    /** A step value as typed: a number in the device's or the C locale's notation; null when it isn't one. */
    fun parseNumber(text: String, locale: Locale): Double? {
        val trimmed = text.trim().replace('−', '-')
        if (trimmed.isEmpty()) return null
        trimmed.toDoubleOrNull()?.takeIf { !it.isNaN() && !it.isInfinite() }?.let { return it }
        val format = NumberFormat.getNumberInstance(locale).apply { isGroupingUsed = true }
        val position = ParsePosition(0)
        val parsed = format.parse(trimmed, position) ?: return null
        return parsed.toDouble().takeIf { position.index == trimmed.length && !it.isNaN() && !it.isInfinite() }
    }

    /**
     * A stop value as typed: a number, or for a date series a date (ISO `2026-10-13`, or the device's short date)
     * as its serial in the 1900 date system, as GridCraft stores dates. Null when it is neither (the caller treats a
     * blank field as no stop).
     */
    fun parseStop(text: String, type: Type, locale: Locale): Double? {
        if (type != Type.DATE) return parseNumber(text, locale)
        // A date first: "13.10.26" is a German date, though its number format would read 131,026.
        val trimmed = text.trim()
        val date = parseDate(trimmed, DateTimeFormatter.ISO_LOCAL_DATE)
            ?: parseDate(trimmed, DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT).withLocale(locale))
            ?: parseDate(trimmed, DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale))
            ?: return parseNumber(text, locale)
        return serial(date)
    }

    private fun parseDate(text: String, format: DateTimeFormatter): LocalDate? =
        try {
            LocalDate.parse(text, format)
        } catch (_: DateTimeParseException) {
            null
        }

    /**
     * A date as Excel's serial in the 1900 system: 1 is 1900-01-01 and 59 is 1900-02-28. Excel counts a 1900-02-29 that
     * never was (serial 60), so 1900-03-01 is 61 and every later date is days since 1899-12-30; earlier ones are one less.
     */
    fun serial(date: LocalDate): Double {
        val days = ChronoUnit.DAYS.between(EPOCH, date)
        return (if (date.isBefore(MARCH_1900)) days - 1 else days).toDouble()
    }

    /** A number for a field: "2", "2.5" (no trailing zeros), in the device's notation. */
    fun format(value: Double, locale: Locale): String {
        val format = NumberFormat.getNumberInstance(locale).apply {
            isGroupingUsed = false
            maximumFractionDigits = 10
        }
        return format.format(value)
    }

    /** Day 0 of the 1900 date system as Excel counts dates from March 1900 (its 1900-02-29 shifts them by one). */
    private val EPOCH: LocalDate = LocalDate.of(1899, 12, 30)
    private val MARCH_1900: LocalDate = LocalDate.of(1900, 3, 1)
}
