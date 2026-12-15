package com.usesenko.app.ui.components

import com.usesenko.app.ui.components.ModelPickerSelection.EntryState
import org.junit.Assert.assertEquals
import org.junit.Test

class ModelPickerSelectionTest {
    @Test
    fun `a new chat on the default group lists only Recommended, and it is the selection`() {
        assertEquals(listOf("senko"), ModelPickerSelection.chatGroupIds(selectedGroupId = "senko", defaultGroupId = "senko"))
    }

    @Test
    fun `a chat on another group lists it after Recommended so its check stays visible`() {
        assertEquals(listOf("senko", "work"), ModelPickerSelection.chatGroupIds(selectedGroupId = "work", defaultGroupId = "senko"))
    }

    @Test
    fun `a chat bound to a model directly lists Recommended only`() {
        assertEquals(listOf("senko"), ModelPickerSelection.chatGroupIds(selectedGroupId = null, defaultGroupId = "senko"))
        assertEquals(emptyList<String>(), ModelPickerSelection.chatGroupIds(selectedGroupId = null, defaultGroupId = null))
    }

    @Test
    fun `a directly bound model is selected, a group's routed model is only in use`() {
        assertEquals(EntryState.SELECTED, ModelPickerSelection.entryState("m1", activeEntryId = "m1", selectedGroupId = null))
        assertEquals(EntryState.IN_USE, ModelPickerSelection.entryState("m1", activeEntryId = "m1", selectedGroupId = "senko"))
        assertEquals(EntryState.NONE, ModelPickerSelection.entryState("m2", activeEntryId = "m1", selectedGroupId = null))
        assertEquals(EntryState.NONE, ModelPickerSelection.entryState("m2", activeEntryId = null, selectedGroupId = "senko"))
    }
}
