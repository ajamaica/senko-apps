package com.usesenko.app.ui.chat.blocks.stock

import com.usesenko.app.ui.theme.ChatColors
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ShowChart
import androidx.compose.material.icons.automirrored.filled.TrendingUp
import androidx.compose.material.icons.filled.CurrencyBitcoin
import androidx.compose.material.icons.filled.CurrencyExchange
import androidx.compose.material.icons.filled.OpenInBrowser
import androidx.compose.material.icons.filled.PieChart
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.chat.blocks.RichCardActions
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import com.usesenko.app.ui.chat.blocks.track.TrackCardModel
import kotlinx.coroutines.launch
import java.text.NumberFormat
import java.util.Currency
import com.usesenko.app.ui.theme.SenkoIconSize

object StockBlockRenderer : RichBlockRenderer {
    override val language = StockBlock.LANGUAGE
    override val maxBytes = StockBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = StockCard(body)
}

/** ```stock card: price, change, sparkline, Refresh (sendPrompt); full screen with stats and the source link. */
@Composable
fun StockCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { StockBlock.parse(body) } ?: return false
    val actions = rememberRichCardActions(StockBlockRenderer.language)
    val scope = rememberCoroutineScope()
    var fullScreen by remember { mutableStateOf(false) }
    val tint = block.direction.tint()

    RichCard(
        openLabel = stringResource(R.string.chat_stock_open),
        bodyHeight = StockCardModel.bodyHeightDp(block).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
        footer = {
            Text(stringResource(R.string.chat_track_as_of, TrackCardModel.instantText(block.checkedAt)),
                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            RefreshAction(actions) { scope.launch { actions.send(block.refreshPrompt) } }
        },
    ) {
        Surface(color = ChatColors.secondaryBg, modifier = Modifier.matchParentSize()) {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
                Header(block, Modifier.height(StockCardModel.HEADER_DP.dp))
                Text(priceText(block), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, maxLines = 1,
                    modifier = Modifier.height(StockCardModel.PRICE_DP.dp))
                ChangeLine(block, tint, Modifier.height(StockCardModel.CHANGE_DP.dp))
                if (StockCardModel.hasChart(block)) {
                    Box(Modifier.fillMaxWidth().height(StockCardModel.CHART_DP.dp).padding(vertical = 4.dp)) {
                        Sparkline(block, tint, Modifier.fillMaxWidth().height(40.dp))
                        block.range?.let {
                            Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.align(Alignment.TopEnd))
                        }
                    }
                }
                Box(Modifier.height(16.dp)) { CardErrorLine(actions.lastError) }
            }
        }
    }
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Header(block, Modifier.weight(1f))
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_stock_close))
            }
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
                Text(priceText(block), style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
                ChangeLine(block, tint)
                Text(stringResource(R.string.chat_track_as_of, TrackCardModel.instantText(block.checkedAt)),
                    style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                CardErrorLine(actions.lastError)
                if (StockCardModel.hasChart(block)) {
                    block.range?.let { Text(it, style = MaterialTheme.typography.labelMedium, modifier = Modifier.padding(top = 12.dp)) }
                    Sparkline(block, tint, Modifier.fillMaxWidth().height(160.dp).padding(vertical = 8.dp), stroke = 3.dp)
                }
                val rows = listOfNotNull(block.exchange?.let { stringResource(R.string.chat_stock_exchange) to it }) + block.stats
                for ((label, value) in rows) {
                    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                        Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
                        Text(value, style = MaterialTheme.typography.bodyMedium)
                    }
                    HorizontalDivider()
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s16), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoActionButton(stringResource(R.string.chat_track_refresh), Icons.Default.Refresh,
                    { scope.launch { if (actions.send(block.refreshPrompt)) fullScreen = false } },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !actions.busy)
                block.sourceUrl?.let { url ->
                    SenkoActionButton(stringResource(R.string.chat_stock_source), Icons.Default.OpenInBrowser,
                        { fullScreen = false; scope.launch { actions.open(url) } },
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, singleLine = true)
                }
            }
        }
    }
    return true
}

private fun formatter(block: StockBlock, currency: Boolean): NumberFormat {
    val code = if (currency) block.currency?.let { runCatching { Currency.getInstance(it) }.getOrNull() } else null
    return (if (code != null) NumberFormat.getCurrencyInstance() else NumberFormat.getNumberInstance()).apply {
        code?.let { this.currency = it }
        minimumFractionDigits = block.decimals
        maximumFractionDigits = block.decimals
    }
}

private fun priceText(block: StockBlock): String {
    val text = formatter(block, currency = true).format(block.price)
    return if (block.currency != null && runCatching { Currency.getInstance(block.currency) }.isFailure) "$text ${block.currency}" else text
}

/** `▲ +1.84 (+0.80%)` with whichever values exist. */
private fun changeText(block: StockBlock): String {
    val arrow = when (block.direction) { StockDirection.UP -> "▲"; StockDirection.DOWN -> "▼"; StockDirection.FLAT -> "■" }
    val number = formatter(block, currency = false)
    val change = block.change?.let { (if (it > 0) "+" else "") + number.format(it) }
    val percent = block.changePercent?.let {
        val f = NumberFormat.getNumberInstance().apply { minimumFractionDigits = 2; maximumFractionDigits = 2 }
        (if (it > 0) "+" else "") + f.format(it) + "%"
    }
    val body = when {
        change != null && percent != null -> "$change ($percent)"
        else -> change ?: percent ?: ""
    }
    return "$arrow $body".trim()
}

@Composable
private fun ChangeLine(block: StockBlock, tint: Color, modifier: Modifier = Modifier) {
    Text(changeText(block), style = MaterialTheme.typography.labelLarge, color = tint, maxLines = 1, modifier = modifier)
}

@Composable
private fun Sparkline(block: StockBlock, tint: Color, modifier: Modifier, stroke: Dp = 2.dp) {
    val values = remember(block) { StockCardModel.normalized(block) }
    Canvas(modifier) {
        if (values.size < 2) return@Canvas
        val path = Path()
        values.forEachIndexed { i, v ->
            val p = Offset(size.width * i / (values.size - 1), size.height * (1 - v.toFloat()))
            if (i == 0) path.moveTo(p.x, p.y) else path.lineTo(p.x, p.y)
        }
        drawPath(path, tint, style = Stroke(width = stroke.toPx(), cap = StrokeCap.Round))
    }
}

/** The footer's own click target, so a tap on it refreshes instead of opening the card. */
@Composable
private fun RefreshAction(actions: RichCardActions, onClick: () -> Unit) {
    val label = stringResource(R.string.chat_track_refresh)
    Row(
        Modifier.height(28.dp).clickable(enabled = !actions.busy, onClickLabel = label, onClick = onClick).padding(horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (actions.busy) {
            SenkoSpinner(size = SenkoControl.Spinner.small)
        } else {
            Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
            Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(start = 4.dp))
        }
    }
}

@Composable
private fun Header(block: StockBlock, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Icon(block.kind.icon(), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            Text(block.symbol, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, maxLines = 1)
            block.name?.let {
                Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        block.market?.let { market ->
            Text(market.label(), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                modifier = Modifier.clip(RoundedCornerShape(50)).background(MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.12f))
                    .padding(horizontal = 8.dp, vertical = 3.dp))
        }
    }
}

@Composable
private fun StockDirection.tint(): Color = when (this) {
    StockDirection.UP -> LocalSenkoPalette.current.success
    StockDirection.DOWN -> MaterialTheme.colorScheme.error
    StockDirection.FLAT -> MaterialTheme.colorScheme.onSurfaceVariant
}

private fun StockKind.icon(): ImageVector = when (this) {
    StockKind.STOCK -> Icons.AutoMirrored.Filled.ShowChart
    StockKind.CRYPTO -> Icons.Default.CurrencyBitcoin
    StockKind.INDEX -> Icons.AutoMirrored.Filled.TrendingUp
    StockKind.FUND -> Icons.Default.PieChart
    StockKind.FX -> Icons.Default.CurrencyExchange
}

@Composable
private fun StockMarket.label(): String = stringResource(
    when (this) {
        StockMarket.OPEN -> R.string.chat_stock_market_open
        StockMarket.CLOSED -> R.string.chat_stock_market_closed
        StockMarket.PRE -> R.string.chat_stock_market_pre
        StockMarket.POST -> R.string.chat_stock_market_post
    },
)
