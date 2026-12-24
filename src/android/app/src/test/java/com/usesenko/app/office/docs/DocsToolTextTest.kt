package com.usesenko.app.office.docs

import com.usesenko.app.office.docs.editor.DocsEditorContext
import com.usesenko.app.office.docs.editor.DocsToolText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The text the tool forms show and take for a chart's data and a diagram's items. iOS: DocsEditorToolsTests. */
class DocsToolTextTest {
    @Test
    fun chartDataIsShownAsLines() {
        val chart = DocsEditorContext.Chart(categories = listOf("Q1", "Q2"),
            series = listOf(DocsEditorContext.Series("North", listOf(1.0, 2.5)), DocsEditorContext.Series("South", listOf(null, 4.0))))
        assertEquals("Q1, Q2\nNorth, 1, 2.5\nSouth, , 4", DocsToolText.chartData(chart))
    }

    @Test
    fun diagramItemsGoThroughTheirText() {
        val items = DocsToolText.parseDiagramItems("- Plan\n-- Scope\n  Budget\nBuild\n\n")!!
        assertEquals(listOf("Plan", "Scope", "Budget", "Build"), items.map { it.text })
        assertEquals("the first item is a top one; a level is at most one deeper", listOf(0, 1, 1, 0), items.map { it.level })
        assertEquals("Plan\n- Scope", DocsToolText.diagramItems(listOf(DocsEditorContext.DiagramItem("Plan", 0), DocsEditorContext.DiagramItem("Scope", 1))))
        assertNull(DocsToolText.parseDiagramItems(" \n"))
    }

    @Test
    fun listEntriesAreTrimmedLines() {
        assertEquals(listOf("Small", "Large"), DocsToolText.lines(" Small \n\nLarge"))
    }
}
