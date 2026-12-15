package com.usesenko.app.ui.chat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ErrorOutline
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoPassingNoteState
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.text.MarkdownColors
import com.usesenko.app.ui.chat.text.MarkdownParseCache
import com.usesenko.app.ui.chat.text.MdBlock
import com.usesenko.app.ui.chat.text.TableLayout
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.direction.ReadsInOwnDirection
import com.usesenko.app.ui.direction.inReadingDirection

/**
 * Horizontal scroll positions of tables, by a stable table identity (message, shard, header row).
 * `rememberScrollState` is positional, and a streaming re-parse or the live→finished move recreates
 * the table elsewhere in the tree, which used to snap a wide table back to its left edge (Android twin
 * of iOS T-ios-table-hscroll-offset-lost). The header row is the identity because rows stream in under
 * it; two tables with the same header in one shard share an offset (they have the same columns). Pure
 * Kotlin LRU of 64: android.util.LruCache is a throwing stub in unit tests.
 */
internal object TableHScrollStates {
    private const val MAX_ENTRIES = 64

    private val states = object : LinkedHashMap<String, ScrollState>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ScrollState>): Boolean = size > MAX_ENTRIES
    }

    fun stateFor(key: String): ScrollState = synchronized(states) { states.getOrPut(key) { ScrollState(0) } }
}

/**
 * A markdown table: header row shaded, cells separated by hairlines, the whole framed and scrolling
 * sideways when wider than the screen. Column widths follow [TableLayout.columnWidths]. Cells are
 * selectable whole ([MdText] atomic units), and while composed the table publishes Copy Table / Copy
 * Table Image to the selection toolbar (iOS copyTable / copyTableImage).
 */
@Composable
internal fun RenderTable(block: MdBlock.Table) {
    val colors = currentMdColors()
    val columns = TableLayout.columnCount(block.headers, block.rows)
    if (columns == 0) return
    val rows = TableLayout.allRows(block.headers, block.rows)
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val layer = rememberGraphicsLayer()
    val copiedToast = stringResource(R.string.markdown_table_copied_toast)
    val imageCopiedToast = stringResource(R.string.markdown_table_image_copied_toast)
    val imageFailedToast = stringResource(R.string.markdown_table_image_copy_failed_toast)
    val controller = LocalSenkoSelectionController.current
    val notes = LocalSenkoPassingNotes.current
    val shardId = LocalShardId.current
    val messageId = shardId?.messageId
    val scroll = if (shardId != null) {
        val key = TableLayout.scrollKey(shardId.messageId, shardId.shardId, block.headers)
        remember(key) { TableHScrollStates.stateFor(key) }
    } else {
        rememberScrollState()
    }
    if (controller != null && messageId != null) {
        DisposableEffect(controller, messageId, block.raw) {
            val actions = SelectionController.TableActions(
                copyTableMarkdown = { copyTableSource(context, notes, block.raw, copiedToast) },
                copyTableImage = { copyTableImage(scope, layer, context, notes, imageCopiedToast, imageFailedToast) },
            )
            controller.rememberTableActions(messageId, actions)
            onDispose { controller.forgetTableActions(messageId) }
        }
    }
    // The table lays out in its own direction (first strong character, else the app's): an Arabic table starts on
    // the right, an English one on the left, whatever the app direction (iOS TableAttachment). Each cell keeps its own.
    // The pipes and dashes in block.raw are not strong characters, so the first header letter decides.
    // The viewport width is read outside the horizontal scroll, where it is still finite.
    ReadsInOwnDirection(block.raw) { BoxWithConstraints(modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp)) {
        val viewportPx = with(LocalDensity.current) { maxWidth.toPx() }.toInt()
        Box(
            // Order matters: the border and the recording sit outside the scroll, so Copy Table Image
            // captures the visible, scrolled frame with its border.
            modifier = Modifier
                .fillMaxWidth()
                // style: exception (Markdown and code: a Markdown table)
                .clip(RoundedCornerShape(6.dp))
                // style: exception (Markdown and code: a Markdown table)
                .border(1.dp, colors.tableBorder, RoundedCornerShape(6.dp))
                .drawWithContent {
                    layer.record { this@drawWithContent.drawContent() }
                    drawLayer(layer)
                }
                .horizontalScroll(scroll),
        ) {
            TableGrid(rows, columns, isHeader = { it == 0 && block.headers.isNotEmpty() }, colors, viewportPx)
        }
    } }
}

@Composable
private fun TableGrid(rows: List<List<String>>, columns: Int, isHeader: (Int) -> Boolean, colors: MarkdownColors, viewportPx: Int) {
    val line = colors.tableBorder
    val stroke = with(LocalDensity.current) { 1.dp.toPx() }
    Layout(
        content = {
            rows.forEachIndexed { r, cells ->
                val header = isHeader(r)
                val lastRow = r == rows.size - 1
                for (c in 0 until columns) {
                    val lastColumn = c == columns - 1
                    Box(
                        modifier = Modifier
                            .then(if (header) Modifier.background(colors.tableHeaderBg) else Modifier)
                            .drawBehind {
                                // The column divider is on the cell's end edge (the row of cells mirrors).
                                if (!lastColumn) inReadingDirection {
                                    drawLine(line, Offset(size.width - stroke / 2, 0f), Offset(size.width - stroke / 2, size.height), strokeWidth = stroke)
                                }
                                if (!lastRow) {
                                    drawLine(line, Offset(0f, size.height - stroke / 2), Offset(size.width, size.height - stroke / 2), strokeWidth = stroke)
                                }
                            }
                            .padding(horizontal = 10.dp, vertical = 8.dp),
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        val cell = cells.getOrElse(c) { "" }
                        MdText(
                            text = MarkdownParseCache.inline(cell, colors, autolink = true),
                            // style: exception (Markdown and code: a Markdown table cell)
                            fontSize = 14.sp,
                            fontWeight = if (header) FontWeight.SemiBold else null,
                            color = colors.text,
                            // style: exception (Markdown and code: a Markdown table cell's inline math)
                            inlineContent = rememberKatexInlineContent(14.sp, MarkdownParseCache.mathLatex(cell)),
                            // A long-press takes the whole cell ("1,200" would stop at the comma otherwise).
                            isAtomicSelectionUnit = true,
                        )
                    }
                }
            }
        },
    ) { measurables, _ ->
        // Intrinsics first (a measurable may be measured once per pass), then each cell at its column's width.
        val widths = TableLayout.columnWidths({ measurables[it].maxIntrinsicWidth(0) }, measurables.size, rows.size, columns, viewportPx)
        val cap = TableLayout.maxCellWidth(viewportPx)
        val heights = IntArray(rows.size)
        val placeables = Array(rows.size) { r ->
            Array(columns) { c ->
                measurables[r * columns + c].measure(Constraints.fixedWidth(widths[c].coerceIn(0, cap))).also {
                    heights[r] = maxOf(heights[r], it.height)
                }
            }
        }
        layout(widths.sum(), heights.sum()) {
            var y = 0
            for (r in rows.indices) {
                var x = 0
                for (c in 0 until columns) {
                    val p = placeables[r][c]
                    // placeRelative: columns run from the table's start edge (mirrored in an RTL table).
                    p.placeRelative(x, y + (heights[r] - p.height) / 2)
                    x += widths[c]
                }
                y += heights[r]
            }
        }
    }
}

private fun copyTableSource(context: Context, notes: SenkoPassingNoteState, markdown: String, toast: String) {
    if (markdown.isEmpty()) return
    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("table", markdown))
    notes.show(toast, Icons.Outlined.ContentCopy)
}

/** The recorded table as a PNG in cache/share, put on the clipboard through the file provider. */
private fun copyTableImage(scope: CoroutineScope, layer: GraphicsLayer, context: Context, notes: SenkoPassingNoteState, copied: String,
    failed: String) {
    scope.launch {
        try {
            val bitmap = layer.toImageBitmap().asAndroidBitmap()
            withContext(Dispatchers.IO) {
                val dir = java.io.File(context.cacheDir, "share").apply { mkdirs() }
                val png = java.io.File(dir, "table_${System.currentTimeMillis()}.png")
                png.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
                val uri = androidx.core.content.FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", png)
                context.grantUriPermission("*", uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                val clip = ClipData.newUri(context.contentResolver, "table-image", uri)
                withContext(Dispatchers.Main) {
                    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(clip)
                    notes.show(copied, Icons.Outlined.ContentCopy)
                }
            }
        } catch (e: Exception) {
            notes.show(failed, Icons.Outlined.ErrorOutline)
        }
    }
}
