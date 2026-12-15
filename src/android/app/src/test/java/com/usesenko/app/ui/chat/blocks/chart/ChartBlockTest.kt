package com.usesenko.app.ui.chat.blocks.chart

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId
import java.time.ZoneOffset

class ChartBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/chart/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun parse(name: String) = requireNotNull(ChartBlock.parse(fixture(name), ZoneOffset.UTC)) { name }

    private fun ms(x: ChartX) = (x as ChartX.Time).epochMs

    @Test fun parsesValidBlock() {
        val s = parse("valid.json")
        assertEquals("Daily steps", s.title)
        assertEquals(ChartKind.BAR, s.kind)
        assertEquals(ChartXType.TIME, s.xType)
        assertEquals("Day", s.xLabel)
        assertEquals("Steps", s.yLabel)
        assertEquals("steps", s.yUnit)
        assertEquals(listOf("Steps"), s.series.map { it.name })
        assertEquals(listOf(8012.0, 10450.0, 7300.0), s.series[0].points.map { it.y })
        assertEquals(listOf(1_790_294_400_000L, 1_790_380_800_000L, 1_790_467_200_000L), s.series[0].points.map { ms(it.x) })
    }

    @Test fun parsesCategorySeries() {
        val s = parse("multi_series.json")
        assertEquals(ChartKind.LINE, s.kind)
        assertEquals(ChartXType.CATEGORY, s.xType)
        assertEquals(listOf("2025", "2026"), s.series.map { it.name })
        assertEquals(ChartPoint(ChartX.Category("Q5"), 181.0), s.series[1].points.last())
    }

    @Test fun infersNumberXAndDefaultName() {
        val s = parse("number_x.json")
        assertEquals(ChartKind.POINT, s.kind)
        assertEquals(ChartXType.NUMBER, s.xType)
        assertNull(s.title)
        assertEquals(listOf("Series 1"), s.series.map { it.name })
        assertEquals(
            listOf(ChartPoint(ChartX.Num(1.0), 2.5), ChartPoint(ChartX.Num(2.5), 3.0), ChartPoint(ChartX.Num(4.0), 100.0)),
            s.series[0].points,
        )
    }

    @Test fun dropsPointsWithWrongXTypeOrBadValues() {
        val points = parse("wrong_x_type.json").series[0].points
        assertEquals(listOf(1.0, 4.0, 6.0, 7.0), points.map { it.y })
        assertEquals(listOf(1_790_294_400_000L, 1_790_416_800_000L, 1_790_778_600_250L, 1_790_838_900_000L), points.map { ms(it.x) })
    }

    @Test fun appliesLimits() {
        val s = parse("limits.json")
        assertEquals(80, s.title?.length)
        assertEquals(40, s.xLabel?.length)
        assertEquals(16, s.yUnit?.length)
        assertEquals(listOf(150, 150, 150, 50), s.series.map { it.points.size })
        assertEquals("Series name that is much too long 0Serie", s.series[0].name)
    }

    @Test fun rejectsInvalidBodies() {
        assertNull(ChartBlock.parse(fixture("partial.txt")))
        assertNull(ChartBlock.parse(fixture("malformed.json")))
        val oversize = fixture("oversize.json")
        assertTrue(oversize.toByteArray(Charsets.UTF_8).size > ChartBlock.MAX_BYTES)
        assertNull(ChartBlock.parse(oversize))
    }

    @Test fun unknownKindAndDuplicateNames() {
        val s = requireNotNull(ChartBlock.parse("""{"kind":"pie","series":[{"name":"A","points":[[1,1]]},{"name":"A","points":[[2,2]]},{"points":[[3,3]]}]}"""))
        assertEquals(ChartKind.LINE, s.kind)
        assertEquals(ChartXType.NUMBER, s.xType)
        assertEquals(listOf("A", "A 2", "Series 3"), s.series.map { it.name })
        assertEquals(ChartKind.BAR, ChartBlock.parse("""{"kind":"BAR","series":[{"points":[[1,1]]}]}""")?.kind)
    }

    @Test fun duplicateNamesGetFirstFreeSuffix() {
        assertEquals(listOf("A", "A 2", "A 2 2", "a"), parse("dup_names.json").series.map { it.name })
    }

    @Test fun capsAfterFilteringAndEmptySeriesUseNoSlot() {
        val s = parse("cap_order.json")
        assertEquals(listOf("Alpha", "Beta"), s.series.map { it.name })
        assertEquals(listOf(300, 200), s.series.map { it.points.size })
        assertEquals((0..199).map { it.toDouble() }, s.series[1].points.map { (it.x as ChartX.Num).value })
    }

    @Test fun infersXTypeAcrossSeriesSkippingInvalidElements() {
        // First series has no usable element; the first valid pair (a time string) decides.
        val t = requireNotNull(ChartBlock.parse("""{"series":[{"points":[[null,1],[true,2],["2026-10-01","3"]]},{"points":[["2026-10-01",1],["2026-10-02",2]]}]}""", ZoneOffset.UTC))
        assertEquals(ChartXType.TIME, t.xType)
        assertEquals(listOf(2), t.series.map { it.points.size }) // the first series has no valid point and is dropped
        // A non-time string infers category; a number x infers number even if later strings exist.
        assertEquals(ChartXType.CATEGORY, ChartBlock.parse("""{"series":[{"points":[["2026-13-40",1]]}]}""")?.xType)
        assertEquals(ChartXType.NUMBER, ChartBlock.parse("""{"series":[{"points":[[1,1],["2026-10-01",2]]}]}""")?.xType)
        // Explicit type wins; unknown type falls back to inference.
        assertEquals(ChartXType.CATEGORY, ChartBlock.parse("""{"x":{"type":"CATEGORY"},"series":[{"points":[["a",1]]}]}""")?.xType)
        assertEquals(ChartXType.NUMBER, ChartBlock.parse("""{"x":{"type":"log"},"series":[{"points":[[3,1]]}]}""")?.xType)
    }

    @Test fun rejectsInvalidXAndYShapes() {
        val pts = requireNotNull(ChartBlock.parse("""{"x":{"type":"number"},"series":[{"points":[[null,1],[true,1],[[1],1],[1,2,3],[1],[2,"3"],[3,false],[4,5]]}]}""")).series[0].points
        assertEquals(listOf(ChartPoint(ChartX.Num(4.0), 5.0)), pts)
    }

    @Test fun truncatesByCodePointsAndTrims() {
        val s = requireNotNull(ChartBlock.parse("""{"title":"  ${"😀".repeat(100)}  ","x":{"type":"category"},"series":[{"points":[["${"é".repeat(60)}",1]]}]}"""))
        assertEquals(80, s.title!!.codePointCount(0, s.title!!.length))
        assertEquals(40, (s.series[0].points[0].x as ChartX.Category).label.length)
    }

    @Test fun parseTimeGrammar() {
        val utc = ZoneOffset.UTC
        assertEquals(1_790_812_800_123L, ChartBlock.parseTime("2026-10-01T00:00:00.123999999Z", utc))
        assertEquals(1_790_812_800_100L, ChartBlock.parseTime("2026-10-01T00:00:00.1Z", utc))
        assertEquals(1_790_812_800_000L - 18 * 3_600_000L, ChartBlock.parseTime("2026-10-01T00:00+18:00", utc))
        assertEquals(1_790_812_800_000L + 18 * 3_600_000L, ChartBlock.parseTime("2026-10-01T00:00-18:00", utc))
        assertNotNull(ChartBlock.parseTime("2028-02-29", utc))
        assertNull(ChartBlock.parseTime("2027-02-29", utc))
        assertNull(ChartBlock.parseTime("0999-01-01", utc))
        assertNotNull(ChartBlock.parseTime("1000-01-01", utc))
        assertNull(ChartBlock.parseTime("2026-10-01T00:00+18:01", utc))
        assertNull(ChartBlock.parseTime("2026-10-01T00:00+17:60", utc))
        assertNull(ChartBlock.parseTime("2026-10-01T24:00", utc))
        assertNull(ChartBlock.parseTime("2026-10-01T00:60", utc))
        assertNull(ChartBlock.parseTime("2026-10-01t00:00", utc))
        assertNull(ChartBlock.parseTime("2026-10-01T00:00z", utc))
        assertNull(ChartBlock.parseTime("2026-10-01 00:00", utc))
        assertNull(ChartBlock.parseTime("2026-10-01T00:00:00.Z", utc))
        assertNull(ChartBlock.parseTime("2026-10-01\n", utc))
        assertNull(ChartBlock.parseTime("٢٠٢٦-10-01", utc))
    }

    @Test fun dstGapResolvesForward() {
        val ny = ZoneId.of("America/New_York")
        // 2026-03-08 02:30 does not exist in New York; it resolves forward to 03:30 EDT (07:30Z).
        assertEquals(1_772_955_000_000L, ChartBlock.parseTime("2026-03-08T02:30", ny))
    }

    @Test fun stableSortKeepsDocumentOrderForEqualX() {
        val s = requireNotNull(ChartBlock.parse("""{"series":[{"points":[[2,1],[1,10],[2,2],[1,20]]}]}"""))
        assertEquals(listOf(10.0, 20.0, 1.0, 2.0), ChartPlot(s).series[0].points.map { it.y })
    }

    @Test fun parseTimeUsesZoneOnlyWithoutOffset() {
        val mx = ZoneId.of("America/Mexico_City")
        assertEquals(1_790_834_400_000L, ChartBlock.parseTime("2026-10-01", mx))
        assertEquals(1_790_812_800_000L, ChartBlock.parseTime("2026-10-01T00:00:00Z", mx))
        assertNull(ChartBlock.parseTime("2026-13-01"))
        assertNull(ChartBlock.parseTime("2026-10-01T10:00:60Z"))
        assertNull(ChartBlock.parseTime("01/10/2026"))
    }

    @Test fun chartIsRegistered() {
        assertSame(ChartBlockRenderer, RichBlockRegistry.renderer("chart"))
    }
}
