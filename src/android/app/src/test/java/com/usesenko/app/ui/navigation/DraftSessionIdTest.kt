package com.usesenko.app.ui.navigation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Unsaved chats carry a marked id until their first message gives them a real one. */
class DraftSessionIdTest {

    @Test
    fun `a generated draft id is recognised as a draft`() {
        assertTrue(isDraftSessionId(newDraftSessionId()))
    }

    @Test
    fun `saved ids and missing ids are not drafts`() {
        assertFalse(isDraftSessionId("1a6577c8-9ee6-4183-9cb7-8cd0995eb8d8"))
        assertFalse(isDraftSessionId(null))
        assertFalse(isDraftSessionId(""))
    }

    @Test
    fun `every draft id is new`() {
        val ids = List(50) { newDraftSessionId() }
        assertEquals(50, ids.toSet().size)
    }

    @Test
    fun `without its marker a draft id no longer counts as a draft`() {
        assertFalse(isDraftSessionId(newDraftSessionId().removePrefix("__new__")))
    }

    @Test
    fun `the marker counts only at the start`() {
        assertFalse(isDraftSessionId("abc__new__def"))
    }
}
