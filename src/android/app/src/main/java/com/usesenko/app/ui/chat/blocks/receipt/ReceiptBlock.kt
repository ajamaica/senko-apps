package com.usesenko.app.ui.chat.blocks.receipt

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.abs
import kotlin.math.floor

/** One kept item; amounts in minor units, quantity in thousandths. */
data class ReceiptItem(val name: String, val qtyMilli: Long, val priceMinor: Long) {
    val line: Long get() = ReceiptMath.div(qtyMilli * priceMinor, 1000)
}

/** Parsed ```receipt block (model-authored, untrusted). Contract and limits: src/shared/blocks/receipt/README.md. */
data class ReceiptBlock(
    val title: String?,
    val currency: String?,
    val items: List<ReceiptItem>,
    /** Tax percent in hundredths; null = no tax row. */
    val taxHundredths: Long?,
    val taxIncluded: Boolean,
    /** Initial tip percent in hundredths. */
    val tipHundredths: Long,
    /** Initial number of people. */
    val split: Int,
) {
    /** Fraction digits of the currency (contract "Arithmetic"). */
    val decimals: Int get() = decimals(currency)

    companion object {
        const val LANGUAGE = "receipt"
        const val MAX_BYTES = 8192
        const val MAX_ITEMS = 30
        const val MAX_TITLE = 80
        const val MAX_NAME = 60
        const val MAX_SPLIT = 20
        private val ZERO_DECIMAL = setOf("JPY", "KRW", "CLP", "VND", "ISK", "UGX", "PYG", "XOF", "XAF")

        fun parse(text: String): ReceiptBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val raw = o.opt("items") as? JSONArray ?: return null
            val currency = currency(o)
            val items = items(raw, decimals(currency), MAX_ITEMS)
            if (items.isEmpty()) return null
            val split = number(o.opt("split"))?.takeIf { it == floor(it) && it in 1.0..MAX_SPLIT.toDouble() }?.toInt() ?: 1
            return ReceiptBlock(
                title = (o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE),
                currency = currency,
                items = items,
                taxHundredths = percent(o.opt("tax_percent")),
                taxIncluded = o.opt("tax_included") == true,
                tipHundredths = percent(o.opt("tip_percent")) ?: 0,
                split = split,
            )
        }

        // The currency, item and number rules below are shared with the checkout block.

        internal fun currency(o: JSONObject): String? =
            (o.opt("currency") as? String)?.takeIf { c -> c.length == 3 && c.all { it in 'A'..'Z' } }

        internal fun decimals(currency: String?): Int = if (currency in ZERO_DECIMAL) 0 else 2

        /** Order matters: drop non-objects, validate, then cap at [max]. */
        internal fun items(raw: JSONArray, decimals: Int, max: Int): List<ReceiptItem> =
            (0 until raw.length()).mapNotNull { (raw.opt(it) as? JSONObject)?.let { o -> item(o, decimals) } }.take(max)

        private fun item(o: JSONObject, decimals: Int): ReceiptItem? {
            val name = (o.opt("name") as? String)?.trimmedTruncated(MAX_NAME) ?: return null
            val price = number(o.opt("price"))?.takeIf { abs(it) < 1e7 } ?: return null
            val qty = if (o.has("qty")) number(o.opt("qty"))?.takeIf { it > 0 && it <= 1000 } ?: return null else 1.0
            return ReceiptItem(name, ReceiptMath.scaled(qty, 3), ReceiptMath.scaled(price, decimals))
        }

        /** A JSON number (never a boolean) as a finite double. */
        internal fun number(v: Any?): Double? = (v as? Number)?.toDouble()?.takeIf { it.isFinite() }

        private fun percent(v: Any?): Long? = number(v)?.takeIf { it in 0.0..100.0 }?.let { ReceiptMath.scaled(it, 2) }
    }
}

/** Totals for one tip and people choice (contract "Arithmetic"). */
data class ReceiptTotals(val subtotal: Long, val tax: Long, val tip: Long, val total: Long, val each: Long)

/** Integer arithmetic of the receipt contract, identical on iOS (ReceiptMath). */
object ReceiptMath {
    /** Shortest decimal form of [x] rounded half-even to [places] fraction digits, as a count of `10^-places`. */
    fun scaled(x: Double, places: Int): Long =
        BigDecimal(x.toString()).movePointRight(places).setScale(0, RoundingMode.HALF_EVEN).toLong()

    /** `a / b` rounded half-even; `b > 0`. */
    fun div(a: Long, b: Long): Long {
        var q = Math.floorDiv(a, b)
        val r = Math.floorMod(a, b)
        if (2 * r > b || (2 * r == b && q % 2 != 0L)) q += 1
        return q
    }

    fun totals(block: ReceiptBlock, tipHundredths: Long = block.tipHundredths, split: Int = block.split): ReceiptTotals {
        val subtotal = block.items.sumOf { it.line }
        val base = maxOf(subtotal, 0)
        val tax = block.taxHundredths?.let { t ->
            if (block.taxIncluded) div(base * t, 10_000 + t) else div(base * t, 10_000)
        } ?: 0
        val tip = div(base * tipHundredths, 10_000)
        val total = subtotal + (if (block.taxIncluded) 0 else tax) + tip
        return ReceiptTotals(subtotal, tax, tip, total, div(total, split.toLong()))
    }
}
