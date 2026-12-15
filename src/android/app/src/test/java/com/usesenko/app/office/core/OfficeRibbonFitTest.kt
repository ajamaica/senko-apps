package com.usesenko.app.office.core

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The ribbon's overflow (plan ruling 7; SPEC "Wide layout, ribbon, shortcuts and pointer" 5),
 * pinned by ribbon/cases.json. iOS mirror: OfficeRibbonFitTests.swift.
 */
class OfficeRibbonFitTest {
    @Suppress("UNCHECKED_CAST")
    @Test fun fitCases() {
        val cases = OfficeFixtures.json("ribbon/cases.json") as List<Map<String, Any?>>
        assertEquals(9, cases.size)
        for (c in cases) {
            val e = c["expected"] as Map<String, Any?>
            val groups = (c["groups"] as List<List<Number>>).map { group -> group.map { it.toDouble() } }
            val fit = OfficeRibbonFit.fit(groups, (c["available"] as Number).toDouble())
            assertEquals(c["name"] as String, OfficeRibbonFit.Fit(e["groups"] as Int, e["items"] as Int, e["more"] as Boolean), fit)
        }
    }
}
