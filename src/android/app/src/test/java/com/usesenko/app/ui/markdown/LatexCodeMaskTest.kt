package com.usesenko.app.ui.markdown

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Math delimiters inside code, or far apart across paragraphs, must not pair up and eat prose. */
class LatexCodeMaskTest {

    private fun parse(vararg lines: String) = MarkdownParser.parseWithMath(lines.joinToString("\n"))

    private fun spans(vararg lines: String) = parse(*lines).mathSpans.map { it.latex }

    /** The text of every block, for checking that prose survived. */
    private fun rendered(vararg lines: String) = parse(*lines).blocks.joinToString("\n") { it.toString() }

    private fun assertSurvives(text: String, vararg phrases: String) =
        phrases.forEach { assertTrue("<$it> missing from:\n$text", text.contains(it)) }

    @Test
    fun `an unclosed display delimiter does not pair with one inside a later code fence`() {
        val fence = "`".repeat(3)
        val lines = arrayOf(
            "Here is an unclosed display delimiter: \$\$",
            "",
            "This paragraph must survive.",
            "",
            "And so must this one.",
            "",
            "${fence}python",
            "print(\"\$\$ inside a fence is not a closer\")",
            fence,
            "",
            "Tail paragraph.",
        )
        assertEquals(emptyList<String>(), spans(*lines))
        assertSurvives(rendered(*lines), "This paragraph must survive", "And so must this one", "Tail paragraph")
    }

    @Test
    fun `display math on one line is lifted out`() {
        assertEquals(listOf("E = mc^2"), spans("Mass energy: \$\$E = mc^2\$\$ done."))
    }

    @Test
    fun `display math over several lines is one span`() {
        val found = spans("\$\$", "\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}", "\$\$")
        assertEquals(1, found.size)
        assertTrue(found.single().contains("\\sum"))
    }

    @Test
    fun `display math without commands is still one span`() {
        val found = spans("\$\$", "1 + 2 = 3", "\$\$")
        assertEquals(1, found.size)
        assertEquals("1 + 2 = 3", found.single().trim())
    }

    @Test
    fun `delimiters separated by a blank line stay prose`() {
        val lines = arrayOf("Opening \$\$ here", "", "some prose in between", "", "and a stray \$\$ much later")
        assertEquals(emptyList<String>(), spans(*lines))
        assertSurvives(rendered(*lines), "some prose in between")
    }

    @Test
    fun `a dollar inside inline code does not close inline math`() {
        val line = "value \$x and then `a \$ b` tail"
        assertEquals(emptyList<String>(), spans(line))
        assertSurvives(rendered(line), "tail")
    }

    @Test
    fun `ordinary inline math is found`() {
        assertEquals(listOf("x^2"), spans("The square \$x^2\$ is here."))
    }
}
