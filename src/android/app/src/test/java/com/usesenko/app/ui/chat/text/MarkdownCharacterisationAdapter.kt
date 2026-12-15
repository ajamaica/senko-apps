package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.sp
import com.usesenko.app.ui.chat.FadeController
import com.usesenko.app.ui.chat.TextShard
import com.usesenko.app.ui.chat.overlay
import com.usesenko.app.ui.chat.TextShardId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The seam of the characterisation tests: the questions they ask, answered by the current renderer.
 * The goldens were recorded with an adapter of the same shape over the pre-rewrite internals, so each
 * function here must answer exactly what its old counterpart answered.
 */
internal object MarkdownCharacterisationAdapter {

    val colors = MarkdownColors(
        text = Color(0xFF111111), codeText = Color(0xFF222222), codeBg = Color(0xFF333333),
        inlineCodeText = Color(0xFF444444), inlineCodeBg = Color(0xFF555555), link = Color(0xFF0000EE),
        blockquote = Color(0xFF777777), divider = Color(0xFF888888), tableBorder = Color(0xFF999999),
        tableHeaderBg = Color(0xFFAAAAAA),
    )

    private fun node(b: MdBlock): BlockNode {
        val inline = ArrayList<String>()
        if (b !is MdBlock.BlockQuote) b.forEachInlineText { inline += it }
        return when (b) {
            is MdBlock.Paragraph -> BlockNode("Paragraph", b.raw, inlineTexts = inline)
            is MdBlock.Heading -> BlockNode("Heading", b.raw, listOf("level" to "${b.level}", "text" to b.text), inline)
            is MdBlock.CodeBlock -> BlockNode("CodeBlock", b.raw, listOf("language" to b.language, "code" to b.code))
            is MdBlock.BlockQuote -> BlockNode("BlockQuote", b.raw, children = b.innerBlocks.map(::node))
            is MdBlock.UnorderedList -> BlockNode("UnorderedList", b.raw, listOf("items" to "${b.items.size}"),
                b.items.map { it.text }, b.items.flatMap { it.children.map(::node) })
            is MdBlock.OrderedList -> BlockNode("OrderedList", b.raw, listOf("items" to "${b.items.size}", "start" to "${b.startNum}"),
                b.items.map { it.text }, b.items.flatMap { it.children.map(::node) })
            is MdBlock.TaskList -> BlockNode("TaskList", b.raw, b.items.mapIndexed { i, it -> "item$i" to "${it.checked}" }, inline)
            is MdBlock.HorizontalRule -> BlockNode("HorizontalRule", b.raw)
            is MdBlock.Table -> BlockNode(
                "Table", b.raw,
                listOf("headers" to b.headers.joinToString("\u0001"), "rows" to "${b.rows.size}") +
                    b.rows.mapIndexed { i, r -> "row$i" to r.joinToString("\u0001") },
                inline,
            )
            is MdBlock.Image -> BlockNode("Image", b.raw, listOf("alt" to b.alt, "url" to b.url))
            is MdBlock.Video -> BlockNode("Video", b.raw, listOf("alt" to b.alt, "url" to b.url))
            is MdBlock.Audio -> BlockNode("Audio", b.raw, listOf("alt" to b.alt, "url" to b.url))
            is MdBlock.MathDisplay -> BlockNode("MathDisplay", b.raw, listOf("latex" to b.latex))
        }
    }

    fun blocks(md: String): List<BlockNode> = MarkdownBlockParser.parse(md).map(::node)

    /** The parse the live path runs: cancellable, so a non-terminating input comes back null. */
    fun blocksWithin(md: String, timeoutMs: Long): List<BlockNode>? = runBlocking {
        withTimeoutOrNull(timeoutMs) {
            withContext(Dispatchers.Default) {
                val context = coroutineContext
                MarkdownBlockParser.parse(md) { context.ensureActive() }
            }
        }
    }?.map(::node)

    fun parseTerminates(md: String, timeoutMs: Long): Boolean = blocksWithin(md, timeoutMs) != null
    fun inline(text: String): AnnotatedString = InlineMarkdown.parse(text, colors)
    fun inlineIncremental(text: String): AnnotatedString = MarkdownParseCache.inlineIncremental(text, colors)
    fun mathLatex(text: String): List<String> = InlineMath.collect(text)
    fun mathLatexIncremental(text: String): List<String> = MarkdownParseCache.mathLatexIncremental(text)
    fun safeSplit(text: String): Int = InlineMath.safeSplitOffset(text)
    fun estimate(latex: String, fontSizeSp: Float): Pair<Float, Float> =
        InlineMath.estimateSize(latex, fontSizeSp.sp).let { it.first.value to it.second.value }
    fun split(md: String): List<String> = MarkdownFragments.split(md)
    fun coalesce(fragments: List<String>, max: Int): List<String> = MarkdownFragments.coalesce(fragments, max)
    fun throttleMs(len: Int): Long = MarkdownRenderPolicy.streamingThrottleMs(len)
    fun filenameFromUrl(url: String): String = MarkdownMedia.fileName(url)
    fun formatMs(ms: Int): String = MarkdownMedia.duration(ms)

    interface FadeProbe {
        fun ingest(text: String)
        fun overlayDump(text: String): String
        val hasActive: Boolean
        fun tickFarPast()
        fun tickFarFuture()
    }

    fun fade(): FadeProbe = object : FadeProbe {
        val c = FadeController()
        override fun ingest(text: String) = c.ingest(text)
        override fun overlayDump(text: String) = MarkdownDump.annotated(c.overlay(AnnotatedString(text), Color(0xFF101010)))
        override val hasActive get() = c.hasActiveRanges
        override fun tickFarPast() { c.tick(Long.MIN_VALUE / 4) }
        override fun tickFarFuture() { c.tick(Long.MAX_VALUE / 4) }
    }

    fun shard(id: TextShardId, text: String, origin: Offset, size: IntSize, atomic: Boolean): TextShard =
        TextShard(id, text, GridLayout(text), { origin }, { size }, isAtomicUnit = atomic)

    fun katexKey(latex: String, display: Boolean, dark: Boolean, size: Int): String = KatexRenderPolicy.cacheKey(latex, display, dark, size)
    fun katexJs(latex: String, display: Boolean, size: Int, dark: Boolean): String = KatexRenderPolicy.renderCall(latex, display, size, dark)

    fun placeSelectionToolbar(anchor: IntRect, viewport: Rect?, centerX: Float?, atCursor: Boolean, window: IntSize, popup: IntSize): IntOffset =
        SelectionPopups.selectionToolbar(anchor, viewport, centerX, atCursor, window, popup)
    fun placeOverflow(anchor: Offset, window: IntSize, popup: IntSize): IntOffset = SelectionPopups.menuUnder(anchor, window, popup)
    @Suppress("UNUSED_PARAMETER")
    fun placeHandle(anchor: Offset, isStart: Boolean, hitPx: Float, window: IntSize, popup: IntSize): IntOffset =
        SelectionPopups.handleBox(anchor, window, popup)
    fun placeTextToolbar(anchor: IntRect, window: IntSize, popup: IntSize): IntOffset = SelectionPopups.textToolbar(anchor, window, popup)
}
