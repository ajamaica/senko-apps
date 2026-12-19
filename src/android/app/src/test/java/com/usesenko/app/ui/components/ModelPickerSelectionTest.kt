package com.usesenko.app.ui.components

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.ui.components.ModelPickerSelection.EntryState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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

    @Test
    fun `single-model wrapper groups collapse to direct selection while custom groups stay groups`() {
        val managed = ModelGroup(id = "senko-managed-default", name = "Senko", memberEntryIds = mutableListOf("senko-managed/s1"))
        val choice = ModelGroup(id = "senko-choice-openai/gpt-5", name = "GPT-5", memberEntryIds = mutableListOf("openai/gpt-5"))
        val custom = ModelGroup(id = "coding", name = "Coding", memberEntryIds = mutableListOf("anthropic/c1", "openai/gpt-5"))
        val groups = listOf(managed, choice, custom)
        assertNull(ModelPickerSelection.effectiveGroupId(managed.id, groups))
        assertNull(ModelPickerSelection.effectiveGroupId(choice.id, groups))
        assertEquals("coding", ModelPickerSelection.effectiveGroupId(custom.id, groups))
    }

    @Test
    fun `selectable chat groups include user groups and exclude wrappers, media, and slots`() {
        val managed = ModelGroup(id = "senko-managed-default", name = "Senko", memberEntryIds = mutableListOf("senko-managed/s1"))
        val images = ModelGroup(id = "senko-managed-images", name = "Senko Images", memberEntryIds = mutableListOf("senko-managed/img"))
        val choice = ModelGroup(id = "senko-choice-openai/gpt-5", name = "GPT-5", memberEntryIds = mutableListOf("openai/gpt-5"))
        val voice = ModelGroup(id = "voice-in", name = "Voice Input", memberEntryIds = mutableListOf("sys/asr"))
        val coding = ModelGroup(id = "coding", name = "Coding", memberEntryIds = mutableListOf("anthropic/c1"))
        val selectable = listOf(managed, images, choice, voice, coding).filter {
            ModelPickerSelection.isSelectableChatGroup(it, setOf("voice-in"))
        }
        assertEquals(listOf("coding"), selectable.map { it.id })
    }

    @Test
    fun `defaultDisplayName matches chat title for groups and single-model defaults`() {
        val managed = ModelGroup(id = "senko-managed-default", name = "Senko", memberEntryIds = mutableListOf("senko-managed/s1"))
        val choice = ModelGroup(id = "senko-choice-anthropic/c1", name = "Old", memberEntryIds = mutableListOf("anthropic/c1"))
        val coding = ModelGroup(id = "coding", name = "Coding", memberEntryIds = mutableListOf("anthropic/c1"))
        val groups = listOf(managed, choice, coding)
        val names = mapOf("senko-managed/s1" to "Senko 1", "anthropic/c1" to "Claude Sonnet")
        assertEquals("Senko", ModelPickerSelection.defaultDisplayName(managed.id, groups) { names[it] })
        assertEquals("Claude Sonnet", ModelPickerSelection.defaultDisplayName(choice.id, groups) { names[it] })
        assertEquals("Coding", ModelPickerSelection.defaultDisplayName(coding.id, groups) { names[it] })
    }

    @Test
    fun `orderedInstances puts Senko first, on-device second, then enabled custom providers`() {
        val custom = ProviderInstance(id = "openai-1", label = "OpenAI", providerType = ProviderType.openAI, credentialType = ProviderCredential.apiKey)
        val local = ProviderInstance(id = "local-1", label = "On device", providerType = ProviderType.onDevice, credentialType = ProviderCredential.apiKey)
        val disabled = ProviderInstance(id = "off", label = "Off", providerType = ProviderType.anthropic, credentialType = ProviderCredential.apiKey, isEnabled = false)
        val senko = ProviderInstance(id = "senko-managed", label = "Senko", providerType = ProviderType.openAI, credentialType = ProviderCredential.apiKey)
        assertEquals(
            listOf("senko-managed", "local-1", "openai-1"),
            ModelPickerSelection.orderedInstances(listOf(custom, disabled, local, senko)).map { it.id },
        )
    }

    @Test
    fun `previewEntries keeps active entry visible and isChatCapable filters non-text models`() {
        val entries = (1..7).map { i ->
            ModelEntry(
                providerInstanceId = "openai-1",
                baseModel = LLMModel(id = "m-$i", displayName = "Model $i", provider = "openai", outputModalities = listOf("text")),
            )
        }
        val targetId = entries.last().id
        val preview = ModelPickerSelection.previewEntries(entries, activeEntryId = targetId)
        assertEquals(ModelPickerSelection.FOLDED_PREVIEW_LIMIT, preview.size)
        assertTrue(preview.any { it.id == targetId })

        val imageOnly = ModelEntry(
            providerInstanceId = "senko-managed",
            baseModel = LLMModel(id = "senko-img", displayName = "Senko Images", provider = "openai", outputModalities = listOf("image")),
        )
        assertTrue(ModelPickerSelection.isChatCapable(entries.first()))
        assertFalse(ModelPickerSelection.isChatCapable(imageOnly))
    }
}
