package com.usesenko.app.ui.chat.blocks.chart

import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/** Numeric plotting model (contract: src/shared/blocks/chart/README.md, "Plotting"). Mirrors ChartPlot in ChartBlock.swift. */
class ChartPlot(spec: ChartSpec, private val patternFor: (Locale, String) -> String = ::devicePattern) {
    data class Point(val x: Double, val y: Double)
    data class Series(val name: String, val points: List<Point>)
    data class Value(val seriesIndex: Int, val name: String, val y: Double)
    data class Selection(val x: Double, val label: String, val values: List<Value>)
    data class Row(val x: Double, val label: String, val values: List<Double?>)

    val xType: ChartXType = spec.xType
    val yUnit: String? = spec.yUnit
    val categories: List<String> =
        if (spec.xType == ChartXType.CATEGORY) {
            spec.series.flatMap { s -> s.points.mapNotNull { (it.x as? ChartX.Category)?.label } }.distinct()
        } else emptyList()
    private val categoryIndex: Map<String, Double> = categories.withIndex().associate { (i, c) -> c to i.toDouble() }
    /** Points sorted by x per series; the sort is stable, so equal x keep document order. */
    val series: List<Series> = spec.series.map { s ->
        Series(s.name, s.points.map { Point(plotX(it.x) + 0.0, it.y) }.sortedBy { it.x })
    }
    /** Distinct plotted x values, ascending. */
    val xs: List<Double> = series.flatMap { s -> s.points.map { it.x } }.distinct().sorted()
    val step: Double = stepFor(xs, spec.xType == ChartXType.CATEGORY)
    val domain: ClosedFloatingPointRange<Double> =
        ((xs.firstOrNull() ?: 0.0) - step / 2)..((xs.lastOrNull() ?: 0.0) + step / 2)
    val maxZoom: Double = max(1.0, (domain.endInclusive - domain.start) / (step * 4))
    val showsTimeOfDay: Boolean = xType == ChartXType.TIME && step < TIME_OF_DAY_STEP
    val axisCaption: String? = listOfNotNull(
        spec.yLabel?.let { l -> spec.yUnit?.let { "$l ($it)" } ?: l } ?: spec.yUnit,
        spec.xLabel,
    ).joinToString(" · ").ifEmpty { null }
    val rows: List<Row> by lazy {
        xs.map { x -> Row(x, label(x), series.map { s -> s.points.firstOrNull { it.x == x }?.y }) }
    }

    private fun plotX(x: ChartX): Double = when (x) {
        is ChartX.Time -> x.epochMs / MS_PER_DAY
        is ChartX.Category -> categoryIndex[x.label] ?: 0.0
        is ChartX.Num -> x.value
    }

    /** X label: category text, abbreviated month + day (+ time of day when step < 0.9 days), or a locale number. */
    fun label(x: Double, zone: ZoneId = ZoneId.systemDefault(), locale: Locale = Locale.getDefault()): String {
        if (!x.isFinite() || abs(x) >= 1e12) return ""
        return when (xType) {
            ChartXType.CATEGORY -> categories.getOrNull(x.roundToInt()) ?: ""
            ChartXType.TIME -> {
                val at = Instant.ofEpochMilli((x * MS_PER_DAY).roundToLong()).atZone(zone)
                val skeleton = if (showsTimeOfDay) SKELETON_DAY_TIME else SKELETON_DAY
                DateTimeFormatter.ofPattern(patternFor(locale, skeleton), locale).format(at)
            }
            ChartXType.NUMBER -> number(x, locale)
        }
    }

    fun formatY(y: Double, locale: Locale = Locale.getDefault()): String =
        number(y, locale).let { v -> yUnit?.let { "$v $it" } ?: v }

    fun selection(near: Double): Selection? {
        val x = xs.minByOrNull { abs(it - near) } ?: return null
        val values = series.mapIndexedNotNull { i, s -> s.points.firstOrNull { it.x == x }?.let { Value(i, s.name, it.y) } }
        return Selection(x, label(x), values)
    }

    /** "<x label>\n<name>: <value>" per series (just "<value>" for a single series). */
    fun tooltip(near: Double): String? = selection(near)?.let { sel ->
        (listOf(sel.label) + sel.values.map { if (series.size > 1) "${it.name}: ${formatY(it.y)}" else formatY(it.y) })
            .joinToString("\n")
    }

    /** Steps between x-axis labels so at most [maxLabels] fit the domain. */
    fun labelSpacing(maxLabels: Int): Int =
        max(1, ceil((domain.endInclusive - domain.start) / step / max(1, maxLabels)).toInt())

    /**
     * Axis label budget that follows the zoom: [base] labels at zoom 1, proportionally more when zoomed in
     * (the visible window shrinks), at least 2 and never above the number of distinct x values.
     * Mirrors `axisLabelCount` in ChartBlockViews.swift.
     */
    fun axisLabelCount(base: Int, zoom: Double): Int {
        val scaled = max(2, (base * min(max(zoom, 1.0), maxZoom)).roundToInt())
        return min(scaled, max(xs.size, 1))
    }

    /**
     * Gap between bar groups so each group of all series fills 80% of an x step. Vico scales bar thickness and the
     * gap together when zooming, so a fixed ratio keeps the 80% share at every zoom. [thickness] is one bar's width.
     */
    fun barGroupSpacing(thickness: Float): Float = thickness * max(series.size, 1) * (1f / BAR_GROUP_SHARE - 1f)

    companion object {
        /** Locale skeletons: abbreviated month + day, and the same with hour and minute (device 12/24 h). */
        const val SKELETON_DAY = "MMMd"
        const val SKELETON_DAY_TIME = "MMMdjmm"

        /** Device-locale pattern for [skeleton] (reorders month/day per locale); plain fallback where Android's API is unavailable. */
        fun devicePattern(locale: Locale, skeleton: String): String =
            runCatching { android.text.format.DateFormat.getBestDateTimePattern(locale, skeleton) }.getOrNull()?.takeIf { it.isNotEmpty() }
                ?: if (skeleton == SKELETON_DAY_TIME) "MMM d, HH:mm" else "MMM d"

        const val MS_PER_DAY = 86_400_000.0
        const val MAX_STEPS = 500.0
        const val TIME_OF_DAY_STEP = 0.9
        const val BAR_GROUP_SHARE = 0.8f

        fun stepFor(xs: List<Double>, category: Boolean): Double {
            if (category || xs.size < 2) return 1.0
            val minDelta = xs.zipWithNext { a, b -> b - a }.filter { it > 0 }.minOrNull() ?: return 1.0
            return max(minDelta, (xs.last() - xs.first()) / MAX_STEPS)
        }

        private fun number(v: Double, locale: Locale): String =
            NumberFormat.getNumberInstance(locale).apply { minimumFractionDigits = 0; maximumFractionDigits = 2 }.format(v)
    }
}

/** Fixed chart card size (dp), computed from the spec (contract: "Card"). */
object ChartCardMetrics {
    fun chartHeightDp(spec: ChartSpec): Int = 160 + if (spec.series.size > 1) 20 else 0
    fun bodyHeightDp(spec: ChartSpec): Int = 24 + (if (spec.title != null) 22 else 0) + chartHeightDp(spec)
}
