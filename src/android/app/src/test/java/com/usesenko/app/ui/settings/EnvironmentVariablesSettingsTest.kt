package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class EnvironmentVariablesSettingsTest {
    @Test
    fun rejectedAddDelegatesRawBytesAndLeavesDraftUnchanged() {
        val draft = EnvVarDraft(key = " raw_key \n", value = "a\né\tb", note = " note \n")
        var submitted: List<String>? = null
        var calls = 0
        val saved = draft.save(
            add = { key, value, note -> calls++; submitted = listOf(key, value, note); false },
            update = { _, _, _, _ -> error("Add must not update") },
        )
        assertFalse(saved)
        assertEquals(1, calls)
        assertEquals(listOf(" raw_key \n", "a\né\tb", " note \n"), submitted)
        assertEquals(EnvVarDraft(key = " raw_key \n", value = "a\né\tb", note = " note \n"), draft)
    }

    @Test
    fun renamedEditDelegatesStableIdAndEmptyValue() {
        val draft = EnvVarDraft(entryId = "stable", key = "OLD", value = "before", note = " note \n")
            .copy(key = " renamed \n", value = "")
        var submitted: List<String>? = null
        var calls = 0
        val saved = draft.save(
            add = { _, _, _ -> error("Edit must not add") },
            update = { id, key, value, note -> calls++; submitted = listOf(id, key, value, note); true },
        )
        assertTrue(saved)
        assertEquals(1, calls)
        assertEquals(listOf("stable", " renamed \n", "", " note \n"), submitted)
    }

    @Test
    fun fix13_theNameDropsWhiteSpaceAsItIsTypedAndTheValueSaysWhatWouldBeLost() {
        assertEquals("MADE_UP", envVarNameAsTyped("\n made_up \t"))
        assertEquals("TWOWORDS", envVarNameAsTyped("two words"))
        // A value is stored as printable ASCII and tabs: anything else would be dropped without a word.
        assertTrue(envVarValueIsStoredWhole("plain value\twith a tab ~!"))
        assertTrue(envVarValueIsStoredWhole(""))
        assertFalse(envVarValueIsStoredWhole("two\nlines"))
        assertFalse(envVarValueIsStoredWhole("caf\u00e9"))
        assertFalse(envVarValueIsStoredWhole("\u0007bell"))
    }
}
