package com.usesenko.app.ui.chat.blocks.checkout

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.receipt.ReceiptBlock
import com.usesenko.app.ui.chat.blocks.receipt.ReceiptItem
import com.usesenko.app.ui.chat.blocks.receipt.ReceiptMath
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import java.util.Locale

/** Parsed ```checkout block (model-authored, untrusted). Contract and limits: src/shared/blocks/checkout/README.md. */
data class CheckoutBlock(
    /** The shop's page, trimmed and otherwise as written. */
    val url: String,
    /** [url]'s authority without its port, lowercased: the only seller the card names. */
    val host: String,
    val title: String?,
    val currency: String?,
    /** Fraction digits of the currency (receipt contract "Arithmetic"). */
    val decimals: Int,
    val items: List<ReceiptItem>,
    /** The total the body states, in minor units; never computed from [items]. */
    val totalMinor: Long?,
    val note: String?,
) {
    companion object {
        const val LANGUAGE = "checkout"
        const val MAX_BYTES = 4096
        const val MAX_ITEMS = 10
        const val MAX_TITLE = 80
        const val MAX_NOTE = 120
        private const val SCHEME = "https://"
        private val OWN_HOSTS = listOf("senko.computer", "usesenko.com")

        fun parse(text: String): CheckoutBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val url = TrackBlock.safeUrl(o.opt("url") as? String) ?: return null
            val host = shopHost(url) ?: return null
            val currency = ReceiptBlock.currency(o)
            val decimals = ReceiptBlock.decimals(currency)
            return CheckoutBlock(
                url = url,
                host = host,
                title = (o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE),
                currency = currency,
                decimals = decimals,
                items = (o.opt("items") as? JSONArray)?.let { ReceiptBlock.items(it, decimals, MAX_ITEMS) }.orEmpty(),
                totalMinor = ReceiptBlock.number(o.opt("total"))?.takeIf { it >= 0 && it < 1e9 }?.let { ReceiptMath.scaled(it, decimals) },
                note = (o.opt("note") as? String)?.trimmedTruncated(MAX_NOTE),
            )
        }

        /** The host of a page a checkout may open, lowercased: a safe https address that isn't Senko's own. Null for any other. */
        fun shopHost(address: String): String? {
            val url = TrackBlock.safeUrl(address)?.takeIf { it.startsWith(SCHEME, ignoreCase = true) } ?: return null
            // safeUrl allows no user info and only plain ASCII labels, so the authority is the host and an optional port.
            return url.substring(SCHEME.length).takeWhile { it !in "/?#:" }.lowercase(Locale.ROOT).takeUnless(::isOwnHost)
        }

        /** Senko's own sites are never a shop. [host] is lowercase. */
        private fun isOwnHost(host: String): Boolean = OWN_HOSTS.any { host == it || host.endsWith(".$it") }
    }
}
