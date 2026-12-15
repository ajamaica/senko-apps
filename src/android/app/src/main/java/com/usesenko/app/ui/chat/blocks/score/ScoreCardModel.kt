package com.usesenko.app.ui.chat.blocks.score

/** Display logic of the score card, kept free of Compose so it is JVM-testable (iOS: ScoreCardModel). */
object ScoreCardModel {
    const val HEADER_DP = 28
    const val TEAM_DP = 32
    const val INFO_DP = 20

    /** The info line shows `start` for a scheduled game, else `venue`; null when there is nothing to show. */
    fun showsStart(block: ScoreBlock): Boolean = block.status == ScoreStatus.SCHEDULED && block.start != null

    fun hasInfo(block: ScoreBlock): Boolean = showsStart(block) || block.venue != null

    /** 12 vertical padding + header + two team rows + optional info line + 16 error line; the card adds its 28 footer. */
    fun bodyHeightDp(block: ScoreBlock): Int = 12 + HEADER_DP + 2 * TEAM_DP + (if (hasInfo(block)) INFO_DP else 0) + 16

    /** Period table cell: the score, or `-` when it is missing. */
    fun cell(score: Int?): String = score?.toString() ?: "-"
}
