package com.usesenko.app.ui.chat.blocks.receipt

import java.math.BigDecimal

/** Display logic of the receipt card, kept free of Compose so it is JVM-testable (iOS: ReceiptCardModel). */
object ReceiptCardModel {
    const val INLINE_ITEMS = 5
    const val HEADER_DP = 32
    const val ITEM_DP = 22
    const val SUM_DP = 20
    const val CONTROL_DP = 36
    const val TOTAL_DP = 28
    private val STANDARD_TIPS = listOf(0L, 1000L, 1500L, 1800L, 2000L)

    /** Tip choices in hundredths: 0, 10, 15, 18, 20 % plus the block's initial tip when it is not one of them. */
    fun tipChoices(block: ReceiptBlock): List<Long> = (STANDARD_TIPS + block.tipHundredths).distinct().sorted()

    /** Header, item rows, optional "All items", divider, subtotal, optional tax, tip row, total, people row, padding. */
    fun cardHeightDp(block: ReceiptBlock): Int =
        12 + HEADER_DP + ITEM_DP * minOf(block.items.size, INLINE_ITEMS) +
            (if (block.items.size > INLINE_ITEMS) ITEM_DP else 0) + 8 + SUM_DP +
            (if (block.taxHundredths != null) SUM_DP else 0) + CONTROL_DP + TOTAL_DP + CONTROL_DP

    /** Percent in hundredths as text with up to two decimals, no trailing zeros, plus `%` (`16%`, `8.25%`). */
    fun percentText(hundredths: Long): String =
        BigDecimal.valueOf(hundredths, 2).stripTrailingZeros().toPlainString() + "%"

    /** Quantity in thousandths, shown after `×` when it is not 1 (`2`, `1.25`). */
    fun qtyText(qtyMilli: Long): String? =
        if (qtyMilli == 1000L) null else BigDecimal.valueOf(qtyMilli, 3).stripTrailingZeros().toPlainString()
}
