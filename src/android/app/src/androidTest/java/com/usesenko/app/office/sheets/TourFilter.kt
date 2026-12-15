package com.usesenko.app.office.sheets

import androidx.test.platform.app.InstrumentationRegistry

/**
 * R5 wave 3: narrows a screenshot tour for a locale pass. `-e sheetsModes light` keeps the light shots only,
 * `-e sheetsWindows phone,wide` keeps those windows, and `-e sheetsChartPages 0` skips r5e's chart pages. With no
 * argument a tour takes every mode, window and page, as before.
 */
internal object TourFilter {
    private fun list(name: String): List<String>? =
        InstrumentationRegistry.getArguments().getString(name)?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() }

    /** The theme passes to take: false is light, true is dark. */
    fun modes(): List<Boolean> = listOf(false, true).filter { dark -> list("sheetsModes")?.contains(if (dark) "dark" else "light") ?: true }

    /** Whether the tour takes the window named [name] ("phone", "wide", "tablet", ...). */
    fun window(name: String): Boolean = list("sheetsWindows")?.contains(name) ?: true

    /** How many of r5e's chart pages to shoot after the first view. */
    val chartPages: Int get() = list("sheetsChartPages")?.firstOrNull()?.toIntOrNull() ?: Int.MAX_VALUE
}
