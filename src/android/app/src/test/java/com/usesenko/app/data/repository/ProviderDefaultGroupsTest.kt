package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class ProviderDefaultGroupsTest {
    private fun provider(id: String = "p", enabled: Boolean = true) = ProviderInstance(id, id, ProviderType.openAI, ProviderCredential.apiKey, isEnabled = enabled, createdAt = 0)
    private fun entry(owner: String = "p", id: String = "m") = ModelEntry(owner, LLMModel(id, "Model", "Vendor"), uuid = "$owner/$id")
    private fun source(value: ModelEntry = entry()) = ProviderConfig(instances = mutableListOf(provider(value.providerInstanceId)), modelEntries = mutableListOf(value))
    private fun groups() = ProviderDefaultGroups { error("choice must not allocate UUID") }

    @Test fun choiceCreatesFixedIdGroupAndBindingWithModelDefaults() {
        val entry = entry().copy(overrides = ModelOverrides(displayName = "Edited"))
        val result = groups().choose(source(entry), entry)!!
        val expected = ModelGroup("senko-choice-p/m", "Edited", mutableListOf("p/m"))
        assertEquals(listOf(expected), result.modelGroups); assertEquals(expected.id, result.defaultPrimaryGroupId)
    }
    @Test fun existingChoiceGroupsAreNotRepairedOrRenamed() {
        val entry = entry(); val group = ModelGroup("senko-choice-p/m", "Custom", mutableListOf("other"), RoutingStrategy.loadBalance)
        val source = source(entry).copy(modelGroups = mutableListOf(group, group.copy(name = "Duplicate")))
        val result = groups().choose(source, entry)!!
        assertEquals(source.modelGroups, result.modelGroups); assertEquals(group.id, result.defaultPrimaryGroupId)
        assertNotNull(groups().choose(result, entry)) // Explicit choice still publishes even when already selected.
    }
    @Test fun removedHiddenMismatchedAndMissingProviderSelectionsAreRejected() {
        val entry = entry(); val source = source(entry)
        assertNull(groups().choose(source.copy(modelEntries = mutableListOf()), entry))
        assertNull(groups().choose(source, entry.copy(isHidden = true)))
        assertNull(groups().choose(source.copy(modelEntries = mutableListOf(entry.copy(isHidden = true))), entry))
        assertNull(groups().choose(source, entry.copy(providerInstanceId = "other")))
        assertNull(groups().choose(source, entry.copy(baseModel = entry.baseModel.copy(id = "other"))))
        assertNull(groups().choose(source.copy(instances = mutableListOf()), entry))
    }
    @Test fun anyEnabledDuplicateProviderStillAllowsSelection() {
        val entry = entry(); val source = source(entry).copy(instances = mutableListOf(provider(enabled = false), provider()))
        assertNotNull(groups().choose(source, entry)); assertNull(groups().choose(source.copy(instances = mutableListOf(provider(enabled = false))), entry))
    }
    @Test fun duplicateEntryIdUsesFirstCatalogRecordForVisibilityAndIdentity() {
        val entry = entry(); val source = source(entry).copy(modelEntries = mutableListOf(entry.copy(isHidden = true), entry))
        assertNull(groups().choose(source, entry))
    }
    @Test fun currentEffectiveNameWinsOverSuppliedSnapshot() {
        val entry = entry(); val current = entry.copy(overrides = ModelOverrides(displayName = "Current"))
        assertEquals("Current", groups().choose(source(current), entry)!!.modelGroups.single().name)
    }
    @Test fun noNewCredentialOrTextCapabilityGateIsIntroduced() {
        val audio = entry().copy(baseModel = entry().baseModel.copy(outputModalities = listOf("audio")))
        val source = source(audio).copy(instances = mutableListOf(provider().copy(credentialType = ProviderCredential.oauth)))
        assertNotNull(groups().choose(source, audio))
    }
    @Test fun managedChoiceOnlyChangesBindingEvenIfManagedGroupIsAbsent() {
        val managed = entry("senko-managed"); val source = source(managed)
        val result = groups().choose(source, managed)!!
        assertEquals("senko-managed-default", result.defaultPrimaryGroupId); assertTrue(result.modelGroups.isEmpty())
        assertNull(groups().choose(source.copy(modelEntries = mutableListOf()), managed))
    }
    @Test fun voiceCreationUsesExpectedSentinelsDefaultSettingsAndExactDiagnostics() {
        val factory = ProviderDefaultGroups { "1234567890" }
        val input = factory.voice(ProviderConfig(), false); val output = factory.voice(ProviderConfig(), true)
        assertEquals(ModelGroup("1234567890", "Voice Input", mutableListOf("__builtin_system_speech__/system-asr-online", "__builtin_system_speech__/system-asr-offline")), input.config!!.modelGroups.single())
        assertEquals(ModelGroup("1234567890", "Voice Output", mutableListOf("__builtin_system_speech__/system-tts")), output.config!!.modelGroups.single())
        assertEquals("[Voice] auto-created default Voice Input group 12345678 [System ASR online+offline]", input.notice)
        assertEquals("[Voice] auto-created default Voice Output group 12345678 [System Voice (Auto)]", output.notice)
        assertEquals(input.id, input.config.voiceInputGroupId); assertEquals(output.id, output.config.voiceOutputGroupId)
    }
    @Test fun existingBindingsDoNotAllocateSaveOrLogEvenForEmptyGroups() {
        val factory = ProviderDefaultGroups { error("must not allocate") }
        val source = ProviderConfig(modelGroups = mutableListOf(ModelGroup("bound", "Empty")), voiceInputGroupId = "bound", voiceOutputGroupId = "bound")
        for (output in listOf(false, true)) {
            val result = factory.voice(source, output); assertEquals("bound", result.id); assertNull(result.config); assertNull(result.notice)
        }
    }
    @Test fun danglingBindingAppendsNewGroupWithoutReusingNamesOrChangingOtherBindings() {
        val source = ProviderConfig(modelGroups = mutableListOf(ModelGroup("old", "Voice Input")), voiceInputGroupId = "missing", voiceOutputGroupId = "old", defaultPrimaryGroupId = "old")
        val result = ProviderDefaultGroups { "new" }.voice(source, false)
        assertEquals(listOf("old", "new"), result.config!!.modelGroups.map { it.id })
        assertEquals("new", result.config.voiceInputGroupId); assertEquals("old", result.config.voiceOutputGroupId); assertEquals("old", result.config.defaultPrimaryGroupId)
    }
    @Test fun voiceCallsAllocateOncePerCreationAndKeepOrderAcrossRepeatedCalls() {
        var ids = 0; val factory = ProviderDefaultGroups { "id${++ids}" }
        val input = factory.voice(ProviderConfig(), false); val repeat = factory.voice(input.config!!, false)
        assertNull(repeat.config); assertEquals(1, ids)
        val output = factory.voice(input.config, true); assertEquals(2, ids)
        assertEquals(listOf("id1", "id2"), output.config!!.modelGroups.map { it.id })
    }
    @Test fun selectionsDoNotMutateSourceOrCallerObjects() {
        val entry = entry(); val source = source(entry); val json = Json { encodeDefaults = true }; val before = json.encodeToString(source)
        groups().choose(source, entry); ProviderDefaultGroups { "new" }.voice(source, false)
        assertEquals(before, json.encodeToString(source)); assertEquals(entry(), entry)
    }
}
