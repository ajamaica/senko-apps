package com.usesenko.app.ui.chat.text

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class MarkdownBlockParserTest {

    private fun parse(s: String) = MarkdownBlockParser.parse(s)

    @Test
    fun `line shapes are classified in priority order`() {
        val kinds = parse("# h\n---\n![a](x.mp3)\n> q\n- [ ] t\n- b\n1. n\n\npara").map { it::class.simpleName }
        assertEquals(listOf("Heading", "HorizontalRule", "Audio", "BlockQuote", "TaskList", "UnorderedList", "OrderedList", "Paragraph"), kinds)
    }

    @Test
    fun `headings need a space after the hashes, except a lone hash`() {
        assertTrue(LineShapes.isHeading("#"))
        assertTrue(LineShapes.isHeading("## a"))
        assertTrue(LineShapes.isHeading("####### a"))
        assertTrue(!LineShapes.isHeading("##"))
        assertTrue(!LineShapes.isHeading("#a"))
        val h = parse("####### deep").single() as MdBlock.Heading
        assertEquals(6, h.level)
        assertEquals("# deep", h.text)
    }

    @Test
    fun `an unclosed display dollar is a paragraph and the next lines parse normally`() {
        val blocks = parse("\$\$ open\n\n# Title")
        assertEquals("\$\$ open", (blocks[0] as MdBlock.Paragraph).raw)
        assertTrue(blocks[1] is MdBlock.Heading)
    }

    @Test
    fun `a dollar closer inside a later fence is not taken`() {
        val blocks = parse("\$\$ a\n```\n\$\$\n```")
        assertTrue(blocks[0] is MdBlock.Paragraph)
        assertTrue(blocks[1] is MdBlock.CodeBlock)
    }

    @Test
    fun `multi-line display math keeps raw lines and trims the body`() {
        val m = parse("\$\$\n x^2 \n\$\$").single() as MdBlock.MathDisplay
        assertEquals("x^2", m.latex)
        assertEquals("\$\$\n x^2 \n\$\$", m.raw)
    }

    @Test
    fun `an unterminated fence runs to the end`() {
        val c = parse("```js\na\nb").single() as MdBlock.CodeBlock
        assertEquals("js", c.language)
        assertEquals("a\nb", c.code)
    }

    @Test
    fun `table cells keep empty leading cells and drop separator rows`() {
        val t = parse("| | a |\n|---|---|\n| 1 | 2 |").single() as MdBlock.Table
        assertEquals(listOf("", "a"), t.headers)
        assertEquals(listOf(listOf("1", "2")), t.rows)
    }

    @Test
    fun `deeper list lines fold into the previous item`() {
        val l = parse("- a\n  more\n  - nested\n- b").single() as MdBlock.UnorderedList
        assertEquals(listOf("a\nmore\n- nested", "b"), l.items.map { it.text })
        assertEquals("- a\n- b", l.raw)
    }

    @Test
    fun `ordered lists start at their first number`() {
        assertEquals(7, (parse("7. a\n8. b").single() as MdBlock.OrderedList).startNum)
    }

    @Test
    fun `playable inline media and wide inline math get their own blocks`() {
        val kinds = parse("see ![v](a.mp4) then \$\\frac{a}{b}\$ end").map { it::class.simpleName }
        assertEquals(listOf("Paragraph", "Video", "Paragraph", "MathDisplay", "Paragraph"), kinds)
        assertEquals(1, parse("image ![p](a.png) stays").size)
    }

    @Test
    fun `quotes parse their inner blocks`() {
        val q = parse("> # t\n> - a").single() as MdBlock.BlockQuote
        assertEquals(listOf("Heading", "UnorderedList"), q.innerBlocks.map { it::class.simpleName })
    }

    @Test
    fun `the pulse fires every 64 lines and can stop a parse`() {
        var pulses = 0
        parse("a\n\n".repeat(100)).also { assertEquals(100, it.size) }
        MarkdownBlockParser.parse("x\n\n".repeat(100)) { pulses++ }
        assertEquals(200 / 64, pulses)
        try {
            MarkdownBlockParser.parse("#tag") { throw IllegalStateException("stop") }
            fail("a #tag line never finishes")
        } catch (e: IllegalStateException) {
            assertEquals("stop", e.message)
        }
    }

    @Test
    fun `media kind follows the decoded extension`() {
        assertEquals("mp4", MediaKind.extension("senko://a/foo%23China.MP4"))
        assertEquals("", MediaKind.extension("noext"))
        assertTrue(MediaKind.blockFor("r", "a", "x.flac") is MdBlock.Audio)
        assertTrue(MediaKind.blockFor("r", "a", "x.webp") is MdBlock.Image)
    }
}
