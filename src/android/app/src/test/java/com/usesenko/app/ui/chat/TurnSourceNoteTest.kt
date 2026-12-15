package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Test

class TurnSourceNoteTest {
    @Test fun noNoteLeavesTextAlone() {
        assertEquals("hi", TurnSourceNote.persisted(null, "hi"))
        assertEquals("hi", TurnSourceNote.model(null, "hi"))
    }

    @Test fun noteGoesFirstAndIsStrippableOnReload() {
        val note = "<system-reminder>Wait finished.</system-reminder>"
        assertEquals("$note\n⏰ Wait finished: PR", TurnSourceNote.persisted(note, "⏰ Wait finished: PR"))
        assertEquals("$note\n\n⏰ Wait finished: PR", TurnSourceNote.model(note, "⏰ Wait finished: PR"))
    }
}
