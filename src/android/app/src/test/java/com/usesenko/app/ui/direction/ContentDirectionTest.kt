package com.usesenko.app.ui.direction

import androidx.compose.ui.unit.LayoutDirection
import org.junit.Assert.assertEquals
import org.junit.Test

class ContentDirectionTest {
    private val rtl = LayoutDirection.Rtl
    private val ltr = LayoutDirection.Ltr

    private val cases: List<Pair<String, LayoutDirection?>> = listOf(
        "مرحبا hello" to rtl,
        "hello مرحبا" to ltr,
        "123 — مرحبا" to rtl,
        "  42 " to null,
        "" to null,
        "שלום" to rtl,
        "ܫܠܡܐ" to rtl,
        "ދިވެހި" to rtl,
        "ﻻ" to rtl,
        "١٢٣ abc" to ltr,
        "😀 مرحبا" to rtl,
        "Привет" to ltr,
        "你好" to ltr,
        "؟ hello" to rtl,
        "־abc" to rtl,
        "‏hello" to rtl,
        "‎مرحبا" to ltr,
        "َabc" to ltr,
        "ְabc" to ltr,
        "؜abc" to rtl,
    )

    @Test
    fun matchesIosCaseTable() {
        for ((input, expected) in cases) {
            assertEquals("input: ${input.map { it.code.toString(16) }}", expected, contentDirection(input))
        }
    }
}
