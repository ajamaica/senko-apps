package com.usesenko.app.ui.chat.blocks.stock

/** Display logic of the stock card, kept free of Compose so it is JVM-testable (iOS: StockCardModel). */
object StockCardModel {
    const val HEADER_DP = 36
    const val PRICE_DP = 34
    const val CHANGE_DP = 20
    const val CHART_DP = 48

    fun hasChart(block: StockBlock): Boolean = block.points.size >= 2

    /** 12 vertical padding + header + price + change + optional chart + 16 error line; the card adds its 28 footer. */
    fun bodyHeightDp(block: StockBlock): Int = 12 + HEADER_DP + PRICE_DP + CHANGE_DP + (if (hasChart(block)) CHART_DP else 0) + 16

    /** Point values scaled to 0..1 between the lowest and highest value (all 0.5 when they are equal). */
    fun normalized(block: StockBlock): List<Double> {
        val values = block.points.map { it.value }
        val lo = values.minOrNull() ?: return emptyList()
        val hi = values.max()
        return if (hi == lo) values.map { 0.5 } else values.map { (it - lo) / (hi - lo) }
    }
}
