package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which `$…$` spans in a reply render as inline math. */
class InlineLatexTest {

    private fun spans(text: String) = collectInlineMathLatex(text)

    @Test
    fun `bare identifiers between dollars are math`() {
        val cases = mapOf(
            "The value \$x\$ is nice." to "x",
            "index \$n\$ here" to "n",
            "about \$pi\$ radians" to "pi",
            "var \$abc\$ end" to "abc",
        )
        cases.forEach { (text, latex) -> assertEquals(text, listOf(latex), spans(text)) }
    }

    @Test
    fun `commands are kept with their backslashes`() {
        assertEquals(listOf("\\approx", "\\rightarrow"), spans("symbols \$\\approx\$ and \$\\rightarrow\$ here"))
        assertEquals(listOf("\\frac{a}{b}"), spans("frac \$\\frac{a}{b}\$ done"))
    }

    @Test
    fun `several spans come back in reading order`() {
        assertEquals(listOf("a", "b", "c"), spans("We have \$a\$ and \$b\$ and \$c\$ here."))
    }

    @Test
    fun `a lone price is not math`() {
        assertEquals(emptyList<String>(), spans("Price is \$5 for one."))
    }

    @Test
    fun `a price before a real formula does not swallow it`() {
        assertEquals(listOf("x+y"), spans("cost \$5, and \$x+y\$ formula"))
    }

    @Test
    fun `escaped dollars are literal`() {
        assertEquals(emptyList<String>(), spans("literal \\\$5 and \\\$9"))
    }

    @Test
    fun `display math is not inline math`() {
        assertEquals(emptyList<String>(), spans("\$\$x+y\$\$"))
    }

    @Test
    fun `prices never pair with each other`() {
        val quote = "Apple (AAPL) last closed at **\$336.64 USD**, down \$3.78 (1.11%) **on Friday, October 9**. " +
            "The last reported after-hours price was **\$336.08**. U.S. markets are closed today."
        assertEquals(emptyList<String>(), spans(quote))
        assertEquals(emptyList<String>(), spans("from \$5 to \$10 and \$2.50-\$3.00"))
    }

    @Test
    fun `a closer followed by punctuation still closes`() {
        assertEquals(listOf("x+1"), spans("set \$x+1\$, then stop"))
    }

    @Test
    fun `math inside bold, list items and CJK prose is found`() {
        val text = listOf(
            "**Key:** \$\\approx\$ and \$\\rightarrow\$ symbols",
            "- item with \$x^2\$ value",
            "**结论**: 因为 \$\\Delta > 0\$ 所以 \$x = 1\$ 且 \$y \\approx 2\$。",
        ).joinToString("\n")
        val found = spans(text)
        for (latex in listOf("\\approx", "\\rightarrow", "x^2", "\\Delta > 0", "x = 1", "y \\approx 2")) {
            assertTrue("missing <$latex> in $found", latex in found)
        }
    }

    @Test
    fun `a table pipe does not become part of a formula`() {
        val found = spans("| 月付 | \$20|\$ **3** | ")
        assertTrue(found.toString(), found.none { "20|" in it })
    }
}
