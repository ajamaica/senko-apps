package com.usesenko.app.ui.chat.blocks.chart

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneOffset

class ChartPlotTest {
    private val us = java.util.Locale.US
    private val skeletons = mutableListOf<String>()
    /** JVM stand-in for Android's best-pattern lookup. */
    private val patterns: (java.util.Locale, String) -> String = { locale, skeleton ->
        skeletons += skeleton
        val french = locale.language == "fr"
        when (skeleton) {
            "MMMd" -> if (french) "d MMM" else "MMM d"
            else -> if (french) "d MMM HH:mm" else "MMM d, h:mm a"
        }
    }

    private fun plot(name: String): ChartPlot {
        val path = "shared/blocks/chart/fixtures/$name"
        val text = File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
        return ChartPlot(requireNotNull(ChartBlock.parse(text, ZoneOffset.UTC)) { name }, patterns)
    }

    private fun spec(name: String): ChartSpec {
        val path = "shared/blocks/chart/fixtures/$name"
        val text = File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
        return requireNotNull(ChartBlock.parse(text, ZoneOffset.UTC))
    }

    @Test fun timeSeries() {
        val p = plot("valid.json")
        assertEquals(listOf(20721.0, 20722.0, 20723.0), p.xs)
        assertEquals(1.0, p.step, 0.0)
        assertEquals(20720.5, p.domain.start, 0.0)
        assertEquals(20723.5, p.domain.endInclusive, 0.0)
        assertFalse(p.showsTimeOfDay)
        assertEquals("Steps (steps) · Day", p.axisCaption)
        assertEquals(1.0, p.maxZoom, 0.0)
        assertEquals(1, p.labelSpacing(4))
    }

    @Test fun irregularTimeUsesSmallestGap() {
        val p = plot("wrong_x_type.json")
        assertEquals(20727.302083333332 - 20726.604169560185, p.step, 1e-9)
        assertTrue(p.showsTimeOfDay)
    }

    @Test fun categories() {
        val p = plot("multi_series.json")
        assertEquals(listOf("Q1", "Q2", "Q3", "Q4", "Q5"), p.categories)
        assertEquals(listOf(0.0, 1.0, 2.0, 3.0, 4.0), p.xs)
        assertEquals("Q4", p.label(3.0))
        assertEquals("", p.label(7.0))
        assertEquals("", p.label(Double.NaN))
        assertEquals(5, p.rows.size)
        assertEquals(ChartPlot.Row(3.0, "Q4", listOf(170.0, null)), p.rows[3])
        assertEquals(listOf(null, 181.0), p.rows[4].values)
        assertEquals(ChartPlot.Selection(3.0, "Q4", listOf(ChartPlot.Value(0, "2025", 170.0))), p.selection(2.6))
        assertEquals("Q1\n2025: 120 USD\n2026: 140 USD", p.tooltip(0.2))
        assertEquals("Revenue (USD) · Quarter", p.axisCaption)
    }

    @Test fun numbersAndZoom() {
        assertEquals(1.5, plot("number_x.json").step, 0.0)
        val p = plot("limits.json")
        assertEquals(1.0, p.step, 0.0)
        assertEquals(-0.5, p.domain.start, 0.0)
        assertEquals(149.5, p.domain.endInclusive, 0.0)
        assertEquals(37.5, p.maxZoom, 0.0)
        assertEquals(25, p.labelSpacing(6))
    }

    @Test fun axisLabelCountFollowsZoomAndCapsAtDistinctX() {
        val p = plot("limits.json")
        assertEquals(6, p.axisLabelCount(6, 1.0))
        assertEquals(6, p.axisLabelCount(6, 0.2)) // zoom below 1 clamps to 1
        assertEquals(24, p.axisLabelCount(6, 4.0))
        assertEquals(150, p.axisLabelCount(6, 37.5)) // base x max zoom 225 capped by 150 distinct x
        assertEquals(150, p.axisLabelCount(6, 1000.0)) // zoom clamps to maxZoom
        val v = plot("valid.json")
        assertEquals(3, v.axisLabelCount(6, 1.0)) // capped by 3 distinct x
        assertEquals(2, plot("multi_series.json").axisLabelCount(1, 1.0)) // at least 2
    }

    @Test fun barsShareEightyPercentOfStep() {
        // thickness 8, one series: group 8 -> gap 2 -> 8 / 10 = 80%. Two series: group 16 -> gap 4 -> 16 / 20.
        assertEquals(2f, plot("valid.json").barGroupSpacing(8f), 1e-6f)
        assertEquals(4f, plot("multi_series.json").barGroupSpacing(8f), 1e-6f)
    }

    @Test fun dateLabelsUseLocaleSkeletonPatterns() {
        val v = plot("valid.json")
        assertEquals("Sep 25", v.label(20721.0, ZoneOffset.UTC, us))
        assertEquals(listOf("MMMd"), skeletons)
        assertEquals("25 sept.", v.label(20721.0, ZoneOffset.UTC, java.util.Locale.FRANCE))
        skeletons.clear()
        assertEquals("Sep 30, 12:00 AM", plot("wrong_x_type.json").label(20726.0, ZoneOffset.UTC, us))
        assertEquals(listOf("MMMdjmm"), skeletons)
        assertEquals("30 sept. 00:00", plot("wrong_x_type.json").label(20726.0, ZoneOffset.UTC, java.util.Locale.FRANCE))
    }

    @Test fun formatsValues() {
        val v = plot("valid.json")
        assertEquals("1,234.57 steps", v.formatY(1234.567, us))
        assertEquals("1.234,57 steps", v.formatY(1234.567, java.util.Locale.GERMANY))
        assertEquals("2.5", plot("number_x.json").label(2.5, locale = us))
    }

    @Test fun negativeZeroXIsNormalized() {
        val s = requireNotNull(ChartBlock.parse("""{"series":[{"points":[[-0.0,1],[0,2]]}]}"""))
        assertEquals(listOf(0.0), ChartPlot(s, patterns).xs)
        assertEquals("0", ChartPlot(s, patterns).label(ChartPlot(s, patterns).xs[0], locale = us))
    }

    @Test fun cardMetrics() {
        assertEquals(206, ChartCardMetrics.bodyHeightDp(spec("valid.json")))
        assertEquals(226, ChartCardMetrics.bodyHeightDp(spec("multi_series.json")))
        assertEquals(184, ChartCardMetrics.bodyHeightDp(spec("number_x.json")))
        assertEquals(180, ChartCardMetrics.chartHeightDp(spec("multi_series.json")))
    }
}
