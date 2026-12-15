package com.usesenko.app.code.senko

import com.usesenko.app.code.core.CodePos
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Kotlin port of iOS FileEditMatcher, FileReadWindow and CodeTextPositions (Phase 3 Task 6): the same results on the
 * cases iOS's matcher is built around (exact first, curly quotes, trailing and inner spaces folded, indentation kept,
 * the miss hint), the read window's cuts and its header, and UTF-16 positions.
 */
class CodeEditMatcherTest {
    private fun slice(text: String, ranges: List<IntRange>) = ranges.map { text.substring(it.first, it.last + 1) }

    @Test fun exactMatchesComeFirstAndDontOverlap() {
        val found = CodeEditMatcher.locate("aa", "aaaa a")
        assertTrue(found is CodeEditMatcher.Outcome.Exact)
        assertEquals(listOf(0..1, 2..3), (found as CodeEditMatcher.Outcome.Exact).ranges)
        assertEquals(emptyList<IntRange>(), CodeEditMatcher.occurrences("", "abc"))
    }

    @Test fun curlyQuotesAndSpacesFold() {
        val text = "say(“hello”)  \nlet  x =  1\n    indented   y\n"
        // Straight quotes match curly ones; the replacement covers the original characters.
        val quotes = CodeEditMatcher.locate("say(\"hello\")", text) as CodeEditMatcher.Outcome.Folded
        assertEquals(listOf("say(“hello”)"), slice(text, quotes.ranges))
        // A run of inner spaces is one; trailing spaces don't count.
        val inner = CodeEditMatcher.locate("let x = 1", text) as CodeEditMatcher.Outcome.Folded
        assertEquals(listOf("let  x =  1"), slice(text, inner.ranges))
        // Leading indentation is kept: four spaces still have to be four.
        val indented = CodeEditMatcher.locate("    indented y", text) as CodeEditMatcher.Outcome.Folded
        assertEquals(listOf("    indented   y"), slice(text, indented.ranges))
        assertTrue(CodeEditMatcher.locate("  indented y", text) is CodeEditMatcher.Outcome.Folded)
        assertTrue(CodeEditMatcher.locate(" indented  y", text) is CodeEditMatcher.Outcome.Folded)
        // Tabs are not spaces.
        assertTrue(CodeEditMatcher.locate("let\tx", text) is CodeEditMatcher.Outcome.Missing)
    }

    @Test fun foldKeepsWhereEachCharacterCameFrom() {
        val (folded, origins) = CodeEditMatcher.fold("a  b  \n  c’")
        assertEquals("a b\n  c'", folded)
        assertEquals(listOf(0, 1, 3, 6, 7, 8, 9, 10), origins.toList())
    }

    @Test fun aMissShowsTheClosestLinesOrTheFirstTwenty() {
        val long = "x".repeat(70)
        val text = (1..40).joinToString("\n") { if (it == 25) "line 25 $long" else "line $it" }
        // The first 60 (folded) characters of old_string anchor the hint.
        val near = CodeEditMatcher.locate("line 25 $long but then something else", text) as CodeEditMatcher.Outcome.Missing
        assertTrue(near.hint, near.hint.startsWith("Closest match in file (lines 15–35, normalized old_string anchor at line 25):\n15: line 15\n"))
        assertTrue(near.hint, near.hint.endsWith("Re-read the file and copy the exact bytes."))
        val far = CodeEditMatcher.locate("nothing like it", text) as CodeEditMatcher.Outcome.Missing
        assertEquals("First 20 lines:\n" + (1..20).joinToString("\n") { "$it: line $it" }, far.hint)
        assertTrue(CodeEditMatcher.locate("line 25 $long", text) is CodeEditMatcher.Outcome.Exact)
    }

    @Test fun readWindowCutsOnWholeLines() {
        val text = (1..10).joinToString("\n") { "l$it" }
        val all = CodeReadWindow.make(text, offset = 1, lineLimit = null, maxLength = 15_000, fromEnd = false)
        assertEquals("[a | 29 bytes | 10 lines | showing lines 1-10 of 10]", all.header("a", 29))
        val page = CodeReadWindow.make(text, offset = 3, lineLimit = 2, maxLength = 15_000, fromEnd = false)
        assertEquals("l3\nl4", page.text)
        assertEquals(3 to 4, page.firstLine to page.lastLine)
        val cut = CodeReadWindow.make(text, offset = 1, lineLimit = null, maxLength = 8, fromEnd = false)
        assertEquals("l1\nl2", cut.text)
        assertEquals("[a | 29 bytes | 10 lines | showing lines 1-2 of 10 | truncated at 8 chars, next_offset=3]", cut.header("a", 29))
        val tail = CodeReadWindow.make(text, offset = 1, lineLimit = 3, maxLength = 15_000, fromEnd = true)
        assertEquals("l8\nl9\nl10", tail.text)
        val tailCut = CodeReadWindow.make(text, offset = 1, lineLimit = null, maxLength = 7, fromEnd = true)
        assertEquals("l9\nl10", tailCut.text)
        assertEquals("[a | 29 bytes | 10 lines | showing lines 9-10 of 10 | truncated at 7 chars, retry with a smaller lines value]", tailCut.header("a", 29))
    }

    @Test fun positionsAreLinesAndUtf16Columns() {
        val text = "ab\n😀c\n"
        val index = CodeTextPositions(text)
        assertEquals(CodePos(0, 0), index.position(0))
        assertEquals(CodePos(0, 2), index.position(2))
        assertEquals(CodePos(1, 0), index.position(3))
        assertEquals(CodePos(1, 3), index.position(6))
        assertEquals(CodePos(2, 0), index.end)
    }
}
