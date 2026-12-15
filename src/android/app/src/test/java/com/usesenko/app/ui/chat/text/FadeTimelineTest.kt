package com.usesenko.app.ui.chat.text

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FadeTimelineTest {

    private var now = 1_000_000_000L
    private fun timeline() = FadeTimeline(clockNanos = { now })
    private fun ms(n: Long) = n * 1_000_000L

    @Test
    fun `words stagger across a window and ease out`() {
        val t = timeline()
        t.ingest("one two three")
        assertEquals(listOf(0L, 90L, 180L), t.active.map { it.delayMs })
        t.advance(now + ms(175))
        val first = t.active.first()
        // Ease-out cubic at t = 0.5: 1 - 0.5^3.
        assertEquals(0.875f, t.alphaOf(first), 0.001f)
        assertEquals(0f, t.alphaOf(t.active.last()), 0f)
        assertTrue(t.advance(now + ms(350 + 90)))
        assertEquals(1, t.active.size) // the first two words are done and gone
        assertFalse(t.advance(now + ms(10_000)))
    }

    @Test
    fun `a big batch shares the window and too many words stop fading`() {
        val t = timeline()
        t.ingest((1..10).joinToString(" ") { "w$it" })
        assertEquals(30L, t.active[1].delayMs)
        t.ingest(t.seen + " " + (11..161).joinToString(" ") { "w$it" })
        assertTrue(t.active.isEmpty())
    }

    @Test
    fun `whitespace-only growth fades nothing and divergence resets`() {
        val t = timeline()
        t.ingest("a")
        t.ingest("a   ")
        assertEquals(1, t.active.size)
        t.ingest("b")
        assertTrue(t.active.isEmpty())
        assertEquals("b", t.seen)
    }

    @Test
    fun `word ranges`() {
        assertEquals(listOf(2 to 5, 6 to 7), FadeTimeline.wordRanges("x abc d", 1))
        assertEquals(emptyList<Pair<Int, Int>>(), FadeTimeline.wordRanges(" \n\t", 0))
    }
}
