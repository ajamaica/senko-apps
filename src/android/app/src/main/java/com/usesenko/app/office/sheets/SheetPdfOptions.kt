package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetRange
import org.json.JSONObject
import java.util.Locale

/**
 * R5 wave 2: Export as PDF's and Print's choices, as `SS_SAVE_AS`'s PDF options JSON (senko_sheets.h, SS_SAVE_AS):
 * `{"format":"pdf","sheet"?,"sheets"?,"range"?,"fit"?,"orientation"?,"paper"?}`. The options apply to this export
 * only. No Android types (JVM tests). iOS mirror: SheetsPdfOptions.swift.
 */
data class SheetPdfOptions(
    val scope: Scope = Scope.WORKBOOK,
    val fit: Fit = Fit.PAGE,
    val orientation: Orientation = Orientation.PORTRAIT,
    val paper: Paper = Paper.LETTER,
) {
    enum class Scope { WORKBOOK, SHEET, SELECTION }
    enum class Fit(val id: String) { PAGE("page"), WIDTH("width") }
    enum class Orientation(val id: String) { PORTRAIT("portrait"), LANDSCAPE("landscape") }
    enum class Paper(val id: String) { LETTER("Letter"), A4("A4") }

    /** The JSON for the sheet at [sheet] (0-based) and, for [Scope.SELECTION], [selection]. */
    fun json(sheet: Int, selection: SheetRange?): String {
        val o = JSONObject().put("format", "pdf")
        when (scope) {
            Scope.WORKBOOK -> o.put("sheets", "all")
            Scope.SHEET -> o.put("sheet", sheet)
            Scope.SELECTION -> {
                o.put("sheet", sheet)
                selection?.let { o.put("range", SheetSelection.a1(it)) }
            }
        }
        return o.put("fit", fit.id).put("orientation", orientation.id).put("paper", paper.id).toString()
    }

    companion object {
        /** Letter where it is the custom (the US, Canada, Mexico, the Philippines and a few others), else A4. */
        fun defaultPaper(locale: Locale): Paper = if (locale.country.uppercase() in LETTER_COUNTRIES) Paper.LETTER else Paper.A4

        private val LETTER_COUNTRIES = setOf("US", "CA", "MX", "PH", "CL", "CO", "VE", "GT", "PR", "CR", "DO", "SV", "NI", "PA", "BZ")
    }
}
