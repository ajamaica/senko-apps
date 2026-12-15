package com.usesenko.app.ui.chat.text

import com.usesenko.app.ui.chat.MarkdownClipboard
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Copy as plain text" and "Copy as rich text" conversions, recorded on the pre-rewrite code. */
class ClipboardConversionCharacterisationTest {

    private val extra = listOf(
        "",
        "plain",
        "```\nunclosed fence body\nsecond",
        "~~~py\ntilde fenced\n~~~",
        "```\n```",
        "- a\n- b\n1. c\n2. d\n\npara",
        "1. a\n- b\n1. c",
        "Text with <tags> & \"quotes\" and `<code> & \"q\"`",
        "![img](u) and [l](u) and **b** _i_ ~~s~~ ***bi*** ___bi___",
        "| a | b |\n|---|---|\n| 1 | 2 |",
        ":--- | ---:",
        "----",
        "> q **b**",
        "#notheading",
        "  indented `code`",
        "line one\n\n\n",
        "\u0000CODE\u00000\u0000CODE\u0000 placeholder lookalike `real`",
    )

    @Test
    fun `plain text and html conversions match the recording`() {
        val failures = mutableListOf<String>()
        val inputs = MarkdownCorpus.docs.entries.map { it.key to it.value } + extra.mapIndexed { i, s -> "extra-$i" to s }
        val out = StringBuilder()
        for ((name, md) in inputs) {
            out.append("== ").append(name).append('\n')
            out.append("plain=").append(MarkdownDump.quote(MarkdownClipboard.markdownToPlainText(md))).append('\n')
            out.append("html=").append(MarkdownDump.quote(MarkdownClipboard.markdownToHtml(md))).append('\n')
        }
        try {
            MarkdownGoldens.check("clipboard", out.toString())
        } catch (e: AssertionError) {
            failures += "clipboard"
        }
        assertTrue("clipboard conversions differ: $failures", failures.isEmpty())
    }
}
