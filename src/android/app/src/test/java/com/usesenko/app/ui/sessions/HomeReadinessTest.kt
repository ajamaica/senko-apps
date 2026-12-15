package com.usesenko.app.ui.sessions

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class HomeReadinessTest {
    private val managed = ProviderInstance("senko-managed", "Senko", ProviderType.openAI, ProviderCredential.apiKey, createdAt = 1L)
    private val custom = ProviderInstance("custom", "Custom", ProviderType.openAI, ProviderCredential.apiKey, createdAt = 2L)
    private val managedChat = ModelEntry("senko-managed", LLMModel("senko-default", "Senko", "openai"), uuid = "managed-chat")
    private val customChat = ModelEntry("custom", LLMModel("custom-model", "Custom", "openai"), uuid = "custom-chat")

    private fun config(
        instances: List<ProviderInstance> = listOf(managed),
        entries: List<ModelEntry> = listOf(managedChat),
        agentLoop: Boolean = true,
    ) = ProviderConfig(
        instances = instances.toMutableList(),
        modelEntries = entries.toMutableList(),
        modelGroups = mutableListOf(ModelGroup(id = "default", name = "Senko", memberEntryIds = mutableListOf("managed-chat"))),
        defaultPrimaryGroupId = "default",
        agentLoopModelEntryIds = if (agentLoop) mutableListOf("managed-chat") else mutableListOf(),
    )

    @Test fun installedModelsWithoutCredentialAreNotReady() {
        // A guest session dropped on a backend change leaves the managed models installed.
        assertFalse(homeCanStart(config(), lastUsedEntryId = null) { false })
    }

    @Test fun credentialedDefaultGroupIsReady() {
        assertTrue(homeCanStart(config(), lastUsedEntryId = null) { true })
    }

    @Test fun credentialOnProviderWithoutModelsDoesNotCount() {
        // The new chat still binds the uncredentialed managed model, so its first send would fail.
        val mixed = config(instances = listOf(managed, custom))
        assertFalse(homeCanStart(mixed, lastUsedEntryId = null) { it.id == "custom" })
    }

    @Test fun fallbackModelOnCredentialedProviderIsReady() {
        // The default group has no usable member, so the chat falls back to the last-used custom model.
        val mixed = config(instances = listOf(managed, custom), entries = listOf(managedChat, customChat))
        assertTrue(homeCanStart(mixed, lastUsedEntryId = "custom-chat") { it.id == "custom" })
    }

    @Test fun disabledProviderIsNotReady() {
        val disabled = config(instances = listOf(managed.copy(isEnabled = false)))
        assertFalse(homeCanStart(disabled, lastUsedEntryId = null) { true })
    }

    @Test fun noAgentModelIsNotReady() {
        assertFalse(homeCanStart(config(agentLoop = false), lastUsedEntryId = null) { true })
    }
}
