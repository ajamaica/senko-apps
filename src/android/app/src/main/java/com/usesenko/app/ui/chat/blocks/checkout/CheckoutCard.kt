package com.usesenko.app.ui.chat.blocks.checkout

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.ShoppingBag
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.receipt.ItemRow
import com.usesenko.app.ui.chat.blocks.receipt.ReceiptCardModel
import com.usesenko.app.ui.chat.blocks.receipt.moneyFormatter
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.launch

object CheckoutBlockRenderer : RichBlockRenderer {
    override val language = CheckoutBlock.LANGUAGE
    override val maxBytes = CheckoutBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = CheckoutCard(body)
}

private const val INLINE_ITEMS = 3

/** ```checkout card: what is in the shop's cart, and the button that opens the shop's page to pay. Returns false when invalid. */
@Composable
fun CheckoutCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { CheckoutBlock.parse(body) } ?: return false
    val actions = rememberRichCardActions(CheckoutBlock.LANGUAGE)
    val scope = rememberCoroutineScope()
    val money = remember(block) { moneyFormatter(block.currency) }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = SenkoSpace.s8).senkoCard(),
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.padding(horizontal = SenkoSpace.s12, vertical = SenkoSpace.s6)) {
            Row(Modifier.heightIn(min = ReceiptCardModel.HEADER_DP.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.ShoppingBag, contentDescription = null, tint = muted, modifier = Modifier.size(SenkoIconSize.control))
                Spacer(Modifier.width(SenkoSpace.s6))
                Text(block.title ?: stringResource(R.string.chat_checkout_title), style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            // Cut at the start: the end of a host names its owner, so a long one can't pass for another shop.
            // Left to right in every language: right to left, "1-shop.com" would read "shop.com-1".
            Text(block.host, style = MaterialTheme.typography.bodySmall.leftToRight(), color = muted, maxLines = 1, overflow = TextOverflow.StartEllipsis,
                modifier = Modifier.padding(bottom = SenkoSpace.s4))
            block.items.take(INLINE_ITEMS).forEach { ItemRow(it, money) }
            val more = block.items.size - INLINE_ITEMS
            if (more > 0) {
                Text(pluralStringResource(R.plurals.chat_checkout_more, more, more), style = MaterialTheme.typography.labelMedium, color = muted)
            }
            block.note?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = muted, modifier = Modifier.padding(top = SenkoSpace.s4))
            }
            HorizontalDivider(Modifier.padding(vertical = SenkoSpace.s4))
            TotalRow(block.totalMinor?.let(money))
            Text(stringResource(R.string.chat_checkout_direct), style = MaterialTheme.typography.bodySmall, color = muted,
                modifier = Modifier.padding(bottom = SenkoSpace.s4))
            SenkoActionButton(
                stringResource(R.string.chat_checkout_pay), Icons.Default.CreditCard,
                { scope.launch { actions.openInBrowser(block.url) } },
                size = SenkoActionSize.Compact, enabled = !actions.busy, fillWidth = true, modifier = Modifier.fillMaxWidth(),
            )
            CardErrorLine(actions.lastError)
        }
    }
    return true
}

/** The stated [total], or that the shop's page shows it. */
@Composable
private fun TotalRow(total: String?) {
    Row(Modifier.fillMaxWidth().heightIn(min = ReceiptCardModel.TOTAL_DP.dp), verticalAlignment = Alignment.CenterVertically) {
        if (total == null) {
            Text(stringResource(R.string.chat_checkout_total_pending), style = MaterialTheme.typography.bodySmall)
        } else {
            Text(stringResource(R.string.chat_receipt_total), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold,
                modifier = Modifier.weight(1f))
            Text(total, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, maxLines = 1)
        }
    }
}
