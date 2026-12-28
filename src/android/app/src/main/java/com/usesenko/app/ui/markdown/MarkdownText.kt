package com.usesenko.app.ui.markdown

import com.usesenko.app.ui.components.SenkoIconButton
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler
import com.usesenko.app.ui.chat.text.MarkdownColors
import com.usesenko.app.ui.components.rememberSenkoConfirmation
import com.usesenko.app.ui.markdown.MarkdownParser.Block
import com.usesenko.app.ui.theme.SenkoIconSize

/** How text in a preview is drawn, handed down the block tree as one value. */
private class PreviewInk(val color: Color, val style: TextStyle, val formulas: Map<String, MarkdownParser.MathSpan>) {
    fun tinted(other: Color) = PreviewInk(other, style, formulas)
    fun styled(other: TextStyle) = PreviewInk(color, other, formulas)
}

/** A preview of [markdown] for short texts outside the chat, such as skills and voice notes. */
@Composable
fun MarkdownText(
    markdown: String,
    color: Color = MaterialTheme.colorScheme.onSurface,
    style: TextStyle = MaterialTheme.typography.bodyMedium,
) {
    val document = remember(markdown) { MarkdownParser.parseWithMath(markdown) }
    val ink = remember(document, color, style) { PreviewInk(color, style, document.mathSpans.associateBy { it.placeholder }) }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        document.blocks.forEach { PreviewBlock(it, ink) }
    }
}

@Composable
private fun PreviewBlock(block: Block, ink: PreviewInk) {
    when (block) {
        is Block.Paragraph -> PreviewRuns(block.content, ink)
        is Block.Heading -> PreviewHeading(block, ink)
        is Block.CodeBlock -> PreviewCode(block)
        is Block.Blockquote -> PreviewQuote(block, ink)
        is Block.BulletList -> PreviewList(block.items, null, ink)
        is Block.NumberedList -> PreviewList(block.items, block.startNumber, ink)
        is Block.Table -> PreviewTable(block, ink)
        is Block.ThematicBreak -> HorizontalDivider(Modifier.padding(vertical = 4.dp), color = ink.color.copy(alpha = .3f))
        is Block.MathBlock -> MathBlockView(latex = block.latex)
        is Block.Image -> PreviewImage(block.url, block.alt)
        is Block.Video -> PreviewMedia(block.url, block.alt, video = true)
        is Block.Audio -> PreviewMedia(block.url, block.alt, video = false)
    }
}

/** The text style of a heading of [level], levels past 6 drawn as 6. */
private fun headingStyle(level: Int, body: TextStyle): TextStyle {
    val size = when (level) {
        // style: exception (Markdown and code: Markdown heading sizes)
        1 -> 24.sp
        // style: exception (Markdown and code: Markdown heading sizes)
        2 -> 20.sp
        // style: exception (Markdown and code: Markdown heading sizes)
        3 -> 18.sp
        // style: exception (Markdown and code: Markdown heading sizes)
        4 -> 16.sp
        // style: exception (Markdown and code: Markdown heading sizes)
        5 -> 15.sp
        // style: exception (Markdown and code: Markdown heading sizes)
        else -> 14.sp
    }
    val weight = when (level) {
        1, 2 -> FontWeight.Bold
        3, 4 -> FontWeight.SemiBold
        else -> FontWeight.Medium
    }
    return body.copy(fontSize = size, lineHeight = size * 1.3f, fontWeight = weight)
}

@Composable
private fun PreviewHeading(heading: Block.Heading, ink: PreviewInk) {
    Box(Modifier.semantics { heading() }) {
        PreviewRuns(heading.content, ink.styled(headingStyle(heading.level, ink.style)))
    }
}

@Composable
private fun PreviewQuote(quote: Block.Blockquote, ink: PreviewInk) {
    val inner = ink.tinted(MaterialTheme.colorScheme.onSurfaceVariant)
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
        Box(Modifier.width(3.dp).fillMaxHeight().background(Color(0xFFFF9500)))
        Column(Modifier.padding(start = 9.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            quote.blocks.forEach { PreviewBlock(it, inner) }
        }
    }
}

@Composable
private fun PreviewList(items: List<MarkdownParser.ListItem>, start: Int?, ink: PreviewInk) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        items.forEachIndexed { index, item ->
            Row(Modifier.fillMaxWidth()) {
                val checked = item.checked
                if (start == null && checked != null) {
                    PreviewCheckmark(checked, ink.color)
                } else {
                    val marker = if (start == null) "•" else "${start + index}."
                    Text(marker, Modifier.padding(end = 8.dp), ink.color, style = ink.style)
                }
                Box(Modifier.weight(1f)) { PreviewRuns(item.content, ink) }
            }
        }
    }
}

@Composable
private fun PreviewCheckmark(checked: Boolean, color: Color) {
    Icon(
        imageVector = if (checked) Icons.Default.CheckBox else Icons.Default.CheckBoxOutlineBlank,
        contentDescription = null,
        modifier = Modifier
            .padding(end = 4.dp, top = 2.dp)
            .size(SenkoIconSize.control)
            .semantics { toggleableState = if (checked) ToggleableState.On else ToggleableState.Off },
        tint = color.copy(alpha = .6f),
    )
}

@Composable
private fun PreviewTable(table: Block.Table, ink: PreviewInk) {
    val border = ink.color.copy(alpha = .2f)
    val headerInk = ink.styled(ink.style.copy(fontWeight = FontWeight.Bold))
    Column(
        Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .testTag("preview.table")
            // style: exception (Markdown and code: a Markdown table)
            .border(.5.dp, border, RoundedCornerShape(4.dp)),
    ) {
        PreviewTableRow(table.headers, table.alignments, headerInk, Modifier.background(MaterialTheme.colorScheme.surfaceContainerHighest))
        HorizontalDivider(color = border)
        table.rows.forEach { cells ->
            PreviewTableRow(cells, table.alignments, ink, Modifier)
            HorizontalDivider(color = border)
        }
    }
}

@Composable
private fun PreviewTableRow(cells: List<String>, alignments: List<MarkdownParser.Alignment>, ink: PreviewInk, modifier: Modifier) {
    Row(Modifier.height(IntrinsicSize.Min).then(modifier)) {
        cells.forEachIndexed { column, text ->
            val placement = when (alignments.getOrNull(column)) {
                MarkdownParser.Alignment.CENTER -> Alignment.Center
                MarkdownParser.Alignment.RIGHT -> Alignment.CenterEnd
                else -> Alignment.CenterStart
            }
            Box(Modifier.width(120.dp).padding(horizontal = 8.dp, vertical = 6.dp), contentAlignment = placement) {
                PreviewRuns(text, ink)
            }
        }
    }
}

@Composable
private fun PreviewCode(block: Block.CodeBlock) {
    val context = LocalContext.current
    val copied = key(block.code) { rememberSenkoConfirmation(stringResource(R.string.image_copied_toast)) }
    // style: exception (Markdown and code: a fenced code block)
    Surface(shape = RoundedCornerShape(8.dp), color = MaterialTheme.colorScheme.surfaceContainerHighest) {
        Column(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = block.language.ifEmpty { stringResource(R.string.markdown_code_block_default_language) },
                    modifier = Modifier.weight(1f),
                    style = MaterialTheme.typography.labelSmall,
                )
                SenkoIconButton(Icons.Default.ContentCopy, stringResource(R.string.markdown_copy_code), onClick = { copyCode(context, block.code); copied.confirm() }, selected = null,
                    confirmation = copied)
            }
            Text(
                text = block.code,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 400.dp)
                    .horizontalScroll(rememberScrollState())
                    .padding(12.dp, 8.dp),
                // style: exception (Markdown and code: code block text and syntax colour)
                style = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 18.sp, color = Color(0xFF4EC9B0)),
            )
        }
    }
}

private fun copyCode(context: Context, code: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("code", code))
}

private fun openPreviewLink(context: Context, url: String) {
    if (BrowserExternalSchemeHandler.handle(context, url, BrowserExternalSchemeHandler.Origin.USER_INITIATED)) return
    // Guarded: a device may have nothing that opens this url.
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
}

@Composable
private fun previewColors(ink: PreviewInk): MarkdownColors {
    val palette = MaterialTheme.colorScheme
    return MarkdownColors(
        text = ink.color,
        codeText = ink.color,
        codeBg = palette.surfaceContainerHighest,
        inlineCodeText = palette.primary,
        inlineCodeBg = palette.surfaceContainerHighest,
        link = palette.primary,
        blockquote = palette.onSurfaceVariant,
        divider = palette.outline,
        tableBorder = palette.outline,
        tableHeaderBg = palette.surfaceContainerHighest,
    )
}

@Composable
private fun PreviewRuns(text: String, ink: PreviewInk) {
    val context = LocalContext.current
    val colors = previewColors(ink)
    val listener = remember(context) {
        LinkInteractionListener { link -> (link as? LinkAnnotation.Url)?.let { openPreviewLink(context, it.url) } }
    }
    val pieces = remember(text, ink.formulas) { PreviewText.pieces(text, ink.formulas) }
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        pieces.forEach { piece ->
            if (piece.formula) {
                KaTeXRenderView(piece.text, displayMode = false)
            } else {
                val annotated = remember(piece.text, colors, ink.style.fontSize, listener) {
                    PreviewText.annotate(piece.text, colors, ink.style.fontSize, listener)
                }
                Text(annotated, color = ink.color, style = ink.style)
            }
        }
    }
}
