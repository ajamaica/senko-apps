package com.usesenko.app.ui.chat.blocks.table

/** Display logic of the table card, kept free of Compose so it is JVM-testable (iOS: TableCardModel). */
object TableCardModel {
    const val INLINE_ROWS = 5
    const val INLINE_COLUMNS = 4
    const val TITLE_DP = 32
    const val ROW_DP = 28

    fun inlineRows(block: TableBlock): Int = minOf(block.rows.size, INLINE_ROWS)
    fun inlineColumns(block: TableBlock): Int = minOf(block.columns.size, INLINE_COLUMNS)

    /** Rows or columns are hidden inline, so the card shows a "see all" line. */
    fun hasMore(block: TableBlock): Boolean = block.rows.size > INLINE_ROWS || block.columns.size > INLINE_COLUMNS

    /** Title row + header + inline rows + optional "see all" line + 8 bottom padding. */
    fun cardHeightDp(block: TableBlock): Int =
        TITLE_DP + ROW_DP * (1 + inlineRows(block)) + (if (hasMore(block)) ROW_DP else 0) + 8
}
