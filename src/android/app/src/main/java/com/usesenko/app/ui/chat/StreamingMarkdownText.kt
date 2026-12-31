package com.usesenko.app.ui.chat

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Alignment
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.State
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.text.InlineMarkdown
import com.usesenko.app.ui.chat.text.InlineMath
import com.usesenko.app.ui.chat.text.MarkdownBlockParser
import com.usesenko.app.ui.chat.text.MarkdownColors
import com.usesenko.app.ui.chat.text.MarkdownFragments
import com.usesenko.app.ui.chat.text.MarkdownParseCache
import com.usesenko.app.ui.chat.text.MarkdownRenderPolicy
import com.usesenko.app.ui.chat.text.MdBlock
import com.usesenko.app.ui.chat.text.SelectionGeometry
import com.usesenko.app.ui.chat.text.SelectionPopups
import com.usesenko.app.ui.chat.text.StreamRenderProfiler
import com.usesenko.app.ui.chat.text.TextLayoutShardLayout
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.direction.withContentDirection
import androidx.compose.material3.LocalTextStyle
import com.usesenko.app.ui.theme.rememberSenkoHaptics

// Markdown rendering for chat replies and markdown files. Parsing, spans, caching and the render
// thresholds are pure (ui/chat/text); this file holds the composables. Block renderers are in
// MarkdownBlockViews.kt, tables in MarkdownTableView.kt, media in MarkdownMediaViews.kt.

/**
 * The SenkoTextKit id of the markdown being rendered. Every [MdText] under it registers a selectable
 * shard; paragraphs, headings, list items and table cells all take part without passing ids around.
 */
val LocalShardId = compositionLocalOf<TextShardId?> { null }

/**
 * Gives each [MdText] of one fragment its own shard id suffix ("#n"). A fragment renders many texts
 * under one [LocalShardId], and the controller's registry is keyed by id: without the suffix each
 * registration replaced the last and only a fragment's final text was selectable. Indices are handed
 * out in first-composition order and kept by `remember`, and the counter only grows, so a text that
 * streams in later never reuses an index.
 */
internal class ShardSubIndexAllocator(private var upcoming: Int = 0) {
    fun next(): Int = upcoming.also { upcoming = it + 1 }
}

internal val LocalShardSubIndexAllocator = compositionLocalOf<ShardSubIndexAllocator?> { null }

/** One allocator per fragment composable (not keyed on its content, so indices survive streaming). */
@Composable
internal fun ShardSubIndexScope(content: @Composable () -> Unit) {
    val allocator = remember { ShardSubIndexAllocator() }
    CompositionLocalProvider(LocalShardSubIndexAllocator provides allocator, content = content)
}

/** The theme's markdown colours. */
@Composable
@ReadOnlyComposable
internal fun currentMdColors(): MarkdownColors {
    val palette = com.usesenko.app.ui.theme.LocalChatPalette.current
    return MarkdownColors(
        text = palette.primaryText,
        codeText = palette.codeBlockText,
        codeBg = palette.codeBlockBg,
        inlineCodeText = palette.inlineCodeText,
        inlineCodeBg = palette.inlineCodeBg,
        link = palette.link,
        blockquote = palette.secondaryText,
        divider = palette.separator,
        tableBorder = palette.tableBorder,
        tableHeaderBg = palette.secondaryBg,
    )
}

/** Scale of all markdown text (the chat's text-size setting). */
val LocalMarkdownFontScale = compositionLocalOf { 1f }

/** Opens a tapped link; ChatScreen provides it. */
val LocalMarkdownUrlClickHandler = compositionLocalOf<((String) -> Unit)?> { null }

/**
 * Opens a tapped markdown image with its message id, so the host can page through every image of the
 * conversation (iOS `handleMarkdownImageTap`). Without it a tap goes to [LocalMarkdownUrlClickHandler].
 */
val LocalMarkdownImageTapHandler = compositionLocalOf<((messageId: String, url: String) -> Unit)?> { null }

/** Card action bridge for rich blocks (src/shared/blocks/README.md); null outside a chat. */
val LocalRichBlockActionHandler =
    compositionLocalOf<(suspend (com.usesenko.app.ui.chat.blocks.RichBlockActionRequest) -> com.usesenko.app.ui.chat.blocks.RichBlockActionResult)?> { null }

/**
 * Shows a card's page in the browser that already surrounds this conversation (the Browser's Ask Senko panel). Null
 * elsewhere: the chat opens its own browser sheet.
 */
val LocalCardBrowserOpener = compositionLocalOf<((String) -> Unit)?> { null }

/** Whether a message came from history (its cards then ask to enable actions). ChatScreen provides it. */
val LocalRichBlockHistoryCheck = compositionLocalOf<(String) -> Boolean> { { false } }

/**
 * Session that owns the markdown, so media links resolve through that session's sandbox rather than
 * the global mount table (last writer wins across sessions). Null where no session is known.
 */
val LocalMarkdownSessionId = compositionLocalOf<String?> { null }

/** Body text size and line height, times [LocalMarkdownFontScale]. */
internal val BaseFontSize: TextUnit
    // style: exception (Markdown and code: the Markdown body size)
    @Composable get() = 16.sp * LocalMarkdownFontScale.current

internal val BaseLineHeight: TextUnit
    // style: exception (Markdown and code: the Markdown body line height)
    @Composable get() = 24.sp * LocalMarkdownFontScale.current

/**
 * A markdown text: [Text] plus SenkoTextKit registration and highlight, rounded backgrounds behind
 * inline code, taps on links (open) and inline code (copy), and the streaming fade-in when
 * [LocalAppendOnlyFade] is set.
 */
@Composable
internal fun MdText(
    text: AnnotatedString,
    modifier: Modifier = Modifier,
    fontSize: TextUnit = BaseFontSize,
    lineHeight: TextUnit = BaseLineHeight,
    fontWeight: FontWeight? = null,
    color: Color = currentMdColors().text,
    maxLines: Int = Int.MAX_VALUE,
    overflow: TextOverflow = TextOverflow.Clip,
    inlineContent: Map<String, InlineTextContent> = emptyMap(),
    /** A table cell: a long-press selects all of it ([TextShard.isAtomicUnit]). */
    isAtomicSelectionUnit: Boolean = false,
) {
    var layoutResult by remember { mutableStateOf<TextLayoutResult?>(null) }
    // A plain holder, not state: the shard reads coordinates lazily, and a state write per layout pass
    // would recompose this text on every scroll frame.
    val coordinates = remember { arrayOfNulls<LayoutCoordinates>(1) }
    val baseId = LocalShardId.current
    val allocator = LocalShardSubIndexAllocator.current
    val subIndex = remember(baseId) { allocator?.next() ?: 0 }
    val shardId = remember(baseId, subIndex) {
        baseId?.let { if (allocator == null) it else it.copy(shardId = "${it.shardId}#$subIndex") }
    }
    val controller = LocalSenkoSelectionController.current
    val shard = remember(shardId, layoutResult, text, isAtomicSelectionUnit) {
        val id = shardId
        val result = layoutResult
        if (id == null || result == null) null else buildTextShard(
            id = id,
            plainText = text.text,
            layoutResult = result,
            coordinatesProvider = { coordinates[0] },
            isAtomicUnit = isAtomicSelectionUnit,
        )
    }
    RegisterSelectionShard(shard)
    // The primary colour at ~30%, like the platform's selection tint, so glyphs stay readable.
    val highlight = MaterialTheme.colorScheme.primary.copy(alpha = 0.28f)
    val selection = controller?.selection
    val density = LocalDensity.current
    val corner = with(density) { 6.dp.toPx() }
    // Line boxes carry extra leading above the glyphs, so the top inset is the larger one; it also keeps
    // a gap between the two halves of a wrapped code span.
    val insetTop = with(density) { 4.5.dp.toPx() }
    val insetBottom = with(density) { 1.5.dp.toPx() }
    val codeBackground = currentMdColors().inlineCodeBg
    val onUrl = LocalMarkdownUrlClickHandler.current
    val clipboard = LocalClipboardManager.current
    val haptics = rememberSenkoHaptics()
    val context = LocalContext.current
    val notes = LocalSenkoPassingNotes.current
    val hasLinks = remember(text) { text.getStringAnnotations(InlineMarkdown.URL_TAG, 0, text.length).isNotEmpty() }
    val hasCode = remember(text) { text.getStringAnnotations(InlineMarkdown.INLINE_CODE_TAG, 0, text.length).isNotEmpty() }

    val fade = if (fadesNewWords(LocalAppendOnlyFade.current, com.usesenko.app.ui.theme.LocalReduceMotion.current)) rememberFadeController() else null
    if (fade != null) {
        // During composition, not in an effect: the frame that brings the new words must already
        // draw them transparent, or they flash opaque first. A no-op when the text did not grow.
        fade.ingest(text.text)
        FadeFrameDriver(fade)
    }

    val taps = if (!hasLinks && !hasCode) Modifier else Modifier.pointerInput(text) {
        detectTapGestures { position ->
            val result = layoutResult ?: return@detectTapGestures
            val offset = result.getOffsetForPosition(position)
            // A link wins over code at the same offset.
            val link = if (onUrl != null) text.getStringAnnotations(InlineMarkdown.URL_TAG, offset, offset).firstOrNull() else null
            if (link != null) {
                onUrl?.invoke(link.item)
                return@detectTapGestures
            }
            val code = text.getStringAnnotations(InlineMarkdown.INLINE_CODE_TAG, offset, offset).firstOrNull() ?: return@detectTapGestures
            val snippet = text.text.substring(code.start, code.end)
            if (snippet.isEmpty()) return@detectTapGestures
            clipboard.setText(AnnotatedString(snippet))
            haptics.confirm()
            notes.show(context.getString(R.string.selection_copied_toast, SelectionPopups.preview(snippet)), Icons.Outlined.ContentCopy)
        }
    }
    Text(
        text = text,
        // Each paragraph takes its direction (and start alignment) from its own first strong letter.
        style = LocalTextStyle.current.withContentDirection(),
        fontSize = fontSize,
        lineHeight = lineHeight,
        fontWeight = fontWeight,
        color = color,
        maxLines = maxLines,
        overflow = overflow,
        inlineContent = inlineContent,
        onTextLayout = { layoutResult = it },
        modifier = modifier
            .then(taps)
            .onGloballyPositioned { coordinates[0] = it }
            .drawBehind {
                // Selection highlight, under the glyphs.
                val result = layoutResult
                val id = shardId
                val current = selection?.value
                if (result != null && id != null && current != null) {
                    drawSelectionForShard(shardId = id, result = result, selection = current, controller = controller, color = highlight)
                }
            }
            .drawBehind {
                // Inline code backgrounds. While streaming, `text` can be a recomposition ahead of the
                // laid-out text, so every offset is clamped to the layout.
                val layout = TextLayoutShardLayout(layoutResult ?: return@drawBehind)
                val max = layout.textLength
                if (max == 0 || layout.lineCount == 0) return@drawBehind
                for (span in text.getStringAnnotations(InlineMarkdown.INLINE_CODE_TAG, 0, text.length)) {
                    val start = span.start.coerceIn(0, max)
                    val end = span.end.coerceIn(0, max)
                    if (end <= start) continue
                    val runs = SelectionGeometry.lineRuns(layout, start, end)
                    if (runs == null) {
                        android.util.Log.d(
                            "StreamingMd",
                            "skip inline_code: endLine<startLine annStart=${span.start} annEnd=${span.end} " +
                                "clamped=[$start,$end) lineCount=${layout.lineCount} maxOffset=$max",
                        )
                        continue
                    }
                    for (run in runs) {
                        val top = layout.lineTop(run.line) + insetTop
                        val bottom = layout.lineBottom(run.line) - insetBottom
                        drawRoundRect(
                            color = codeBackground,
                            topLeft = Offset(run.left, top),
                            size = Size(run.right - run.left, bottom - top),
                            cornerRadius = CornerRadius(corner, corner),
                        )
                    }
                }
            }
            // Last, so only the glyphs fade: the highlight and code backgrounds above stay solid.
            .then(if (fade != null) Modifier.fadeNewWords(fade) { layoutResult } else Modifier),
    )
}

/**
 * A whole reply as one column of blocks (the chat list itself splits replies into fragment rows with
 * [MarkdownBlock]). While [isStreaming], the content is re-parsed at most once per
 * [MarkdownRenderPolicy.streamingThrottleMs] (longer replies, longer waits), always off the main thread;
 * the final content is shown as soon as streaming ends. The last block of a live reply fades its new
 * words in.
 */
@Composable
fun StreamingMarkdownText(
    content: String,
    isStreaming: Boolean,
    modifier: Modifier = Modifier,
    /** SenkoTextKit shard id (see [MarkdownBlock]). */
    shardId: TextShardId? = null,
) {
    if (shardId == null) {
        StreamingMarkdownTextBody(content, isStreaming, modifier)
        return
    }
    CompositionLocalProvider(LocalShardId provides shardId) {
        StreamingMarkdownTextBody(content, isStreaming, modifier)
    }
}

/**
 * The text to parse: [content] itself, at most once per throttle interval while [isStreaming]. The key
 * is [isStreaming] alone, because a key on the text would restart the wait on every token and the
 * interval would never pass. Leaving the stream restarts this, which publishes the final text at once.
 */
@Composable
internal fun rememberPacedContent(content: String, isStreaming: Boolean): State<String> {
    val latest = rememberUpdatedState(content)
    return produceState(initialValue = content, isStreaming) {
        snapshotFlow { latest.value }.conflate().collect { text ->
            value = text
            if (isStreaming) delay(MarkdownRenderPolicy.streamingThrottleMs(text.length))
        }
    }
}

@Composable
private fun StreamingMarkdownTextBody(content: String, isStreaming: Boolean, modifier: Modifier) {
    val paced by rememberPacedContent(content, isStreaming)
    var blocks by remember { mutableStateOf<List<MdBlock>>(emptyList()) }
    val colors = currentMdColors()
    LaunchedEffect(paced) {
        val parsed = withContext(Dispatchers.Default) { parseBlocks(paced).also { MarkdownParseCache.prewarm(it, colors) } }
        // A newer chunk cancelled this parse: do not publish stale blocks.
        coroutineContext.ensureActive()
        blocks = parsed
    }
    val fadingIndex = if (isStreaming) blocks.lastIndex else -1
    ShardSubIndexScope {
        Column(modifier = modifier) {
            blocks.forEachIndexed { index, block ->
                CompositionLocalProvider(LocalAppendOnlyFade provides (index == fadingIndex)) { RenderBlock(block) }
            }
        }
    }
}

/**
 * A whole markdown document (file preview). Blocks go in a [LazyColumn], so only those on screen
 * compose; the content is parsed once, off the main thread. Do not put it in a vertical scroll.
 * Copied notes (inline code, tables) go to [notes] when the caller hosts them, or to the document's own host.
 */
@Composable
fun MarkdownDocument(
    content: String,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    notes: SenkoPassingNoteState? = null,
) {
    var blocks by remember(content) { mutableStateOf<List<MdBlock>>(emptyList()) }
    val colors = currentMdColors()
    LaunchedEffect(content) {
        val parsed = withContext(Dispatchers.Default) { parseBlocks(content).also { MarkdownParseCache.prewarm(it, colors) } }
        coroutineContext.ensureActive()
        blocks = parsed
    }
    val shown = notes ?: remember { SenkoPassingNoteState() }
    // Min constraints pass through, so the list sizes as it did without the box.
    Box(modifier, propagateMinConstraints = true) {
        CompositionLocalProvider(LocalSenkoPassingNotes provides shown) {
            LazyColumn(contentPadding = contentPadding) {
                itemsIndexed(blocks, key = { index, block -> MarkdownRenderPolicy.documentKey(index, block) }) { _, block ->
                    RenderBlock(block)
                }
            }
        }
        if (notes == null) SenkoPassingNoteHost(shown, Modifier.align(Alignment.BottomCenter).padding(bottom = SenkoSpace.s24))
    }
}

/** The block parse, stopping early when the calling coroutine is cancelled. */
private suspend fun parseBlocks(content: String): List<MdBlock> {
    val context = coroutineContext
    return MarkdownBlockParser.parse(content) { context.ensureActive() }
}

/** See [MarkdownFragments.split]: a reply cut into list-row fragments at blank lines and fences. */
fun splitMarkdownIntoBlockTexts(content: String): List<String> = MarkdownFragments.split(content)

/** See [MarkdownFragments.coalesce]: neighbouring prose fragments of a finished reply joined into rows. */
fun coalesceMarkdownFragments(fragments: List<String>, maxChars: Int = 2000): List<String> =
    MarkdownFragments.coalesce(fragments, maxChars)

/**
 * One fragment of a reply, as its own list row, so its height changes never move the rows above.
 *
 * Finished (`isStreaming == false`): a cached parse renders at once; a cache miss parses off-main with a
 * plain-text preview meanwhile (a synchronous parse of a screenful of fragments froze session opening
 * for seconds). Live: re-parsed off-main whenever the text changes (the view model already paces it);
 * an oversized live fragment shows a plain tail until it finishes ([MarkdownRenderPolicy]).
 */
@Composable
fun MarkdownBlock(
    rawText: String,
    isStreaming: Boolean,
    modifier: Modifier = Modifier,
    /**
     * Stable SenkoTextKit id of this fragment (e.g. "msg:abc:block:7"); its texts register as
     * selectable shards. Null: not selectable.
     */
    shardId: TextShardId? = null,
) {
    if (shardId == null) {
        MarkdownBlockBody(rawText, isStreaming, modifier)
        return
    }
    CompositionLocalProvider(LocalShardId provides shardId) {
        ShardSubIndexScope { MarkdownBlockBody(rawText, isStreaming, modifier) }
    }
}

@Composable
private fun MarkdownBlockBody(rawText: String, isStreaming: Boolean, modifier: Modifier) {
    when {
        !isStreaming -> FinishedFragment(rawText, modifier)
        MarkdownRenderPolicy.degradesLive(rawText) -> DegradedLiveFragment(rawText, modifier)
        else -> LiveFragment(rawText, modifier)
    }
}

/** A giant live fragment: a notice over its plain tail, no markdown work until it finishes. */
@Composable
private fun DegradedLiveFragment(rawText: String, modifier: Modifier) {
    val colors = currentMdColors()
    Column(modifier) {
        Text(
            text = stringResource(R.string.chat_stream_degraded_notice),
            style = MaterialTheme.typography.labelSmall,
            color = colors.blockquote,
        )
        Text(
            text = MarkdownRenderPolicy.liveTail(rawText),
            fontSize = BaseFontSize,
            lineHeight = BaseLineHeight,
            color = colors.text,
        )
    }
}

@Composable
private fun FinishedFragment(rawText: String, modifier: Modifier) {
    val cached = remember(rawText) { MarkdownParseCache.cachedBlocks(rawText) }
    if (cached != null) {
        Column(modifier = modifier) { cached.forEach { RenderBlock(it) } }
        return
    }
    val colors = currentMdColors()
    var parsed by remember(rawText) { mutableStateOf<List<MdBlock>?>(null) }
    LaunchedEffect(rawText) {
        val started = System.nanoTime()
        val blocks = withContext(Dispatchers.Default) { MarkdownParseCache.blocks(rawText).also { MarkdownParseCache.prewarm(it, colors) } }
        coroutineContext.ensureActive()
        parsed = blocks
        com.usesenko.app.logging.AppLogger.info(
            "Perf",
            "[Perf][ColdParse] step=coldParse.offmain chars=${rawText.length} " +
                "blocks=${blocks.size} parseMs=${(System.nanoTime() - started) / 1_000_000}",
        )
    }
    val blocks = parsed
    Column(modifier = modifier) {
        if (blocks == null) {
            // One cheap layout, no markdown work, until the parse lands.
            Text(text = MarkdownRenderPolicy.preview(rawText), fontSize = BaseFontSize, lineHeight = BaseLineHeight, color = currentMdColors().text)
        } else {
            blocks.forEach { RenderBlock(it) }
        }
    }
}

@Composable
private fun LiveFragment(rawText: String, modifier: Modifier) {
    val shown by produceState(initialValue = rawText, rawText) {
        snapshotFlow { rawText }.conflate().collect { value = it }
    }
    // Colours captured here so the off-main prewarm fills exactly the keys composition will read.
    val colors = currentMdColors()
    var blocks by remember { mutableStateOf<List<MdBlock>>(emptyList()) }
    LaunchedEffect(shown) {
        val started = System.nanoTime()
        val parsed = withContext(Dispatchers.Default) {
            parseBlocks(shown).also {
                MarkdownParseCache.prewarmLive(it, colors)
                // So the fragment renders from the cache, without a preview flash, once it finishes.
                if (MarkdownRenderPolicy.handsOffLiveParse(shown)) MarkdownParseCache.putBlocks(shown, it)
            }
        }
        coroutineContext.ensureActive()
        StreamRenderProfiler.recordParse(shown.length, (System.nanoTime() - started) / 1_000_000.0)
        blocks = parsed
    }
    // No height animation: the live fragment's block structure changes between parses, so an animated
    // size restarted from zero almost every tick. reverseLayout's bottom pin plus the fade is the motion.
    Column(modifier = modifier) {
        val last = blocks.lastIndex
        blocks.forEachIndexed { index, block ->
            if (index == last) {
                CompositionLocalProvider(LocalAppendOnlyFade provides true, LocalLiveIncremental provides true) { RenderBlock(block) }
            } else {
                RenderBlock(block)
            }
        }
    }
}

/**
 * For ChatScreen's off-main prewarm of the rows about to show: parses each fragment and computes its
 * spans with this composition's palette, so the rows compose from cache hits.
 */
@Composable
internal fun rememberMarkdownPrewarmer(): (List<String>) -> Unit {
    val colors = currentMdColors()
    return remember(colors) {
        { raws: List<String> -> raws.forEach { MarkdownParseCache.prewarm(MarkdownParseCache.blocks(it), colors) } }
    }
}

/** See [InlineMath.safeSplitOffset]. */
internal fun safeInlineSplitOffset(text: String): Int = InlineMath.safeSplitOffset(text)

/** See [InlineMath.collect]. */
internal fun collectInlineMathLatex(text: String): List<String> = InlineMath.collect(text)
