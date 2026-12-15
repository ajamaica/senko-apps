package com.usesenko.app.ui.sandbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PreviewAppTest {
    @Test
    fun `a file's editor is chosen by its extension, in any case`() {
        assertEquals(PreviewApp.DOCS, PreviewApp.of("Report.docx"))
        assertEquals(PreviewApp.DOCS, PreviewApp.of("REPORT.DOCX"))
        for (name in listOf("Budget.xlsx", "macro.xlsm", "rows.csv", "rows.TSV", "old.xls")) assertEquals(name, PreviewApp.SHEETS, PreviewApp.of(name))
        for (name in listOf("Pitch.pptx", "theme.potx", "show.ppsx", "Deck.deckcraft")) assertEquals(name, PreviewApp.SLIDES, PreviewApp.of(name))
    }

    @Test
    fun `other files keep only their preview`() {
        for (name in listOf("notes.md", "photo.png", "paper.pdf", "old.doc", "old.ppt", "docx", ".docx", ".pptx", "README")) assertNull(name, PreviewApp.of(name))
    }
}
