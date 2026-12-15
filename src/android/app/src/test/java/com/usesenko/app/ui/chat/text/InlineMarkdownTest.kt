package com.usesenko.app.ui.chat.text

import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class InlineMarkdownTest {

    private val colors = MarkdownCharacterisationAdapter.colors
    private fun parse(s: String) = InlineMarkdown.parse(s, colors)

    @Test
    fun `emphasis forms style their contents and drop the markers`() {
        val a = parse("a **b** _c_ ***d*** ~~e~~")
        assertEquals("a b c d e", a.text)
        val styles = a.spanStyles.associate { a.text.substring(it.start, it.end) to it.item }
        assertEquals(FontWeight.Bold, styles.getValue("b").fontWeight)
        assertEquals(FontStyle.Italic, styles.getValue("c").fontStyle)
        assertEquals(FontWeight.Bold, styles.getValue("d").fontWeight)
        assertEquals(FontStyle.Italic, styles.getValue("d").fontStyle)
        assertEquals(TextDecoration.LineThrough, styles.getValue("e").textDecoration)
    }

    @Test
    fun `an opener that never closes is one literal character and the scan moves on`() {
        assertEquals("**a", parse("**a").text)
        assertEquals("`a", parse("`a").text)
        assertEquals("\\(x", parse("\\(x").text)
        // `***` claims the position even though `**` would close: one `*` is literal.
        assertEquals("*", parse("***a**").text.take(1))
    }

    @Test
    fun `inline code is padded and annotated over its contents only`() {
        val a = parse("x `ls -la` y")
        assertEquals("x  ls -la  y", a.text)
        val code = a.getStringAnnotations(InlineMarkdown.INLINE_CODE_TAG, 0, a.length).single()
        assertEquals("ls -la", a.text.substring(code.start, code.end))
        assertEquals(3, a.spanStyles.count { it.item.fontFamily == FontFamily.Monospace })
    }

    @Test
    fun `code does not cross a line break and its markers are literal`() {
        assertEquals("`a\nb`", parse("`a\nb`").text)
        assertEquals(" a**b ", parse("`a**b`").text)
    }

    @Test
    fun `links carry their trimmed url and image links show their alt in brackets`() {
        val a = parse("see [docs]( https://d ) and ![](u)")
        assertEquals("see docs and [image]", a.text)
        assertEquals("https://d", a.getStringAnnotations(InlineMarkdown.URL_TAG, 0, a.length).single().item)
        assertTrue(a.spanStyles.any { it.item.color == colors.link && a.text.substring(it.start, it.end) == "[image]" })
    }

    @Test
    fun `a bracket after a failed image is never a link at top level but is one inside emphasis`() {
        assertTrue(parse("![a](b").getStringAnnotations(InlineMarkdown.URL_TAG, 0, 6).isEmpty())
        val nested = parse("**![a](b)**")
        assertEquals("!a", nested.text)
        assertEquals("b", nested.getStringAnnotations(InlineMarkdown.URL_TAG, 0, nested.length).single().item)
    }

    @Test
    fun `inside emphasis strike is plain and emphasis does not nest`() {
        val a = parse("**a ~~*b*~~**")
        assertEquals("a *b*", a.text)
        assertTrue(a.spanStyles.none { it.item.fontStyle == FontStyle.Italic })
    }

    @Test
    fun `math becomes an inline content slot tagged by its latex`() {
        val a = parse("e \$x^2\$ and \\(y\\) but \$5")
        assertEquals(listOf("katex_inline:x^2", "katex_inline:y"), a.getStringAnnotations(0, a.length).map { it.item })
        assertTrue(a.text.endsWith("\$5"))
    }

    @Test
    fun `escapes emit the next character`() {
        assertEquals("*a* \\", parse("\\*a\\* \\\\").text)
    }

    private fun urls(s: String): List<Pair<String, String>> {
        val a = InlineMarkdown.parse(s, colors, autolink = true)
        return a.getStringAnnotations(InlineMarkdown.URL_TAG, 0, a.length).map { a.text.substring(it.start, it.end) to it.item }
    }

    @Test
    fun `bare urls become links without changing the text`() {
        val source = "See https://example.com/a?b=1 and http://x.y/z."
        assertEquals(parse(source).text, InlineMarkdown.parse(source, colors, autolink = true).text)
        assertEquals(
            listOf("https://example.com/a?b=1" to "https://example.com/a?b=1", "http://x.y/z" to "http://x.y/z"),
            urls(source),
        )
    }

    @Test
    fun `trailing punctuation and an unmatched parenthesis stay outside the url`() {
        assertEquals(listOf("https://a.b/c" to "https://a.b/c"), urls("(see https://a.b/c)."))
        assertEquals(listOf("https://w.org/X_(y)" to "https://w.org/X_(y)"), urls("https://w.org/X_(y), ok"))
    }

    @Test
    fun `a url keeps the characters emphasis would take`() {
        assertEquals(
            listOf("https://example.com/foo_bar_baz" to "https://example.com/foo_bar_baz"),
            urls("Read https://example.com/foo_bar_baz now"),
        )
        assertEquals(listOf("https://x.y/a**b**c" to "https://x.y/a**b**c"), urls("https://x.y/a**b**c"))
    }

    @Test
    fun `unmatched closing brackets stay outside the url`() {
        assertEquals(listOf("https://example.com/a" to "https://example.com/a"), urls("[https://example.com/a]"))
        assertEquals(listOf("https://e.x/q" to "https://e.x/q"), urls("{https://e.x/q}"))
        assertEquals(listOf("https://e.x/[1]" to "https://e.x/[1]"), urls("https://e.x/[1]"))
    }

    @Test
    fun `without the flag nothing is linked`() {
        val a = parse("See https://example.com")
        assertEquals(0, a.getStringAnnotations(InlineMarkdown.URL_TAG, 0, a.length).size)
    }

    @Test
    fun `urls inside links and inline code are left alone`() {
        assertEquals(listOf("docs" to "https://d.e"), urls("[docs](https://d.e)"))
        assertEquals(emptyList<Pair<String, String>>(), urls("`curl https://api.x/y`"))
    }

    @Test
    fun `a scheme glued to a word is not a link`() {
        assertEquals(emptyList<Pair<String, String>>(), urls("xhttps://nope.example"))
    }
}
