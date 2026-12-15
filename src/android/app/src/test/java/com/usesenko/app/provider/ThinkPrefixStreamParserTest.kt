package com.usesenko.app.provider

import com.usesenko.app.provider.openai.ThinkPrefixStreamParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ThinkPrefixStreamParserTest {

    private data class Split(val visible: String, val thinking: String)

    /** Feeds every chunk, closes the turn, and joins everything the parser released. */
    private fun run(vararg chunks: String): Split {
        val parser = ThinkPrefixStreamParser()
        val outputs = chunks.map(parser::feed) + parser.finishTurn()
        return Split(outputs.joinToString("") { it.visible }, outputs.joinToString("") { it.thinking })
    }

    private class Row(val chunks: List<String>, val visible: String, val thinking: String?)

    private fun row(vararg chunks: String, visible: String, thinking: String?) = Row(chunks.toList(), visible, thinking)

    private val rows = listOf(
        row("<think>reasoning here</think>\n\nActual body text.", visible = "Actual body text.", thinking = "reasoning here"),
        row("<think>just planning</think>\n\n", visible = "", thinking = "just planning"),
        row("\n  <think>r</think>\n\nbody", visible = "body", thinking = "r"),
        row("Use the <think> tag to mark reasoning.", visible = "Use the <think> tag to mark reasoning.", thinking = ""),
        row("Intro text <think>not a prefix</think> tail", visible = "Intro text <think>not a prefix</think> tail", thinking = ""),
        row("<thi", "nk>abc</think>\n\nbody", visible = "body", thinking = "abc"),
        row("<think>abc</thi", "nk>\n\nbody", visible = "body", thinking = "abc"),
        row("<think>r</think>\n\nline one\n\nline two", visible = "line one\n\nline two", thinking = null),
        row("Hello, this is a normal reply.", visible = "Hello, this is a normal reply.", thinking = ""),
        row("Hel", "lo ", "world", "!", visible = "Hello world!", thinking = ""),
        row("  indented start", visible = "  indented start", thinking = null),
        row("<think>reasoning that never closes", visible = "", thinking = "reasoning that never closes"),
    )

    @Test
    fun `streamed replies split into visible text and a leading think block`() {
        for (case in rows) {
            val label = case.chunks.joinToString(" | ")
            val result = run(*case.chunks.toTypedArray())
            assertEquals("visible for [$label]", case.visible, result.visible)
            case.thinking?.let { assertEquals("thinking for [$label]", it, result.thinking) }
        }
    }

    @Test
    fun `thinking is released while the block is still open`() {
        val out = ThinkPrefixStreamParser().feed("<think>partial reasoning")
        assertTrue(out.thinking.isNotEmpty())
        assertEquals("", out.visible)
    }

    @Test
    fun `finishing a turn twice releases nothing more`() {
        val parser = ThinkPrefixStreamParser()
        parser.feed("<think>r</think>\n\nbody")
        assertEquals("", parser.finishTurn().thinking)
        val again = parser.finishTurn()
        assertEquals("", again.visible)
        assertEquals("", again.thinking)
    }

    @Test
    fun `ordinary text is released at once`() {
        val parser = ThinkPrefixStreamParser()
        assertEquals("Some text", parser.feed("Some text").visible)
        assertEquals("", parser.resolveAtToolBoundary().visible)
    }

    @Test
    fun `undecided whitespace is held until a tool boundary`() {
        val parser = ThinkPrefixStreamParser()
        assertEquals("", parser.feed("  ").visible)
        assertEquals("  ", parser.resolveAtToolBoundary().visible)
    }

    @Test
    fun `a partial open tag survives a tool boundary`() {
        val parser = ThinkPrefixStreamParser()
        parser.feed("<thi")
        assertEquals("", parser.resolveAtToolBoundary().visible)
        assertEquals("abc", parser.feed("nk>abc</think>\n\nbody").thinking)
    }
}
