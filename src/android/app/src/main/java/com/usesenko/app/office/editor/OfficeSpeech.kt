package com.usesenko.app.office.editor

import android.content.Context
import com.usesenko.app.R

/**
 * What TalkBack says for the page's objects and a table's cells (SPEC.md
 * "Accessibility" 1–2), in the app's language. iOS mirror: OfficeSpeech.
 */
class OfficeSpeech(private val context: Context) {
    /** "Table, 3 rows, 2 columns": a table's place in the page's text; rows and columns pluralize on their own. */
    fun table(rows: Int, columns: Int): String = context.getString(
        R.string.office_speech_table,
        context.resources.getQuantityString(R.plurals.office_speech_rows, rows, rows),
        context.resources.getQuantityString(R.plurals.office_speech_columns, columns, columns),
    )

    /** "Picture", or "Picture, <alt text>" when the picture has one. */
    fun picture(alt: String?): String =
        alt?.trim()?.takeIf { it.isNotEmpty() }?.let { context.getString(R.string.office_speech_picture_alt, it) }
            ?: context.getString(R.string.office_speech_picture)

    /** "Row 2, column 1"; [row] and [column] are 1-based. */
    fun cell(row: Int, column: Int): String = context.getString(R.string.office_table_cell, row, column)
}
