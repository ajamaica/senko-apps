package com.usesenko.app.code

import com.usesenko.app.code.core.CodeLineCache
import com.usesenko.app.code.core.CodeLineChange
import com.usesenko.app.code.core.CodeSpan
import com.usesenko.app.code.core.CodeStyledLine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [CodeLineCache] on the JVM over an in-memory line source that counts its calls (the engine's SE_LINES answers the
 * same way: `count` lines from `first`, fewer at the end). iOS twin: SenkoTests/Code/CodeLineCacheTests.swift.
 */
class CodeLineCacheTest {
    /** A 5,000-line buffer, "line 0" … "line 4999", recording every fetch. */
    private class Source(lines: Int) {
        val text = MutableList(lines) { "line $it" }
        val calls = mutableListOf<Pair<Int, Int>>()

        fun fetch(first: Int, count: Int): List<CodeStyledLine> {
            calls += first to count
            return text.subList(first, minOf(text.size, first + count)).map { CodeStyledLine(it, emptyList()) }
        }
    }

    @Test
    fun cacheFetchesByPageAndAppliesChanges() {
        val source = Source(5_000)
        val cache = CodeLineCache(lineCount = 5_000, page = 200, fetch = source::fetch)
        assertEquals(5_000, cache.lineCount)

        // One run of 64 from line 4,000 (inside its page), and nothing more for lines in it.
        assertEquals("line 4000", cache.line(4_000)?.text)
        assertEquals(listOf(4_000 to CodeLineCache.RUN), source.calls)
        assertEquals("line 4050", cache.line(4_050)?.text)
        assertEquals(1, source.calls.size)

        // The first page, then a change at line 10: one line became two.
        assertEquals("line 5", cache.line(5)?.text)
        assertEquals(2, source.calls.size)
        source.text[10] = "ten a"
        source.text.add(11, "ten b")
        cache.apply(CodeLineChange(first = 10, removed = 1, inserted = 2))
        assertEquals(5_001, cache.lineCount)

        // Later lines moved down by one and were not fetched again, in both pages.
        assertEquals("line 11", cache.line(12)?.text)
        assertEquals("line 4000", cache.line(4_001)?.text)
        assertEquals("line 4050", cache.line(4_051)?.text)
        assertEquals("line 9", cache.line(9)?.text)
        assertEquals(2, source.calls.size)

        // Only the two changed lines are fetched again, in one call.
        assertEquals("ten a", cache.line(10)?.text)
        assertEquals(3, source.calls.size)
        assertEquals(10 to 2, source.calls.last())
        assertEquals("ten b", cache.line(11)?.text)
        assertEquals(3, source.calls.size)

        // Past the end there is no line and no call.
        assertNull(cache.line(5_001))
        assertNull(cache.line(-1))
        assertEquals(3, source.calls.size)
    }

    /** Plain reads evict too: reading every page of a long file in turn keeps the cache bounded. */
    @Test
    fun readsAloneStayBounded() {
        val source = Source(150_000)
        val cache = CodeLineCache(lineCount = 150_000, page = 200, fetch = source::fetch)
        cache.prefetch(1_000..1_040)
        for (line in 0 until 150_000 step 997) cache.line(line)
        assertTrue("kept ${cache.cachedLines}", cache.cachedLines <= cache.keepLimit + cache.page)
        // The focus window (what is on screen plus a page each way) survives the eviction.
        val before = source.calls.size
        cache.line(1_020)
        assertEquals(before, source.calls.size)
    }

    @Test
    fun resetForgetsAndRefreshReportsChanges() {
        val source = Source(10)
        val cache = CodeLineCache(lineCount = 10, page = 200, fetch = source::fetch)
        assertEquals("line 3", cache.line(3)?.text)
        source.text[3] = "changed"
        assertTrue(cache.refresh(0..9))
        assertEquals("changed", cache.line(3)?.text)
        cache.reset(lineCount = 0)
        assertEquals(1, cache.lineCount)
        assertEquals(0, cache.cachedLines)
    }

    /** Highlight refresh keeps the kept line objects when nothing changed, so the editor keeps every layout (I7). */
    @Test
    fun refreshKeepsEqualLinesAsTheSameObjects() {
        val source = Source(50)
        val cache = CodeLineCache(lineCount = 50, page = 200, fetch = source::fetch)
        cache.prefetch(0..20)
        val kept = (0..20).map { cache.line(it) }
        assertFalse(cache.refresh(0..20))
        (0..20).forEach { assertSame(kept[it], cache.line(it)) }
        source.text[4] = "four"
        assertTrue(cache.refresh(0..20))
        assertSame(kept[3], cache.line(3))
        assertEquals("four", cache.line(4)?.text)
    }

    /** An unstyled answer keeps the highlighted copy of the same text and is asked for again until styled. */
    @Test
    fun unstyledLinesKeepTheirHighlightsUntilStyled() {
        var styled = true
        val span = listOf(CodeSpan(0, 4, 1))
        val cache = CodeLineCache(10, 200, { first, count, _ ->
            (first until first + count).map { CodeStyledLine("line $it", if (styled) span else emptyList(), styled = styled) }
        })
        val before = cache.line(2)
        assertFalse(cache.hasUnstyled(0..9))
        styled = false
        cache.refresh(0..9)
        assertSame(before, cache.line(2))
        assertTrue(cache.hasUnstyled(0..9))
        styled = true
        cache.refresh(0..9, budgetMs = CodeLineCache.PUMP_BUDGET_MS)
        assertFalse(cache.hasUnstyled(0..9))
    }

    /** A scroll by one line at a time fetches a page every half page, not a call per line (perf 7). */
    @Test
    fun prefetchHasAHysteresis() {
        val source = Source(10_000)
        val cache = CodeLineCache(lineCount = 10_000, page = 200, fetch = source::fetch)
        cache.prefetch(1_000..1_040)
        val first = source.calls.size
        for (top in 1_001..1_099) cache.prefetch(top..top + 40)
        assertTrue("calls ${source.calls.size - first}", source.calls.size - first <= 1)
    }

    /** The first frame reads only what it draws (perf 6). */
    @Test
    fun ensureReadsOnlyTheVisibleLines() {
        val source = Source(10_000)
        val cache = CodeLineCache(lineCount = 10_000, page = 200, fetch = source::fetch)
        cache.ensure(500..540)
        assertEquals(listOf(500 to 41), source.calls)
    }

    /** A line cut for drawing is read whole for a copy. */
    @Test
    fun wholeTextReadsACutLineAgain() {
        val long = "x".repeat(30)
        val cache = CodeLineCache(1, 200, { _, _, _ -> listOf(CodeStyledLine(long.take(10), emptyList(), length = 30)) },
            fullText = { long })
        assertTrue(cache.line(0)!!.isCut)
        assertEquals(long, cache.wholeText(0))
    }
}
