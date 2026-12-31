package com.usesenko.app.ui.chat.blocks.receipt

import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.ui.graphics.Color
import com.usesenko.app.ui.components.senkoCard
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Receipt
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import java.math.BigDecimal
import java.text.NumberFormat
import java.util.Currency

object ReceiptBlockRenderer : RichBlockRenderer {
    override val language = ReceiptBlock.LANGUAGE
    override val maxBytes = ReceiptBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ReceiptCard(body)
}

/** ```receipt card: the card computes subtotal, tax, tip, total and each person's share. Returns false when invalid. */
@Composable
fun ReceiptCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { ReceiptBlock.parse(body) } ?: return false
    var tip by remember(body) { mutableLongStateOf(block.tipHundredths) }
    var people by remember(body) { mutableIntStateOf(block.split) }
    var fullScreen by remember { mutableStateOf(false) }
    val totals = ReceiptMath.totals(block, tip, people)
    val money = remember(block) { moneyFormatter(block.currency) }
    val heading = block.title ?: stringResource(R.string.chat_receipt_title)

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = 8.dp).heightIn(min = ReceiptCardModel.cardHeightDp(block).dp).senkoCard(),
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
            Row(Modifier.height(ReceiptCardModel.HEADER_DP.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Receipt, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(SenkoIconSize.control))
                Spacer(Modifier.width(6.dp))
                Text(heading, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            block.items.take(ReceiptCardModel.INLINE_ITEMS).forEach { ItemRow(it, money) }
            if (block.items.size > ReceiptCardModel.INLINE_ITEMS) {
                Text(
                    stringResource(R.string.chat_receipt_all_items, block.items.size),
                    style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.height(ReceiptCardModel.ITEM_DP.dp).clickable { fullScreen = true },
                )
            }
            HorizontalDivider(Modifier.padding(vertical = 4.dp))
            Summary(block, totals, tip, people, money, onTip = { tip = it }, onPeople = { people = it })
        }
    }
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(heading, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f))
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_receipt_close))
            }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
                block.items.forEach { ItemRow(it, money) }
                HorizontalDivider(Modifier.padding(vertical = 4.dp))
                Summary(block, totals, tip, people, money, onTip = { tip = it }, onPeople = { people = it })
            }
        }
    }
    return true
}

/** Locale number format with the fraction digits of [code], and its currency when the platform knows the code. */
internal fun moneyFormatter(code: String?): (Long) -> String {
    val decimals = ReceiptBlock.decimals(code)
    val currency = code?.let { runCatching { Currency.getInstance(it) }.getOrNull() }
    val format = (if (currency != null) NumberFormat.getCurrencyInstance() else NumberFormat.getNumberInstance()).apply {
        currency?.let { this.currency = it }
        minimumFractionDigits = decimals
        maximumFractionDigits = decimals
    }
    val suffix = if (currency == null && code != null) " $code" else ""
    return { minor -> format.format(BigDecimal.valueOf(minor, decimals)) + suffix }
}

@Composable
internal fun ItemRow(item: ReceiptItem, money: (Long) -> String) {
    // At least, not exactly: a large text size needs a taller row.
    Row(Modifier.fillMaxWidth().heightIn(min = ReceiptCardModel.ITEM_DP.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(item.name, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f))
        ReceiptCardModel.qtyText(item.qtyMilli)?.let {
            Text("× $it", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                modifier = Modifier.padding(horizontal = 6.dp))
        }
        Text(money(item.line), style = MaterialTheme.typography.bodySmall, maxLines = 1, modifier = Modifier.padding(start = 6.dp))
    }
}

@Composable
private fun Summary(
    block: ReceiptBlock, totals: ReceiptTotals, tip: Long, people: Int, money: (Long) -> String,
    onTip: (Long) -> Unit, onPeople: (Int) -> Unit,
) {
    SumRow(stringResource(R.string.chat_receipt_subtotal), money(totals.subtotal))
    block.taxHundredths?.let { t ->
        val label = ReceiptCardModel.percentText(t)
        SumRow(stringResource(if (block.taxIncluded) R.string.chat_receipt_tax_included else R.string.chat_receipt_tax, label), money(totals.tax))
    }
    Row(Modifier.fillMaxWidth().heightIn(min = ReceiptCardModel.CONTROL_DP.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.chat_receipt_tip), style = MaterialTheme.typography.bodySmall)
        Row(Modifier.weight(1f).padding(horizontal = 6.dp).horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for (choice in ReceiptCardModel.tipChoices(block)) {
                SenkoChip(ReceiptCardModel.percentText(choice), null, selected = choice == tip,
                    onClick = { onTip(choice) }, value = true)
            }
        }
        Text(money(totals.tip), style = MaterialTheme.typography.bodySmall, maxLines = 1)
    }
    Row(Modifier.fillMaxWidth().height(ReceiptCardModel.TOTAL_DP.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.chat_receipt_total), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold,
            modifier = Modifier.weight(1f))
        Text(money(totals.total), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, maxLines = 1)
    }
    Row(Modifier.fillMaxWidth().heightIn(min = ReceiptCardModel.CONTROL_DP.dp), verticalAlignment = Alignment.CenterVertically) {
        SenkoIconButton(Icons.Default.Remove, stringResource(R.string.chat_receipt_fewer), onClick = { onPeople(people - 1) }, selected = null, enabled = people > 1)
        Text(stringResource(R.string.chat_receipt_people, people), style = MaterialTheme.typography.bodySmall)
        SenkoIconButton(Icons.Default.Add, stringResource(R.string.chat_receipt_more), onClick = { onPeople(people + 1) }, selected = null, enabled = people < ReceiptBlock.MAX_SPLIT)
        Spacer(Modifier.weight(1f))
        if (people > 1) {
            Text(stringResource(R.string.chat_receipt_each, money(totals.each)), style = MaterialTheme.typography.bodySmall,
                fontWeight = FontWeight.SemiBold, maxLines = 1)
        }
    }
}

@Composable
private fun SumRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth().height(ReceiptCardModel.SUM_DP.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(value, style = MaterialTheme.typography.bodySmall, maxLines = 1)
    }
}
