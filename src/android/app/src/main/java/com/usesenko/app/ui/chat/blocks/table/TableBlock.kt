package com.usesenko.app.ui.chat.blocks.table

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.abs
import kotlin.math.floor

/** Parsed ```table block (model-authored, untrusted). Contract and limits: src/shared/blocks/table/README.md. */
data class TableBlock(
    val title: String?,
    val columns: List<String>,
    /** One cell per column in every row. */
    val rows: List<List<String>>,
    val highlight: Int?,
) {
    companion object {
        const val LANGUAGE = "table"
        const val MAX_BYTES = 16384
        const val MAX_COLUMNS = 8
        const val MAX_ROWS = 50
        const val MAX_TITLE = 80
        const val MAX_HEADER = 40
        const val MAX_CELL = 80

        fun parse(text: String): TableBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val rawColumns = o.opt("columns") as? JSONArray ?: return null
            val columns = (0 until minOf(rawColumns.length(), MAX_COLUMNS)).map {
                (rawColumns.opt(it) as? String)?.trimmedTruncated(MAX_HEADER) ?: ""
            }
            if (columns.all { it.isEmpty() }) return null
            val rawRows = o.opt("rows") as? JSONArray ?: return null
            // Order matters: drop non-arrays, build cells, drop all-empty rows, then cap.
            val rows = (0 until rawRows.length()).mapNotNull { i ->
                val r = rawRows.opt(i) as? JSONArray ?: return@mapNotNull null
                columns.indices.map { c -> cell(if (c < r.length()) r.opt(c) else null) }.takeIf { cells -> cells.any { it.isNotEmpty() } }
            }.take(MAX_ROWS)
            if (rows.isEmpty()) return null
            val h = (o.opt("highlight") as? Number)?.toDouble()
            val highlight = h?.takeIf { it == floor(it) && it >= 0 && it < rows.size }?.toInt()
            return TableBlock((o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE), columns, rows, highlight)
        }

        private fun cell(v: Any?): String = when (v) {
            is String -> v.trimmedTruncated(MAX_CELL) ?: ""
            is Number -> numberText(v.toDouble())
            else -> ""
        }

        /** Contract "Numbers": integer digits, or the shortest decimal rounded half-even to ≤ 4 fraction digits. */
        fun numberText(n: Double): String {
            if (!n.isFinite() || abs(n) >= 1e15) return ""
            if (n == floor(n)) return n.toLong().toString()
            val rounded = BigDecimal(n.toString()).setScale(4, RoundingMode.HALF_EVEN).stripTrailingZeros()
            return if (rounded.signum() == 0) "0" else rounded.toPlainString()
        }
    }
}
