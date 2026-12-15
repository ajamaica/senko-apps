package com.usesenko.app.ui.markdown

/**
 * What the simple markdown preview ([MarkdownText]) renders. Reading lines is [MarkdownBlockReader]'s job
 * and formulas are [MarkdownMathPass]'s; this object only joins the two and names the result.
 */
object MarkdownParser {

    fun parse(markdown: String): List<Block> = MarkdownBlockReader(markdown).read()

    /** Lifts formulas out first, so their `$`, `_` and `*` never reach the block reader. */
    fun parseWithMath(markdown: String): ParseResult {
        val (prose, spans) = MarkdownMathPass.extract(markdown)
        return ParseResult(MarkdownMathPass.restore(parse(prose), spans), spans)
    }

    sealed interface Block {
        data class Heading(val level: Int, val content: String) : Block
        data class Paragraph(val content: String) : Block
        data class CodeBlock(val language: String, val code: String) : Block
        data class Blockquote(val blocks: List<Block>) : Block
        data class BulletList(val items: List<ListItem>) : Block
        data class NumberedList(val startNumber: Int, val items: List<ListItem>) : Block
        data class Table(val headers: List<String>, val alignments: List<Alignment>, val rows: List<List<String>>) : Block
        data object ThematicBreak : Block
        data class MathBlock(val latex: String) : Block
        data class Image(val alt: String, val url: String) : Block
        data class Video(val alt: String, val url: String) : Block
        data class Audio(val alt: String, val url: String) : Block
    }

    /** A formula cut out of the text; [placeholder] marks where it stood. */
    data class MathSpan(val placeholder: String, val latex: String, val isBlock: Boolean)

    data class ParseResult(val blocks: List<Block>, val mathSpans: List<MathSpan>)

    /** [checked] is null for a plain item, and set for a task item. */
    data class ListItem(val content: String, val checked: Boolean? = null)

    enum class Alignment { LEFT, CENTER, RIGHT }
}
