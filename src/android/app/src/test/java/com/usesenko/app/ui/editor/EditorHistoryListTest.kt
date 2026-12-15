package com.usesenko.app.ui.editor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The shared History rows (Photos and Videos): row 0 is the base, k the state after past[k-1], redo (next first) after current. iOS twin: EditorHistoryListTests. */
class EditorHistoryListTest {
    @Test fun rowsPutBaseFirstAndRedoAfterCurrent() {
        val rows = EditorHistoryRow.rows(past = listOf("A", "B"), redo = listOf("C", "D"), base = "Opened", label = { it })
        assertEquals(listOf(0, 1, 2, 3, 4), rows.map { it.index })
        assertEquals(listOf(EditorHistoryState.PAST, EditorHistoryState.PAST, EditorHistoryState.CURRENT, EditorHistoryState.REDO, EditorHistoryState.REDO), rows.map { it.state })
        assertEquals(listOf("Opened", "A", "B", "C", "D"), rows.map { it.label })
        assertEquals(listOf(true, false, false, false, false), rows.map { it.isBase })
        assertEquals(listOf(false, false, false, false, false), rows.map { it.senko })
    }

    @Test fun emptyHistoryIsOnlyTheCurrentBase() {
        val rows = EditorHistoryRow.rows(past = emptyList(), redo = emptyList(), base = "Opened", label = { it })
        assertEquals(1, rows.size)
        assertEquals(EditorHistoryState.CURRENT, rows[0].state)
        assertTrue(rows[0].isBase)
        assertEquals("Opened", rows[0].label)
    }

    @Test fun redoOnlyKeepsTheBaseCurrent() {
        val rows = EditorHistoryRow.rows(past = emptyList(), redo = listOf("C"), base = "Opened", label = { it })
        assertEquals(listOf(EditorHistoryState.CURRENT, EditorHistoryState.REDO), rows.map { it.state })
        assertEquals(listOf(0, 1), rows.map { it.index })
    }

    @Test fun labelMapAndSenkoFlagApplyToStepsNotTheBase() {
        val rows = EditorHistoryRow.rows(past = listOf("Senko Edit", "Trim"), redo = emptyList(), base = "Opened",
            label = { it.uppercase() }, senko = { it == "Senko Edit" })
        assertEquals(listOf("Opened", "SENKO EDIT", "TRIM"), rows.map { it.label })
        assertEquals(listOf(false, true, false), rows.map { it.senko })
    }
}
