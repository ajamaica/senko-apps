package com.usesenko.app.ui.chat

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.outlined.BrokenImage
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImagePainter
import coil.compose.SubcomposeAsyncImage
import coil.compose.SubcomposeAsyncImageContent
import coil.request.ImageRequest
import com.usesenko.app.R
import com.usesenko.app.ui.DisplayBitmapLimits.limitDisplaySize
import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import com.usesenko.app.ui.chat.text.HeadingStyle
import com.usesenko.app.ui.chat.text.InlineMath
import com.usesenko.app.ui.chat.text.KatexRenderPolicy
import com.usesenko.app.ui.chat.text.MarkdownColors
import com.usesenko.app.ui.chat.text.MarkdownParseCache
import com.usesenko.app.ui.chat.text.MdBlock
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.LocalChatPalette
import kotlinx.coroutines.delay
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.direction.ReadsInOwnDirection
import com.usesenko.app.ui.direction.startAlignedLeft
import com.usesenko.app.ui.theme.SenkoIconSize

/** Label colour of a code block's language. */
// style: exception (Markdown and code: the code block's language label colour on its dark well)
private val CodeLanguageColor = Color.White.copy(alpha = 0.5f)
// style: exception (Markdown and code: the block quote bar colour)
private val QuoteBarColor = Color(0xFFFF9500)
// style: exception (Markdown and code: the code block's copied tick colour)
private val CopiedTint = Color(0xFF34C759)

/** Spans and formulas of [text]; the live tail block uses the incremental parse. */
private fun spansOf(text: String, colors: MarkdownColors, live: Boolean = false): AnnotatedString =
    if (live) MarkdownParseCache.inlineIncremental(text, colors, autolink = true)
    else MarkdownParseCache.inline(text, colors, autolink = true)

private fun formulasOf(text: String, live: Boolean = false): List<String> =
    if (live) MarkdownParseCache.mathLatexIncremental(text) else MarkdownParseCache.mathLatex(text)

/** One block. Spans come from the parse cache, which the streaming paths prewarmed off-main. */
@Composable
internal fun RenderBlock(block: MdBlock) {
    val colors = currentMdColors()
    when (block) {
        is MdBlock.Paragraph -> {
            val live = LocalLiveIncremental.current
            MdText(
                text = spansOf(block.raw, colors, live),
                fontSize = BaseFontSize,
                lineHeight = BaseLineHeight,
                color = colors.text,
                // Full width, so a paragraph in the other direction sits on its own start edge.
                modifier = Modifier.fillMaxWidth().padding(bottom = 4.dp),
                inlineContent = rememberKatexInlineContent(BaseFontSize, formulasOf(block.raw, live)),
            )
        }
        is MdBlock.Heading -> {
            val size = BaseFontSize * HeadingStyle.scale(block.level)
            MdText(
                text = spansOf(block.text, colors),
                fontSize = size,
                fontWeight = HeadingStyle.weight(block.level),
                lineHeight = size * HeadingStyle.LINE_HEIGHT,
                color = colors.text,
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 4.dp),
                inlineContent = rememberKatexInlineContent(size, formulasOf(block.text)),
            )
        }
        is MdBlock.CodeBlock -> CodeBlockView(block, colors)
        // A quote lays out in its own text's direction (iOS: bar on each quote's own start edge). Markdown syntax
        // in block.raw (">", "*", "|") has no strong direction, so the first letter decides.
        is MdBlock.BlockQuote -> ReadsInOwnDirection(block.raw) {
            // The bar is drawn behind one column: an IntrinsicSize row crashed on tables and images inside.
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 8.dp)
                    // The bar sits on the reading start edge, beside the start padding (drawing is physical).
                    .drawBehind {
                        val bar = 3.dp.toPx()
                        drawRect(color = QuoteBarColor, topLeft = Offset(startAlignedLeft(0f, bar, size.width, layoutDirection), 0f), size = Size(bar, size.height))
                    }
                    .padding(start = 15.dp),
            ) {
                block.innerBlocks.forEach { RenderBlock(it) }
            }
        }
        is MdBlock.UnorderedList -> ListView(block.items.map { it.text }, colors) { _ ->
            Text("•  ", fontSize = BaseFontSize * 1.3f, color = colors.text)
        }
        is MdBlock.OrderedList -> ListView(block.items.map { it.text }, colors) { index ->
            Text("${block.startNum + index}.  ", fontSize = BaseFontSize, color = colors.text)
        }
        is MdBlock.TaskList -> Column(Modifier.padding(bottom = 8.dp)) {
            block.items.forEach { item ->
                ReadsInOwnDirection(item.text) {
                    Row(
                        modifier = Modifier.padding(start = 4.dp, bottom = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Checkbox(
                            checked = item.checked,
                            onCheckedChange = null,
                            modifier = Modifier.size(20.dp),
                            colors = CheckboxDefaults.colors(checkedColor = colors.link),
                        )
                        Spacer(Modifier.width(6.dp))
                        // A done item reads dimmed.
                        ItemText(item.text, colors, tint = colors.text.copy(alpha = if (item.checked) 0.5f else 1f))
                    }
                }
            }
        }
        is MdBlock.HorizontalRule -> HorizontalDivider(color = colors.divider, modifier = Modifier.padding(vertical = 8.dp))
        is MdBlock.Image -> ImageView(block)
        is MdBlock.Video -> RenderMdVideo(block)
        is MdBlock.Audio -> RenderMdAudio(block)
        is MdBlock.Table -> RenderTable(block)
        is MdBlock.MathDisplay -> MathDisplayView(block.latex)
    }
}

/** A bulleted or numbered list; [marker] draws the marker of item n. */
@Composable
private fun ListView(items: List<String>, colors: MarkdownColors, marker: @Composable (Int) -> Unit) {
    Column(Modifier.padding(bottom = 8.dp)) {
        items.forEachIndexed { index, text ->
            // Each item in its own direction, so its marker sits on its own text's start edge.
            ReadsInOwnDirection(text) {
                Row(Modifier.padding(start = 8.dp, bottom = 2.dp)) {
                    marker(index)
                    ItemText(text, colors)
                }
            }
        }
    }
}

/** A list or task item's body: inline markdown at body size, KaTeX for its formulas, taking the row's rest. */
@Composable
private fun RowScope.ItemText(text: String, colors: MarkdownColors, tint: Color = colors.text) {
    val formulas = rememberKatexInlineContent(BaseFontSize, formulasOf(text))
    MdText(spansOf(text, colors), Modifier.weight(1f), color = tint, inlineContent = formulas)
}

/**
 * A fenced code block: a registered rich-block renderer when one accepts the body (contract:
 * src/shared/blocks/README.md; invalid, streaming or oversize bodies fall through), else a header with
 * the language and a copy button over the code, scrolling sideways for long lines and capped at 400 dp
 * tall with its own vertical scroll (iOS SelectableMarkdownView).
 */
@Composable
private fun CodeBlockView(block: MdBlock.CodeBlock, colors: MarkdownColors) {
    val renderer = RichBlockRegistry.renderer(block.language.substringBefore(' '))
    if (renderer != null && RichBlockRegistry.accepts(renderer, block.code) && renderer.Render(block.code)) return

    val clipboard = LocalClipboardManager.current
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) {
            delay(1_500)
            copied = false
        }
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(bottom = 8.dp)
            // style: exception (Markdown and code: a fenced code block)
            .clip(RoundedCornerShape(8.dp))
            .background(colors.codeBg),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(start = 12.dp, end = 8.dp, top = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val language = block.language.ifEmpty { stringResource(R.string.markdown_code_block_default_language) }
            // style: exception (Markdown and code: a code block's language label)
            Text(language, Modifier.weight(1f), CodeLanguageColor, 11.sp)
            CopyCodeIcon(copied) {
                clipboard.setText(AnnotatedString(block.code))
                copied = true
            }
        }
        // Code reads left to right in every app language; only the header mirrors.
        KeepLtr {
            // Two boxes: one node takes one scroll modifier.
            Box(
                Modifier
                    .fillMaxWidth()
                    .heightIn(max = 400.dp)
                    .verticalScroll(rememberScrollState())
                    .padding(bottom = 8.dp),
            ) {
                Box(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp, vertical = 4.dp)) {
                    CodeText(block.code, colors.codeText)
                }
            }
        }
    }
}

/** The code block's copy control; a check in green for a moment after copying. */
@Composable
private fun CopyCodeIcon(copied: Boolean, onCopy: () -> Unit) {
    val glyph = if (copied) Icons.Default.Check else Icons.Default.ContentCopy
    val label = stringResource(if (copied) R.string.image_copied_toast else R.string.markdown_copy_code)
    // style: exception (Markdown and code: the copy glyph on the dark code well)
    val tint = if (copied) CopiedTint else Color.White.copy(alpha = 0.4f)
    Icon(glyph, label, Modifier.size(SenkoIconSize.inline).clickable(onClick = onCopy), tint)
}

/** Code in monospace, a little smaller and tighter than body text. */
@Composable
private fun CodeText(code: String, color: Color) {
    val size = BaseFontSize * 0.85f
    val leading = BaseLineHeight * 0.9f
    Text(code, color = color, fontFamily = FontFamily.Monospace, lineHeight = leading, fontSize = size)
}

/**
 * A markdown image. Tapping opens the conversation gallery (with the message id) or else the link
 * handler. The file is resolved through the owning session first ([resolveMdMediaFile]); the decode
 * size is capped ([limitDisplaySize]: in a vertically scrolling column Coil would otherwise decode a
 * tall chart at full size, past the canvas limit); a failed load shows [BrokenImagePlaceholder].
 */
@Composable
private fun ImageView(block: MdBlock.Image) {
    val onImage = LocalMarkdownImageTapHandler.current
    val onUrl = LocalMarkdownUrlClickHandler.current
    val messageId = LocalShardId.current?.messageId
    val onTap: (() -> Unit)? = when {
        onImage != null && messageId != null -> { -> onImage(messageId, block.url) }
        onUrl != null -> { -> onUrl(block.url) }
        else -> null
    }
    val context = LocalContext.current
    val sessionId = LocalMarkdownSessionId.current
    val file = remember(block.url, sessionId) { resolveMdMediaFile(context, block.url, sessionId) }
    // A hairline and a soft shadow make a white chart read as a card; shadow, clip, then border.
    // style: exception (Markdown and code: an image or chart inside a Markdown reply)
    val shape = RoundedCornerShape(8.dp)
    val frame = Modifier
        .fillMaxWidth()
        .padding(bottom = 8.dp)
        .shadow(elevation = 2.dp, shape = shape, clip = false, ambientColor = ChatColors.inputShadow, spotColor = ChatColors.inputShadow)
        .clip(shape)
        // style: exception (Markdown and code: an image or chart inside a Markdown reply)
        .border(1.dp, ChatColors.thumbnailBorder, shape)
        .let { if (onTap != null) it.clickable { onTap() } else it }
    // Remembered: this recomposes on every streaming flush.
    val request = remember(file, block.url) {
        ImageRequest.Builder(context).data(file ?: block.url).limitDisplaySize().build()
    }
    SubcomposeAsyncImage(model = request, contentDescription = block.alt, modifier = frame, contentScale = ContentScale.FillWidth) {
        when (painter.state) {
            is AsyncImagePainter.State.Error -> BrokenImagePlaceholder(alt = block.alt)
            // A loading image has no size yet; hold a card's space so the reply doesn't jump.
            is AsyncImagePainter.State.Loading, AsyncImagePainter.State.Empty -> LoadingImagePlaceholder()
            else -> SubcomposeAsyncImageContent()
        }
    }
}

/** The space a markdown image holds while it loads, in the broken-image card's shape. */
@Composable
private fun LoadingImagePlaceholder() {
    ImagePlaceholderCard { palette ->
        // style: exception (Chat content: an image placeholder in a message)
        CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.dp, color = palette.secondaryText)
    }
}

/** What a markdown image shows when its file is gone or the load failed, so the gap is explained. */
@Composable
private fun BrokenImagePlaceholder(alt: String?) {
    val caption = alt?.takeIf { it.isNotBlank() } ?: stringResource(R.string.markdown_image_not_available)
    ImagePlaceholderCard { palette ->
        Column(
            Modifier.padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Icon(Icons.Outlined.BrokenImage, null, Modifier.size(SenkoIconSize.large), palette.secondaryText)
            Text(
                caption,
                color = palette.secondaryText,
                // style: exception (Chat content: an image placeholder in a message)
                fontSize = 12.sp,
                overflow = TextOverflow.Ellipsis,
                maxLines = 2,
                textAlign = TextAlign.Center,
            )
        }
    }
}

/** The 4:3 card both image placeholders use, its content centred. */
@Composable
private fun ImagePlaceholderCard(content: @Composable (com.usesenko.app.ui.theme.ChatPalette) -> Unit) {
    val palette = LocalChatPalette.current
    Box(Modifier.fillMaxWidth().aspectRatio(4f / 3f).background(palette.toolBg), contentAlignment = Alignment.Center) {
        content(palette)
    }
}

/**
 * Inline KaTeX slots for the formulas of one text, one per distinct formula. A slot starts at
 * [InlineMath.estimateSize] and takes the bitmap's measured size once KaTeX answers, so a generous
 * estimate doesn't leave a gap after the formula. Centred on the line: the bitmap carries its own
 * padding, so centring keeps formula and text optically aligned.
 */
@Composable
internal fun rememberKatexInlineContent(fontSize: TextUnit, latexList: List<String>): Map<String, InlineTextContent> {
    if (latexList.isEmpty()) return emptyMap()
    // In em of the surrounding text, so the size follows the font scale like the text does.
    val measured = remember(fontSize) { mutableStateMapOf<String, Pair<TextUnit, TextUnit>>() }
    val sizes = measured.toMap()
    val fontPx = with(LocalDensity.current) { fontSize.toPx() }
    return remember(fontSize, latexList, sizes, fontPx) {
        latexList.toSet().associateTo(HashMap(latexList.size)) { latex ->
            val (width, height) = sizes[latex] ?: InlineMath.estimateSize(latex, fontSize)
            InlineMath.tagFor(latex) to InlineTextContent(
                placeholder = Placeholder(width = width, height = height, placeholderVerticalAlign = PlaceholderVerticalAlign.TextCenter),
            ) {
                RenderInlineMath(latex = latex, fontSize = fontSize) { widthPx, heightPx ->
                    if (fontPx > 0f) measured[latex] = (widthPx / fontPx).em to (heightPx / fontPx).em
                }
            }
        }
    }
}

/** A formula rendered at [fontSize] for the theme and system font scale; null until KaTeX answers. */
@Composable
private fun katexBitmap(latex: String, displayMode: Boolean, fontSize: TextUnit): KatexRenderResult? {
    val context = LocalContext.current
    val isDark = ChatColors.isDark
    val cssPx = KatexRenderPolicy.cssFontPx(fontSize.value, LocalDensity.current.fontScale)
    val result by produceState<KatexRenderResult?>(initialValue = null, key1 = latex, key2 = isDark, key3 = cssPx) {
        value = KatexWebViewPool.render(context = context, latex = latex, displayMode = displayMode, isDark = isDark, fontSizePx = cssPx)
    }
    return result
}

/**
 * An inline formula: the KaTeX bitmap at its natural size, shrunk to fit if the slot came out smaller
 * (shrunk is readable, clipped is not); the source in monospace while loading or on error.
 */
@Composable
private fun RenderInlineMath(latex: String, fontSize: TextUnit, onMeasured: (widthPx: Float, heightPx: Float) -> Unit) {
    val rendered = katexBitmap(latex, displayMode = false, fontSize = fontSize)
    val report by rememberUpdatedState(onMeasured)
    LaunchedEffect(rendered) {
        rendered?.let { report(it.bitmap.width.toFloat(), it.bitmap.height.toFloat()) }
    }
    val palette = currentMdColors()
    if (rendered == null) {
        Text(text = latex, fontSize = fontSize * 0.9f, fontFamily = FontFamily.Monospace, color = palette.text)
        return
    }
    val density = LocalDensity.current.density
    val width = (rendered.bitmap.width / density).dp
    val height = (rendered.bitmap.height / density).dp
    BoxWithConstraints(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.CenterStart) {
        val fit = KatexRenderPolicy.fitScale(width.value, height.value, maxWidth.value, maxHeight.value)
        Image(
            bitmap = rendered.bitmap.asImageBitmap(),
            contentDescription = stringResource(R.string.markdown_math_a11y, latex),
            modifier = Modifier.size(width * fit, height * fit),
            contentScale = ContentScale.Fit,
        )
    }
}

/** A display formula, centred and shrunk to the width if needed; the source while loading or on error. */
@Composable
private fun MathDisplayView(latex: String) {
    val rendered = katexBitmap(latex, displayMode = true, fontSize = BaseFontSize)
    val colors = currentMdColors()
    BoxWithConstraints(
        modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp, horizontal = 4.dp),
        contentAlignment = Alignment.Center,
    ) {
        if (rendered == null) {
            KeepLtr {
                Text(
                    text = latex,
                    fontSize = BaseFontSize * 0.95f,
                    fontFamily = FontFamily.Monospace,
                    color = colors.text,
                    textAlign = TextAlign.Center,
                )
            }
            return@BoxWithConstraints
        }
        val density = LocalDensity.current.density
        val width = (rendered.bitmap.width / density).dp
        val height = (rendered.bitmap.height / density).dp
        // Shrinks to the width, never grows.
        val fit = KatexRenderPolicy.fitScale(width.value, height.value, maxWidth.value, Float.POSITIVE_INFINITY)
        Image(
            bitmap = rendered.bitmap.asImageBitmap(),
            contentDescription = stringResource(R.string.markdown_math_a11y, latex),
            modifier = Modifier.size(width * fit, height * fit),
            contentScale = ContentScale.Fit,
        )
    }
}
