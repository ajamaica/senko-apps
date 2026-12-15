package com.usesenko.app.ui.chat.text

import androidx.compose.ui.unit.sp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InlineMathTest {

    @Test
    fun `dollar closer rules`() {
        assertEquals(2, InlineMath.dollarClose("\$x\$", 1))
        assertEquals(-1, InlineMath.dollarClose("\$x\ny\$", 1))
        assertEquals(-1, InlineMath.dollarClose("\$x\$\$", 1))
        assertEquals(5, InlineMath.dollarClose("\$a\\\$b\$", 1))
        // A `$` before a digit opens a price: "$3.78 … $336" pairs with nothing.
        assertEquals(-1, InlineMath.dollarClose("\$3.78 then \$336", 1))
        assertEquals(5, InlineMath.dollarClose("\$a \$5\$", 1))
    }

    @Test
    fun `math versus prose dollars`() {
        listOf("x", "ab", "pi", "x+y", "\\alpha", "a_1", "x^2", "{}", "αβ", "abc def").forEach { assertTrue(it, InlineMath.looksLikeMath(it)) }
        listOf("", " ", "5", "10.99", " x", "x ", "a.").forEach { assertFalse(it, InlineMath.looksLikeMath(it)) }
    }

    @Test
    fun `table pipes are not formulas, balanced bars are`() {
        assertTrue(InlineMath.isTablePipeArtifact("20| "))
        assertTrue(InlineMath.isTablePipeArtifact("|x"))
        assertFalse(InlineMath.isTablePipeArtifact("|x|"))
        assertFalse(InlineMath.isTablePipeArtifact("\\|v\\|"))
    }

    @Test
    fun `wide formulas`() {
        assertTrue(InlineMath.isWide("\\frac{a}{b}"))
        assertTrue(InlineMath.isWide("a".repeat(31)))
        assertFalse(InlineMath.isWide("x^2"))
    }

    @Test
    fun `collect skips currency but keeps the next span`() {
        assertEquals(listOf("x+y"), InlineMath.collect("cost \$5, and \$x+y\$"))
        assertEquals(listOf("a", "b"), InlineMath.collect("\\(a\\) and \$b\$ and \\\$c\$"))
    }

    @Test
    fun `placeholder estimate`() {
        val (w, h) = InlineMath.estimateSize("x", 16.sp)
        assertEquals(16f * 1.5f, w.value, 0.001f)
        assertEquals(16f * 1.7f, h.value, 0.001f)
        assertEquals(16f * 3.2f, InlineMath.estimateSize("\\sqrt[3]{x}", 16.sp).second.value, 0.001f)
        assertEquals(16f * 4.5f, InlineMath.estimateSize("\\begin{matrix}\\frac12\\end{matrix}", 16.sp).second.value, 0.001f)
        // \alpha counts as one glyph, braces as none: "\alpha{b}" = 2 glyphs → 1.9 em.
        assertEquals(16f * 1.9f, InlineMath.estimateSize("\\alpha{b}", 16.sp).first.value, 0.001f)
        assertEquals(16f * 22f, InlineMath.estimateSize("x".repeat(100), 16.sp).first.value, 0.001f)
    }

    @Test
    fun `split offset lands after a balanced line break outside the live margin`() {
        val head = "line one **bold**\nline two\n"
        val text = head + "x".repeat(300)
        assertEquals(head.length, InlineMath.safeSplitOffset(text))
        assertEquals(0, InlineMath.safeSplitOffset("short\ntext"))
        // An open bold before the break makes it unsafe.
        assertEquals(0, InlineMath.safeSplitOffset("a **open\n" + "y".repeat(300)))
        // A `**` inside closed code does not count.
        assertEquals(10, InlineMath.safeSplitOffset("`a**b` c\n\n" + "z".repeat(300)))
    }

    @Test
    fun `splitting at the safe offset never changes the spans`() {
        val colors = MarkdownCharacterisationAdapter.colors
        // No single `*`/`_`, no `\(` and no lone backtick: those are the known gaps pinned below.
        val pieces = listOf("**b**", "`c`", "[l](u)", "~~s~~", "\$x\$", "\\*", " ", "\n", "plain", "[", "](", ")", "__u__")
        var seed = 7L
        repeat(200) {
            val sb = StringBuilder()
            while (sb.length < 700) {
                seed = (seed * 6364136223846793005L + 1442695040888963407L)
                sb.append(pieces[((seed ushr 33) % pieces.size).toInt()])
            }
            val text = sb.toString()
            val cut = InlineMath.safeSplitOffset(text)
            if (cut > 0) {
                val whole = MarkdownDump.annotated(InlineMarkdown.parse(text, colors))
                val joined = MarkdownDump.annotated(
                    androidx.compose.ui.text.buildAnnotatedString {
                        append(InlineMarkdown.parse(text.substring(0, cut), colors))
                        append(InlineMarkdown.parse(text.substring(cut), colors))
                    },
                )
                assertEquals(text, whole, joined)
            }
        }
    }

    /**
     * Existing gaps (pinned, not fixed): the split offset does not track single `*`/`_` italics or
     * `\(…\)`, and both can span a line break; and it skips backtick spans everywhere, while inside a
     * link the parser's bracket search does not, so `[a](`)[b`)` hides a link that runs on past the line
     * break. On a long live paragraph the incremental parse then differs from the final full parse (the
     * styling changes when the reply finishes).
     */
    @Test
    fun `italic and paren math across a line break are split anyway (existing gap)`() {
        val colors = MarkdownCharacterisationAdapter.colors
        val samples = listOf("*a\n" + "x".repeat(300) + "*", "\\(a\n" + "x".repeat(300) + "\\)", "[a](`)[b`)\n" + "x".repeat(300) + "](u)")
        for (text in samples) {
            val cut = InlineMath.safeSplitOffset(text)
            assertTrue("splits inside the construct", cut in 1 until text.length)
            val whole = InlineMarkdown.parse(text, colors)
            val head = InlineMarkdown.parse(text.substring(0, cut), colors)
            val tail = InlineMarkdown.parse(text.substring(cut), colors)
            assertFalse(MarkdownDump.annotated(whole) == MarkdownDump.annotated(androidx.compose.ui.text.buildAnnotatedString { append(head); append(tail) }))
        }
    }
}
