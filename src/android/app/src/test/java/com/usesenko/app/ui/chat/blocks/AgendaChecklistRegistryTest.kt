package com.usesenko.app.ui.chat.blocks

import com.usesenko.app.ui.chat.blocks.agenda.AgendaBlock
import com.usesenko.app.ui.chat.blocks.agenda.AgendaBlockRenderer
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistBlock
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistBlockRenderer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Test

class AgendaChecklistRegistryTest {
    @Test fun agendaAndChecklistAreRegistered() {
        assertSame(AgendaBlockRenderer, RichBlockRegistry.renderer("Agenda"))
        assertSame(ChecklistBlockRenderer, RichBlockRegistry.renderer("CHECKLIST"))
        assertEquals(AgendaBlock.MAX_BYTES, AgendaBlockRenderer.maxBytes)
        assertEquals(ChecklistBlock.MAX_BYTES, ChecklistBlockRenderer.maxBytes)
        assertFalse(RichBlockRegistry.accepts(ChecklistBlockRenderer, "x".repeat(ChecklistBlock.MAX_BYTES + 1)))
    }
}
