package com.usesenko.app.ui.chat

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Copy as plain text" strips markdown markup but keeps the words. */
class CopyPlainTextTest {

    private fun plain(markdown: String) = MarkdownClipboard.markdownToPlainText(markdown)

    private fun assertKeeps(out: String, vararg parts: String) =
        parts.forEach { assertTrue("expected <$it> in <$out>", out.contains(it)) }

    private fun assertDrops(out: String, vararg parts: String) =
        parts.forEach { assertFalse("did not expect <$it> in <$out>", out.contains(it)) }

    @Test
    fun `heading marks are removed`() {
        val out = plain("# Title\n## Subtitle")
        assertKeeps(out, "Title", "Subtitle")
        assertDrops(out, "#")
    }

    @Test
    fun `emphasis and strike marks are removed`() {
        val out = plain("Some **bold** and *italic* and ~~struck~~ text.")
        assertKeeps(out, "bold", "italic", "struck")
        assertDrops(out, "*", "~")
    }

    @Test
    fun `a quote loses its marker`() {
        val out = plain("> quoted wisdom")
        assertKeeps(out, "quoted wisdom")
        assertFalse(out.trimStart().startsWith(">"))
    }

    @Test
    fun `a link keeps its label and drops its target`() {
        val out = plain("See [the docs](https://example.com/page) for more.")
        assertKeeps(out, "the docs")
        assertDrops(out, "example.com", "](")
    }

    @Test
    fun `a table keeps its cells and drops the separator row`() {
        val table = listOf("| Col A | Col B |", "| --- | --- |", "| 1 | 2 |", "| 3 | 4 |").joinToString("\n")
        val out = plain(table)
        assertKeeps(out, "Col A", "Col B", "1", "2", "3", "4")
        assertDrops(out, "---")
    }

    @Test
    fun `inline math keeps its formula text`() {
        assertKeeps(plain("Math: \$x^2 + y^2 = z^2\$"), "x^2", "z^2")
    }

    @Test
    fun `a fenced code block keeps its body without fences`() {
        val fence = "`".repeat(3)
        val out = plain("${fence}kotlin\nval x = 1\n$fence")
        assertKeeps(out, "val x = 1")
        assertDrops(out, fence)
    }

    @Test
    fun `bullets become a rendered glyph rather than a dash`() {
        val out = plain("- first\n- second")
        assertKeeps(out, "first", "second")
        assertTrue(out.lines().none { it.trimStart().startsWith("- ") })
    }

    @Test
    fun `numbered items keep their numbers`() {
        assertKeeps(plain("1. alpha\n2. beta"), "1.", "alpha", "2.", "beta")
    }

    @Test
    fun `formatted markdown never comes back verbatim`() {
        val input = "# Title\n\nSome **bold** text."
        assertNotEquals(input, plain(input))
    }
}
