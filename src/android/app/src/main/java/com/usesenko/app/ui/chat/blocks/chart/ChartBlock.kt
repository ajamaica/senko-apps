package com.usesenko.app.ui.chat.blocks.chart

import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.parseLenientTime
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import java.time.ZoneId

enum class ChartKind { LINE, BAR, AREA, POINT }
enum class ChartXType { TIME, CATEGORY, NUMBER }

sealed interface ChartX {
    data class Time(val epochMs: Long) : ChartX
    data class Category(val label: String) : ChartX
    data class Num(val value: Double) : ChartX
}

data class ChartPoint(val x: ChartX, val y: Double)
data class ChartSeries(val name: String, val points: List<ChartPoint>)

/** A chart to draw: parsed from a ```chart fence or built in code (weather). Every series needs ≥ 1 point. */
data class ChartSpec(
    val title: String?,
    val kind: ChartKind,
    val xType: ChartXType,
    val xLabel: String?,
    val yLabel: String?,
    val yUnit: String?,
    val series: List<ChartSeries>,
)

/** Parser for ```chart fenced blocks. Contract: src/shared/blocks/chart/README.md. */
object ChartBlock {
    const val MAX_BYTES = 32768
    const val MAX_SERIES = 4
    const val MAX_POINTS = 500
    const val MAX_TITLE = 80
    const val MAX_LABEL = 40
    const val MAX_UNIT = 16
    const val MAX_NAME = 40
    const val MAX_CATEGORY = 40

    fun parse(text: String): ChartSpec? = parse(text, ZoneId.systemDefault())

    /** [zone] applies to time values without an offset (tests pass UTC). */
    fun parse(text: String, zone: ZoneId): ChartSpec? {
        if (text.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
        val o = runCatching { JSONObject(text.trim()) }.getOrNull() ?: return null
        val rawSeries = o.optJSONArray("series").lenientList(Int.MAX_VALUE) { it as? JSONObject }
        val xObj = o.opt("x") as? JSONObject
        val yObj = o.opt("y") as? JSONObject
        val xType = (xObj?.opt("type") as? String)
            ?.let { t -> ChartXType.entries.firstOrNull { it.name.equals(t, ignoreCase = true) } }
            ?: inferXType(rawSeries)
        val series = mutableListOf<ChartSeries>()
        val used = mutableSetOf<String>()
        var total = 0
        for (s in rawSeries) {
            if (series.size >= MAX_SERIES || total >= MAX_POINTS) break
            // Filter for validity first, then cut to the remaining budget (document order).
            val points = (s.opt("points") as? JSONArray).lenientList(MAX_POINTS - total) { point(it, xType, zone) }
            if (points.isEmpty()) continue
            val base = (s.opt("name") as? String)?.trimmedTruncated(MAX_NAME) ?: "Series ${series.size + 1}"
            var name = base
            var n = 2
            while (name in used) { name = "$base $n"; n++ }
            used += name
            series += ChartSeries(name, points)
            total += points.size
        }
        if (series.isEmpty()) return null
        val kind = (o.opt("kind") as? String)
            ?.let { k -> ChartKind.entries.firstOrNull { it.name.equals(k, ignoreCase = true) } } ?: ChartKind.LINE
        return ChartSpec(
            title = (o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE),
            kind = kind,
            xType = xType,
            xLabel = (xObj?.opt("label") as? String)?.trimmedTruncated(MAX_LABEL),
            yLabel = (yObj?.opt("label") as? String)?.trimmedTruncated(MAX_LABEL),
            yUnit = (yObj?.opt("unit") as? String)?.trimmedTruncated(MAX_UNIT),
            series = series,
        )
    }

    /** Epoch ms for the chart `time` grammar (date-only allowed); see [parseLenientTime]. */
    fun parseTime(s: String, zone: ZoneId = ZoneId.systemDefault()): Long? = parseLenientTime(s, zone)

    /** Exactly `[x, y]` with a numeric y (Boolean is not a Number) and a number or string x. */
    private fun rawPair(item: Any?): Pair<Any, Double>? {
        val a = item as? JSONArray ?: return null
        if (a.length() != 2) return null
        val x = a.opt(0)?.takeIf { it is Number || it is String } ?: return null
        val y = (a.opt(1) as? Number)?.toDouble() ?: return null
        return x to y
    }

    private fun point(item: Any?, xType: ChartXType, zone: ZoneId): ChartPoint? {
        val (x, y) = rawPair(item) ?: return null
        if (!y.isFinite()) return null
        val cx: ChartX = when (xType) {
            ChartXType.NUMBER -> (x as? Number)?.toDouble()?.takeIf { it.isFinite() }?.let { ChartX.Num(it) }
            ChartXType.CATEGORY -> (x as? String)?.trimmedTruncated(MAX_CATEGORY)?.let { ChartX.Category(it) }
            ChartXType.TIME -> (x as? String)?.let { parseTime(it, zone) }?.let { ChartX.Time(it) }
        } ?: return null
        return ChartPoint(cx, y)
    }

    /** First `[x, y]` with a finite numeric y across all series, in document order: number → NUMBER, time string → TIME, else CATEGORY. */
    private fun inferXType(series: List<JSONObject>): ChartXType {
        for (s in series) {
            val arr = s.opt("points") as? JSONArray ?: continue
            val first = (0 until arr.length()).asSequence()
                .mapNotNull { rawPair(arr.opt(it)) }
                .firstOrNull { it.second.isFinite() } ?: continue
            val x = first.first
            return when {
                x is Number -> ChartXType.NUMBER
                parseTime(x as String) != null -> ChartXType.TIME
                else -> ChartXType.CATEGORY
            }
        }
        return ChartXType.CATEGORY
    }
}
