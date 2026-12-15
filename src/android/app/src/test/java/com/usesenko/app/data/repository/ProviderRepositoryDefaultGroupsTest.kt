package com.usesenko.app.data.repository

import com.usesenko.app.data.db.toProviderConfig
import com.usesenko.app.data.model.*
import kotlinx.coroutines.CancellationException
import org.junit.Assert.*
import org.junit.Test

class ProviderRepositoryDefaultGroupsTest {
    private fun fixture() = ProviderRepositoryLoadGuardTest.Fixture(false).also { h ->
        val initial = h.storage.config()
        h.storage.seed(initial.copy(instances = (initial.instances + initial.instances.first().copy(id = "q")).toMutableList()))
    }
    private fun loaded(h: ProviderRepositoryLoadGuardTest.Fixture): ModelEntry {
        h.repository.ensureConfigLoaded(); return h.repository.config.value.modelEntries.first()
    }
    @Test fun removedEntryCannotBecomeTheDefaultFromAStaleCallback() {
        val h = fixture(); val old = loaded(h); h.repository.removeEntry(old.id); val before = h.repository.config.value
        h.repository.useAsDefault(old); assertSame(before, h.repository.config.value)
    }
    @Test fun newlyHiddenEntryCannotBecomeTheDefaultFromAStaleCallback() {
        val h = fixture(); val old = loaded(h); h.repository.updateEntry(old.copy(isHidden = true)); val before = h.repository.config.value
        h.repository.useAsDefault(old); assertSame(before, h.repository.config.value)
    }
    @Test fun mismatchedOwnerCannotSelectAnExistingEntryId() {
        val h = fixture(); val old = loaded(h); val before = h.repository.config.value
        h.repository.useAsDefault(old.copy(providerInstanceId = "q")); assertSame(before, h.repository.config.value)
    }
    @Test fun mismatchedBaseModelCannotSelectAnExistingEntryId() {
        val h = fixture(); val old = loaded(h); val before = h.repository.config.value
        h.repository.useAsDefault(old.copy(baseModel = old.baseModel.copy(id = "other"))); assertSame(before, h.repository.config.value)
    }
    @Test fun choiceGroupUsesTheCurrentEffectiveModelName() {
        val h = fixture(); val old = loaded(h); h.repository.updateEntry(old.copy(overrides = ModelOverrides(displayName = "Current")))
        h.repository.useAsDefault(old)
        assertEquals("Current", h.repository.group(h.repository.defaultPrimaryGroupId!!)!!.name)
    }
    @Test fun newChoiceUsesOneConfigurationSave() {
        val h = fixture(); val entry = loaded(h); h.storage.events.clear(); h.repository.useAsDefault(entry)
        assertEquals(1, h.storage.events.count { it == "replace" })
    }
    @Test fun everyStoredChoiceGroupAlreadyHasItsIntendedBinding() {
        val h = fixture(); val entry = loaded(h); val observations = mutableListOf<Boolean>()
        h.storage.afterReplace = {
            val stored = h.storage.rows.toProviderConfig(h.storage.json)
            observations += stored.defaultPrimaryGroupId == "senko-choice-${entry.id}"
        }
        h.repository.useAsDefault(entry); assertEquals(listOf(true), observations)
    }
    @Test fun existingChoiceGroupKeepsItsSettingsAndMembers() {
        val h = fixture(); val entry = loaded(h); val id = "senko-choice-${entry.id}"
        h.repository.addGroup(ModelGroup(id, "Customized", mutableListOf("other"), RoutingStrategy.loadBalance))
        val old = h.repository.group(id)!!.copy(memberEntryIds = mutableListOf("other"))
        h.storage.events.clear(); h.repository.useAsDefault(entry)
        assertEquals(old, h.repository.group(id)); assertEquals(id, h.repository.defaultPrimaryGroupId)
        assertEquals(1, h.storage.events.count { it == "replace" })
    }
    @Test fun voiceGroupsLoadCreateInOrderAndRepeatWithoutPublication() {
        val h = fixture(); val r = h.repository
        val input = r.ensureDefaultVoiceInputGroup()!!; val output = r.ensureDefaultVoiceOutputGroup()!!
        assertEquals(listOf("g", input, output), r.config.value.modelGroups.map { it.id })
        assertEquals(listOf("__builtin_system_speech__/system-asr-online", "__builtin_system_speech__/system-asr-offline"), r.group(input)!!.memberEntryIds)
        assertEquals(listOf("__builtin_system_speech__/system-tts"), r.group(output)!!.memberEntryIds)
        val after = r.config.value; h.storage.events.clear()
        assertEquals(input, r.ensureDefaultVoiceInputGroup()); assertEquals(output, r.ensureDefaultVoiceOutputGroup())
        assertSame(after, r.config.value); assertFalse(h.storage.events.contains("replace"))
    }
    @Test fun existingEmptyVoiceBindingIsPreservedAndDanglingBindingGetsNewGroup() {
        val h = fixture(); val r = h.repository; r.addGroup(ModelGroup("empty", "Empty")); r.voiceInputGroupId = "empty"
        val before = r.config.value; assertEquals("empty", r.ensureDefaultVoiceInputGroup()); assertSame(before, r.config.value)
        r.voiceOutputGroupId = "missing"; val output = r.ensureDefaultVoiceOutputGroup()!!
        assertNotEquals("missing", output); assertEquals("Voice Output", r.group(output)!!.name)
    }
    @Test fun ordinarySaveFailurePublishesCompleteDefaultChoice() {
        val h = fixture(); val entry = loaded(h); h.storage.failureAt = "replace"
        h.repository.useAsDefault(entry)
        val id = h.repository.defaultPrimaryGroupId!!
        assertEquals(listOf(entry.id), h.repository.group(id)!!.memberEntryIds)
        assertEquals("g", h.storage.rows.toProviderConfig(h.storage.json).defaultPrimaryGroupId)
    }
    @Test fun cancelledSaveDoesNotPublishNewChoice() {
        val h = fixture(); val entry = loaded(h); val before = h.repository.config.value
        h.storage.failureAt = "replace"; h.storage.failure = CancellationException("cancelled")
        assertThrows(CancellationException::class.java) { h.repository.useAsDefault(entry) }
        assertSame(before, h.repository.config.value)
    }
    @Test fun failedLoadStopsBothVoiceGroupCreatorsAndDefaultChoice() {
        val h = ProviderRepositoryLoadGuardTest.Fixture(); val entry = ModelEntry("p", LLMModel("m", "M", "Vendor"), uuid = "p/m")
        h.repository.useAsDefault(entry); assertNull(h.repository.ensureDefaultVoiceInputGroup()); assertNull(h.repository.ensureDefaultVoiceOutputGroup())
        assertFalse(h.storage.events.contains("replace")); assertTrue(h.effects.isEmpty())
    }
    @Test fun explicitBindingAssignmentsStillSaveUnchangedOrDanglingValues() {
        val h = fixture(); loaded(h); val r = h.repository; h.storage.events.clear()
        repeat(2) { r.defaultPrimaryGroupId = "missing"; r.defaultSubGroupId = null; r.voiceInputGroupId = "missing"; r.voiceOutputGroupId = null; r.visionGroupId = "missing" }
        assertEquals(10, h.storage.events.count { it == "replace" }); assertEquals("missing", r.visionGroupId)
    }
}
