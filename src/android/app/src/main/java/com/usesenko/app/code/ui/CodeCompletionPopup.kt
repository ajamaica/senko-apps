package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.List
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.Category
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.DataObject
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Functions
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Numbers
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.ViewModule
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.code.core.CodeCompletionItem
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSignatureHelp
import com.usesenko.app.code.core.CodeUntrustedText

/** Where an overlay sits: under the caret's line, or above it when there is no room below. */
internal fun caretAnchor(editor: CodeEditorState, pos: CodePos): Pair<Int, Int> {
    val x = (editor.textLeft + editor.xOf(pos.line, editor.displayCol(pos)) - editor.scrollX).toInt()
    val below = ((pos.line + 1) * editor.lineHeight - editor.scrollY).toInt()
    return x to below
}

/** Server text as a Text's style wants it: left to right, whatever the app's language (its runs are isolated). */
@Composable
internal fun serverTextStyle(base: TextStyle, mono: Boolean = false): TextStyle =
    base.copy(textDirection = TextDirection.Ltr, fontFamily = if (mono) FontFamily.Monospace else base.fontFamily)

/**
 * A running server's completion list under the caret (above it when there is no room): up to eight 48 dp rows that
 * scroll, each a button with the kind's icon, the label and the detail line, the selected row marked (↑ / ↓ move it,
 * Return or Tab put it in, Esc or a tap elsewhere closes the list), and the selected row's documentation under them.
 * Every text is the server's: shown plain through [CodeUntrustedText] (hidden characters visible, cut at the engine's
 * 1 KiB), never as Markdown, HTML or a link. The list is `code.completion.popup`; rows are `code.completion.item.<n>`,
 * detail lines `code.completion.detail.<n>`. iOS twin: Code/UI/CodeCompletionPopup.swift.
 */
@Composable
fun CodeCompletionPopup(model: CodeWorkspaceModel) {
    val shown = model.completion ?: return
    if (shown.tab != model.activeTab) return
    val editor = model.editor
    val density = LocalDensity.current
    var size by remember { mutableStateOf(IntSize.Zero) }
    var popup by remember { mutableStateOf(IntSize.Zero) }
    // Read on each draw of the editor (a scroll moves the list with the caret).
    editor.version
    val (x, below) = caretAnchor(editor, shown.caret)
    val width = with(density) { 300.dp.roundToPx() }
    val title = stringResource(R.string.code_completion_title)
    val list = rememberLazyListState()
    LaunchedEffect(shown.selected) { list.animateScrollToItem(shown.selected) }
    Box(Modifier.fillMaxSize().onSizeChanged { size = it }) {
        val left = x.coerceIn(0, maxOf(0, size.width - width))
        val top = if (below + popup.height > size.height) maxOf(0, below - editor.lineHeight.toInt() - popup.height) else below
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
            Column(Modifier.offset { IntOffset(left, top) }.width(300.dp).onSizeChanged { popup = it }
                .senkoCard()
                .semantics { contentDescription = title }
                .testTag("code.completion.popup")) {
                LazyColumn(Modifier.heightIn(max = (49 * CodeCompletionShown.MAX_ROWS).dp), state = list) {
                    itemsIndexed(shown.shown) { index, item -> CompletionRow(index, item, index == shown.selected) { model.acceptCompletion(index) } }
                }
                val documentation = shown.shown.getOrNull(shown.selected)?.documentation
                if (!documentation.isNullOrEmpty()) {
                    Box(Modifier.fillMaxWidth().height(1.dp).background(MaterialTheme.colorScheme.outlineVariant))
                    Text(CodeUntrustedText.shown(documentation, CodeUntrustedText.ITEM_BYTES),
                        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp).testTag("code.completion.documentation"),
                        style = serverTextStyle(MaterialTheme.typography.bodySmall), color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable
private fun CompletionRow(index: Int, item: CodeCompletionItem, selected: Boolean, onClick: () -> Unit) {
    val label = CodeUntrustedText.shown(item.label, CodeUntrustedText.ITEM_BYTES)
    val detail = item.detail?.takeIf { it.isNotEmpty() }?.let { CodeUntrustedText.shown(it, CodeUntrustedText.ITEM_BYTES) }
    val spoken = if (detail != null) "$label, $detail" else label
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .background(if (selected) MaterialTheme.colorScheme.surfaceContainerHighest else MaterialTheme.colorScheme.surfaceContainer)
        .clickable(onClick = onClick)
        .semantics(mergeDescendants = true) { contentDescription = spoken; this.selected = selected }
        .padding(horizontal = 12.dp).testTag("code.completion.item.$index"), verticalAlignment = Alignment.CenterVertically) {
        Icon(kindIcon(item.kind), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(label, style = serverTextStyle(MaterialTheme.typography.bodyMedium, mono = true), color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (detail != null) {
                Text(detail, Modifier.testTag("code.completion.detail.$index"), style = serverTextStyle(MaterialTheme.typography.labelSmall),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** The icon for an LSP CompletionItemKind (1–25); anything else a plain code symbol. */
private fun kindIcon(kind: Int?): ImageVector = when (kind) {
    1 -> Icons.Outlined.TextFields
    2, 3, 4 -> Icons.Outlined.Functions
    5, 10 -> Icons.Outlined.Tune
    6 -> Icons.Outlined.DataObject
    7, 22, 25 -> Icons.Outlined.Category
    8 -> Icons.Outlined.ViewModule
    9 -> Icons.Outlined.Inventory2
    12, 21 -> Icons.Outlined.Numbers
    13, 20 -> Icons.AutoMirrored.Outlined.List
    14 -> Icons.Outlined.Key
    16 -> Icons.Outlined.Palette
    17 -> Icons.Outlined.Description
    19 -> Icons.Outlined.Folder
    23 -> Icons.Outlined.Build
    else -> Icons.Outlined.Code
}

/**
 * A running server's signature help over the caret: one line, monospaced, the active parameter in bold (the engine's
 * UTF-16 offsets in the label). Shown on `(` and `,`, hidden on `)`, Esc, another tab or the caret leaving the line. The
 * label is the server's text: plain, hidden characters visible ([CodeUntrustedText]); the bold is the only style, no link.
 * `code.signature.banner` (its description: the whole signature, then the bold parameter). iOS twin: CodeSignatureBanner.swift.
 */
@Composable
// style: exception (Style composition: a senkoCard holding the server's signature text over the editor; draws no control look of its own)
fun CodeSignatureBanner(model: CodeWorkspaceModel) {
    val shown = model.signature ?: return
    if (shown.tab != model.activeTab) return
    val (signature, parameter) = shown.help.shown ?: return
    val parts = signatureParts(signature.label, parameter)
    val editor = model.editor
    var banner by remember { mutableStateOf(IntSize.Zero) }
    var size by remember { mutableStateOf(IntSize.Zero) }
    editor.version
    // Anchored where it was asked (the call's `(` or `,`), not wherever the caret is now on that line.
    val (x, below) = caretAnchor(editor, CodePos(shown.line, shown.col))
    val lineTop = below - editor.lineHeight.toInt()
    // Above the caret's line; below it when the line is at the top.
    val top = if (lineTop - banner.height >= 0) lineTop - banner.height else below
    val spoken = parts.first + parts.second + parts.third
    Box(Modifier.fillMaxSize().onSizeChanged { size = it }) {
        val left = x.coerceIn(0, maxOf(0, size.width - banner.width))
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
            Text(AnnotatedString.Builder().apply {
                append(parts.first)
                pushStyle(SpanStyle(fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurface))
                append(parts.second)
                pop()
                append(parts.third)
            }.toAnnotatedString(),
                Modifier.offset { IntOffset(left, top) }.onSizeChanged { banner = it }
                    .senkoCard()
                    .padding(horizontal = SenkoSpace.s10, vertical = SenkoSpace.s6)
                    .semantics { contentDescription = if (parts.second.isEmpty()) spoken else "$spoken, ${parts.second}" }
                    .testTag("code.signature.banner"),
                style = serverTextStyle(MaterialTheme.typography.bodySmall, mono = true), color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * The signature's label split around the bold parameter (offsets clamped into the label and moved off the inside of a
 * surrogate pair), each part shown plain. No parameter (or no offsets): all of it before.
 */
internal fun signatureParts(label: String, parameter: CodeSignatureHelp.Parameter?): Triple<String, String, String> {
    fun show(from: Int, to: Int) = CodeUntrustedText.shown(label.substring(from, to), CodeUntrustedText.ITEM_BYTES)
    val start = parameter?.start
    val end = parameter?.end
    if (start == null || end == null) return Triple(show(0, label.length), "", "")
    fun clamp(offset: Int): Int {
        val value = offset.coerceIn(0, label.length)
        return if (value > 0 && value < label.length && Character.isLowSurrogate(label[value])) value - 1 else value
    }
    val from = clamp(minOf(start, end))
    val to = maxOf(from, clamp(maxOf(start, end)))
    return Triple(show(0, from), show(from, to), show(to, label.length))
}
