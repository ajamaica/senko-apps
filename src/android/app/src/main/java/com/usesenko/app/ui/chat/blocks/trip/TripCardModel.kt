package com.usesenko.app.ui.chat.blocks.trip

import java.time.LocalDate

/** Display logic of the trip card, kept free of Compose so it is JVM-testable (iOS: TripCardModel). */
object TripCardModel {
    const val HEADER_DP = 44
    const val DAY_DP = 22
    const val ROW_DP = 26
    const val MAX_ROWS = 3

    /** The first day on or after [today], else the first day (contract "Shown day"). */
    fun shownDay(dates: List<LocalDate>, today: LocalDate): Int = dates.indexOfFirst { !it.isBefore(today) }.takeIf { it >= 0 } ?: 0

    /** Inline rows: as many as the longest day has items, at most 3 (so the height never depends on today). */
    fun rows(block: TripBlock): Int = minOf(MAX_ROWS, block.days.maxOf { it.items.size })

    /** 12 vertical padding + header + day line + rows; the card adds its 28 "See full itinerary" footer. */
    fun bodyHeightDp(block: TripBlock): Int = 12 + HEADER_DP + DAY_DP + ROW_DP * rows(block)
}
