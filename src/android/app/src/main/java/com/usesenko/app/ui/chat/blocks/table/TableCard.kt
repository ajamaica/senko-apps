package com.usesenko.app.ui.chat.blocks.table

import com.usesenko.app.ui.theme.ChatColors
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.TableChart
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog

object TableBlockRenderer : RichBlockRenderer {
    override val language = TableBlock.LANGUAGE
    override val maxBytes = TableBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = TableCard(body)
}

/** ```table card: first rows and columns inline, the whole table full screen. Returns false when invalid. */
@Composable
fun TableCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { TableBlock.parse(body) } ?: return false
    var fullScreen by remember { mutableStateOf(false) }
    val heading = block.title ?: stringResource(R.string.chat_table_title)
    val highlight = MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)

    RichCard(
        openLabel = stringResource(R.string.chat_table_open),
        bodyHeight = TableCardModel.cardHeightDp(block).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
    ) {
        Surface(color = ChatColors.secondaryBg, modifier = Modifier.matchParentSize()) {
            Column(Modifier.padding(horizontal = 12.dp)) {
                Row(Modifier.height(TableCardModel.TITLE_DP.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.TableChart, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(SenkoIconSize.control))
                    Spacer(Modifier.width(6.dp))
                    Text(heading, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                val cols = TableCardModel.inlineColumns(block)
                InlineRow(block.columns.take(cols), header = true, background = Color.Transparent)
                HorizontalDivider()
                for (r in 0 until TableCardModel.inlineRows(block)) {
                    InlineRow(block.rows[r].take(cols), header = false, background = if (r == block.highlight) highlight else Color.Transparent)
                }
                if (TableCardModel.hasMore(block)) {
                    Text(
                        stringResource(R.string.chat_table_see_all, block.rows.size, block.columns.size),
                        style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary, maxLines = 1,
                        modifier = Modifier.height(TableCardModel.ROW_DP.dp).padding(top = 6.dp),
                    )
                }
            }
        }
    }
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(heading, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f))
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_table_close))
            }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).horizontalScroll(rememberScrollState()).padding(16.dp)) {
                FullRow(block.columns, header = true, background = Color.Transparent)
                HorizontalDivider(Modifier.width((FULL_CELL_DP * block.columns.size).dp))
                block.rows.forEachIndexed { r, row ->
                    FullRow(row, header = false, background = if (r == block.highlight) highlight else Color.Transparent)
                }
            }
        }
    }
    return true
}

private const val FULL_CELL_DP = 140

@Composable
private fun InlineRow(cells: List<String>, header: Boolean, background: Color) {
    Row(Modifier.fillMaxWidth().height(TableCardModel.ROW_DP.dp).background(background), verticalAlignment = Alignment.CenterVertically) {
        for (cell in cells) {
            Text(
                cell,
                style = if (header) MaterialTheme.typography.labelMedium else MaterialTheme.typography.bodySmall,
                fontWeight = if (header) FontWeight.SemiBold else null,
                color = if (header) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).padding(end = 6.dp),
            )
        }
    }
}

@Composable
private fun FullRow(cells: List<String>, header: Boolean, background: Color) {
    Row(Modifier.heightIn(min = 36.dp).background(background), verticalAlignment = Alignment.CenterVertically) {
        for (cell in cells) {
            Text(
                cell,
                style = if (header) MaterialTheme.typography.labelLarge else MaterialTheme.typography.bodyMedium,
                fontWeight = if (header) FontWeight.SemiBold else null,
                modifier = Modifier.width(FULL_CELL_DP.dp).padding(horizontal = 6.dp, vertical = 8.dp),
            )
        }
    }
}
