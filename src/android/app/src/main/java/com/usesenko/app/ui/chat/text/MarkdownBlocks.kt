package com.usesenko.app.ui.chat.text

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight

/**
 * One rendered unit of a chat reply. [raw] is the exact source the block was cut from: it keys the
 * caches and the lazy-list items, and the table copy action puts it on the clipboard.
 *
 * Deliberately not data classes: two blocks with equal fields are still two blocks to the renderer.
 */
internal sealed class MdBlock(val raw: String) {
    class Paragraph(raw: String) : MdBlock(raw)
    class Heading(raw: String, val level: Int, val text: String) : MdBlock(raw)
    class CodeBlock(raw: String, val language: String, val code: String) : MdBlock(raw)
    class BlockQuote(raw: String, val innerBlocks: List<MdBlock>) : MdBlock(raw)
    class UnorderedList(raw: String, val items: List<MdListItem>) : MdBlock(raw)
    class OrderedList(raw: String, val items: List<MdListItem>, val startNum: Int = 1) : MdBlock(raw)
    class TaskList(raw: String, val items: List<MdTaskItem>) : MdBlock(raw)
    class HorizontalRule(raw: String) : MdBlock(raw)
    class Table(raw: String, val headers: List<String>, val rows: List<List<String>>) : MdBlock(raw)
    class Image(raw: String, val alt: String, val url: String) : MdBlock(raw)
    class Video(raw: String, val alt: String, val url: String) : MdBlock(raw)
    class Audio(raw: String, val alt: String, val url: String) : MdBlock(raw)

    /** Display-mode LaTeX (`$$…$$` or `\[…\]`), rendered by KaTeX. */
    class MathDisplay(raw: String, val latex: String) : MdBlock(raw)
}

/** A list entry. Indented lines under it are folded into [text]; [children] is reserved and empty. */
internal data class MdListItem(val text: String, val children: List<MdBlock> = emptyList())

internal data class MdTaskItem(val checked: Boolean, val text: String)

/**
 * The chat palette slice the markdown renderer paints with. A data class on purpose: it is part of
 * the inline-span cache key, so a theme switch simply misses the cache.
 */
internal data class MarkdownColors(
    val text: Color,
    val codeText: Color,
    val codeBg: Color,
    val inlineCodeText: Color,
    val inlineCodeBg: Color,
    val link: Color,
    val blockquote: Color,
    val divider: Color,
    val tableBorder: Color,
    val tableHeaderBg: Color,
)

/** Font scale (relative to body text) and weight of each heading level. */
internal object HeadingStyle {
    fun scale(level: Int): Float = when (level) {
        1 -> 1.5f
        2 -> 1.3f
        3 -> 1.15f
        4 -> 1f
        5 -> 0.875f
        else -> 0.85f
    }

    fun weight(level: Int): FontWeight = if (level <= 2) FontWeight.Bold else FontWeight.SemiBold

    /** Line height relative to the heading's own font size. */
    const val LINE_HEIGHT = 1.3f
}

/**
 * Walks the texts a block feeds through the inline parser, in render order: what the renderer will
 * ask the span cache for, and therefore what an off-main prewarm should compute.
 */
internal fun MdBlock.forEachInlineText(visit: (String) -> Unit) {
    when (this) {
        is MdBlock.Paragraph -> visit(raw)
        is MdBlock.Heading -> visit(text)
        is MdBlock.UnorderedList -> items.forEach { visit(it.text); it.children.forEach { c -> c.forEachInlineText(visit) } }
        is MdBlock.OrderedList -> items.forEach { visit(it.text); it.children.forEach { c -> c.forEachInlineText(visit) } }
        is MdBlock.TaskList -> items.forEach { visit(it.text) }
        is MdBlock.Table -> { headers.forEach(visit); rows.forEach { row -> row.forEach(visit) } }
        is MdBlock.BlockQuote -> innerBlocks.forEach { it.forEachInlineText(visit) }
        is MdBlock.CodeBlock, is MdBlock.HorizontalRule, is MdBlock.Image, is MdBlock.Video,
        is MdBlock.Audio, is MdBlock.MathDisplay -> Unit
    }
}
