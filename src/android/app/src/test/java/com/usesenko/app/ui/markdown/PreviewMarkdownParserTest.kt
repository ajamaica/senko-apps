package com.usesenko.app.ui.markdown

import com.usesenko.app.ui.markdown.MarkdownParser.Alignment
import com.usesenko.app.ui.markdown.MarkdownParser.Block
import com.usesenko.app.ui.markdown.MarkdownParser.ListItem
import org.junit.Assert.*
import org.junit.Test

class PreviewMarkdownParserTest {
    private fun parse(text: String) = MarkdownParser.parse(text)
    private fun math(text: String) = MarkdownParser.parseWithMath(text)
    private fun placeholder(index: Int) = "\uFFFCMATH$index\uFFFC"

    @Test fun `block starts and paragraph interruptions retain different rules`() {
        assertEquals(listOf(Block.Heading(2, "title ##")), parse("## title ###"))
        assertEquals(listOf(Block.Paragraph("plain\n## heading\n>\n1.compact\n1 item")),
            parse("plain\n## heading\n>\n1.compact\n1 item"))
        assertEquals(listOf(Block.Paragraph("plain"), Block.Heading(1, "heading"),
            Block.Blockquote(listOf(Block.Paragraph("quote"))), Block.NumberedList(1, listOf(ListItem("item")))),
            parse("plain\n# heading\n> quote\n1. item"))
        assertEquals(listOf(Block.Paragraph("#tag\n##")), parse("#tag\n##"))
    }

    @Test fun `fence closing requires exactly three backticks and preserves payload whitespace`() {
        assertEquals(listOf(Block.CodeBlock("kotlin", "  code\n````\n```text"), Block.Paragraph("after")),
            parse("  ```kotlin\n  code\n````\n```text\n```\nafter"))
        assertEquals(listOf(Block.CodeBlock("`js", "tail")), parse("````js\ntail"))
        assertEquals(listOf(Block.CodeBlock("", "tail\n")), parse("```\ntail\n"))
        assertEquals(listOf(Block.Paragraph("~~~\ntext\n~~~")), parse("~~~\ntext\n~~~"))
    }

    @Test fun `quote nesting keeps empty inner quotes`() {
        assertEquals(listOf(Block.Blockquote(listOf(Block.Blockquote(emptyList())))), parse("> >"))
        assertEquals(listOf(Block.Blockquote(listOf(Block.Heading(1, "h"), Block.BulletList(listOf(ListItem("a")))))),
            parse("> # h\n> - a"))
        assertEquals(listOf(Block.Paragraph(">nospace")), parse(">nospace"))
    }

    @Test fun `tables have priority over list and blank headers but not headings`() {
        assertEquals(listOf(Block.Table(listOf("- item"), listOf(Alignment.LEFT), emptyList())), parse("- item\n---"))
        assertEquals(listOf(Block.Table(listOf(""), listOf(Alignment.LEFT), emptyList())), parse("\n---"))
        assertEquals(listOf(Block.Heading(1, "header"), Block.ThematicBreak), parse("# header\n---"))
        assertEquals(listOf(Block.ThematicBreak), parse("* * *"))
    }

    @Test fun `table rows retain empty cells uneven widths alignments and fullwidth pipes`() {
        assertEquals(listOf(Block.Table(listOf("", "b"), listOf(Alignment.CENTER, Alignment.RIGHT),
            listOf(listOf("one"), listOf("a｜b", "", "c")))),
            parse("| | b |\n|:--:|---:|\n|one|\n|a｜b||c|"))
    }

    @Test fun `raw URL pipes use the historical single-level parenthesis protection`() {
        val table = parse("h|i\n--|--\n|[f](x/a|b.png)|tail|\n|a (note|b|\n|[x](a(b)|c)|tail|").single() as Block.Table
        assertEquals(listOf("[f](x/a|b.png)", "tail"), table.rows[0])
        assertEquals(listOf("a (note", "b"), table.rows[1])
        assertEquals(listOf("[x](a(b)", "c)", "tail"), table.rows[2])
    }

    @Test fun `bullet continuations preserve task state and fold nested markers with content`() {
        assertEquals(listOf(Block.BulletList(listOf(
            ListItem("done\ncontinuation\n- nested", true), ListItem("pending", false), ListItem("[x]"),
        ))), parse("- [X] done\n  continuation\n  - nested\n- [ ] pending\n- [x]"))
        assertEquals(listOf(Block.BulletList(listOf(ListItem("a\ncontinued"), ListItem("")))),
            parse("- a\n  continued\n  - "))
        assertEquals(listOf(Block.BulletList(listOf(ListItem("a\n")))), parse("- a\n  "))
    }

    @Test fun `numbered markers accept at most two digits and do not parse tasks`() {
        assertEquals(listOf(Block.NumberedList(7, listOf(ListItem("[x] literal"), ListItem("next"), ListItem("compact"))),
            Block.Paragraph("2020. year")), parse("7. [x] literal\n8) next\n9.compact\n2020. year"))
        assertEquals(listOf(Block.NumberedList(1, listOf(ListItem("item")))), parse("1 item"))
    }

    @Test fun `media uses the decoded final segment including literal query characters`() {
        assertEquals(listOf(Block.Video("clip", "senko://files/foo%23China.MP4")), parse("![clip](senko://files/foo%23China.MP4)"))
        assertEquals(listOf(Block.Audio("", "/tmp/bad%zz.wav")), parse("![](/tmp/bad%zz.wav)"))
        assertEquals(listOf(Block.Image("clip", "https://x/clip.mp4?token=1")), parse("![clip](https://x/clip.mp4?token=1)"))
        assertEquals(listOf(Block.Paragraph("see ![clip](a.mp4)")), parse("see ![clip](a.mp4)"))
    }

    @Test fun `all four math delimiters preserve span IDs and display promotion`() {
        val result = math("before ${'$'}x${'$'} and \\(y\\)\n\n${'$'}${'$'}z^2${'$'}${'$'}\n\n\\[a+b\\]")
        assertEquals(listOf("x", "y", "z^2", "a+b"), result.mathSpans.map { it.latex })
        assertEquals(listOf(false, false, true, true), result.mathSpans.map { it.isBlock })
        assertEquals((0..3).map(::placeholder), result.mathSpans.map { it.placeholder })
        assertEquals(listOf(Block.Paragraph("before ${placeholder(0)} and ${placeholder(1)}"),
            Block.MathBlock("z^2"), Block.MathBlock("a+b")), result.blocks)
    }

    @Test fun `code regions keep formulas literal across fences and unequal backtick runs`() {
        val source = "```\n${'$'}x${'$'}\n```\n\n~~~text\n${'$'}${'$'}y${'$'}${'$'}\n~~~~ trailing\n\n``a` ${'$'}z${'$'}`` ${'$'}q${'$'}"
        assertEquals(listOf("q"), math(source).mathSpans.map { it.latex })
        assertEquals(listOf("x"), math("` unmatched ${'$'}x${'$'}").mathSpans.map { it.latex })
        assertEquals(listOf("x"), math("`` ${'$'}x${'$'} ` unmatched").mathSpans.map { it.latex })
    }

    @Test fun `indented fences and backslash closers retain extraction-specific behavior`() {
        // The block parser accepts an indented fence; the math pass only recognizes
        // fences at column zero and otherwise treats backticks as inline-code runs.
        assertTrue(math("  ```\n${'$'}x${'$'}\n```").mathSpans.isEmpty())
        val source = "\\[a\n```\n\\]\n```\n"
        assertEquals(listOf("a\n```\n"), math(source).mathSpans.map { it.latex })
    }

    @Test fun `currency escaped dollars and Unicode variable names keep their distinctions`() {
        assertTrue(math("cost ${'$'}5 and ${'$'}10.99; \\${'$'}x").mathSpans.isEmpty())
        val result = math("${'$'}c${'$'} ${'$'}π${'$'} ${'$'}5${'$'} ${'$'}x+y${'$'}")
        assertEquals(listOf("c", "π", "x+y"), result.mathSpans.map { it.latex })
        assertTrue(math("${'$'}x ${'$'}").mathSpans.isEmpty())
        assertEquals(listOf("a\\\nb"), math("${'$'}a\\\nb${'$'}").mathSpans.map { it.latex })
    }

    @Test fun `multiline display rejects paragraph breaks but accepts a closing delimiter on its own line`() {
        assertTrue(math("${'$'}${'$'}start\n\nprose${'$'}${'$'}").mathSpans.none { it.isBlock })
        assertEquals(listOf("\n1 + 2 = 3\n"), math("${'$'}${'$'}\n1 + 2 = 3\n${'$'}${'$'}").mathSpans.map { it.latex })
        assertTrue(math("${'$'}${'$'}plain\nprose${'$'}${'$'}").mathSpans.none { it.isBlock })
    }

    @Test fun `blockquote markers are stripped only when every continuation line has one`() {
        assertEquals(listOf("\na^2\n"), math("> ${'$'}${'$'}\n> a^2\n> ${'$'}${'$'}").mathSpans.map { it.latex })
        assertEquals(listOf("\n> a+b\nbare\n"), math("\\[\n> a+b\nbare\n\\]").mathSpans.map { it.latex })
    }

    @Test fun `restoration promotes display math only inside paragraphs and blockquotes`() {
        val source = "# \\[heading\\]\n\n- \\[list\\]\n\n> \\[quote\\]\n\nleft \\[display\\] right"
        val result = math(source)
        assertEquals(listOf(Block.Heading(1, placeholder(0)), Block.BulletList(listOf(ListItem(placeholder(1)))),
            Block.Blockquote(listOf(Block.MathBlock("quote"))),
            Block.Paragraph("left"), Block.MathBlock("display"), Block.Paragraph(" right")), result.blocks)
        assertEquals(listOf(Block.Paragraph(placeholder(0))), math("${'$'}x${'$'}").blocks)
    }

    @Test fun `unknown placeholder-like text survives alongside real spans`() {
        val source = "${placeholder(99)} before \\[x\\] after"
        assertEquals(listOf(Block.Paragraph("${placeholder(99)} before"), Block.MathBlock("x"), Block.Paragraph(" after")),
            math(source).blocks)
    }

    @Test fun `long list continuations keep every line`() {
        val source = "- start\n" + (1..2000).joinToString("\n") { "  line $it" }
        val item = (parse(source).single() as Block.BulletList).items.single()
        assertEquals("start\n" + (1..2000).joinToString("\n") { "line $it" }, item.content)
    }
}
