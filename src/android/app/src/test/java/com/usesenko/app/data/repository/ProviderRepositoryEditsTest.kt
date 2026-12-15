package com.usesenko.app.data.repository

import com.usesenko.app.data.db.ProviderConfigDao
import com.usesenko.app.data.model.*
import kotlinx.coroutines.CancellationException
import org.junit.Assert.*
import org.junit.Test

class ProviderRepositoryEditsTest {
    private fun fixture() = ProviderRepositoryLoadGuardTest.Fixture(false).also { h ->
        val config = h.storage.config().copy(voiceInputGroupId = "g", voiceOutputGroupId = "g", visionGroupId = "g",
            defaultSubGroupId = "g", agentLoopGroupIds = mutableListOf("g", "other", "g"))
        h.storage.seed(config)
    }
    @Test fun providerDeletionClearsVoiceInputBinding() {
        val h = fixture(); h.repository.removeInstance("p"); assertNull(h.repository.config.value.voiceInputGroupId)
    }
    @Test fun providerDeletionClearsVoiceOutputBinding() {
        val h = fixture(); h.repository.removeInstance("p"); assertNull(h.repository.config.value.voiceOutputGroupId)
    }
    @Test fun providerDeletionClearsVisionBinding() {
        val h = fixture(); h.repository.removeInstance("p"); assertNull(h.repository.config.value.visionGroupId)
    }
    @Test fun providerDeletionPrunesOnlyDeletedGroupPins() {
        val h = fixture(); h.repository.removeInstance("p"); assertEquals(listOf("other"), h.repository.config.value.agentLoopGroupIds)
    }
    @Test fun endpointInvalidationDoesNotMutateTheSuppliedProvider() {
        val h = fixture(); h.repository.ensureConfigLoaded()
        val incoming = h.repository.instance("p")!!.copy(customBaseURL = "https://new.example", imageEndpointResolved = ImageEndpointMode.imagesGenerations)
        h.repository.updateInstance(incoming)
        assertNull(h.repository.instance("p")!!.imageEndpointResolved)
        assertEquals(ImageEndpointMode.imagesGenerations, incoming.imageEndpointResolved)
    }
    @Test fun failedSaveDoesNotPublishTheCallersMutableProvider() {
        val h = fixture(); h.repository.ensureConfigLoaded(); h.storage.failureAt = "replace"
        val incoming = h.repository.instance("p")!!.copy(label = "Saved")
        h.repository.updateInstance(incoming); incoming.label = "Mutated later"
        assertEquals("Saved", h.repository.instance("p")!!.label)
    }
    @Test fun providerRemovalPreservesPreviouslyPublishedGroupMembersAndLists() {
        val h = fixture(); h.repository.ensureConfigLoaded(); val before = h.repository.config.value
        h.repository.removeInstance("p")
        assertEquals(listOf("p"), before.instances.map { it.id })
        assertEquals(listOf("p/model"), before.modelGroups.single().memberEntryIds)
        assertEquals(listOf("g", "other", "g"), before.agentLoopGroupIds)
        assertEquals("g", before.voiceInputGroupId)
    }
    @Test fun directEntryRemovalRetainsEmptyGroupsBindingsAndGroupPins() {
        val h = fixture(); h.repository.removeEntry("p/model")
        val config = h.repository.config.value
        assertTrue(config.modelEntries.isEmpty()); assertTrue(config.modelGroups.single().memberEntryIds.isEmpty())
        assertEquals("g", config.voiceInputGroupId); assertEquals(listOf("g", "other", "g"), config.agentLoopGroupIds)
        assertTrue(config.agentLoopModelEntryIds.isEmpty())
    }
    @Test fun missingUpdatesAndDuplicateNoncustomAddsDoNotPublishButDeletesDo() {
        val h = fixture(); val r = h.repository; r.ensureConfigLoaded(); val before = r.config.value; h.storage.events.clear()
        r.updateInstance(r.instance("p")!!.copy(id = "missing"))
        r.updateEntry(ModelEntry("p", LLMModel("other", "Other", "Vendor"), uuid = "missing"))
        r.updateGroup(ModelGroup("missing", "Missing"))
        r.addEntry(r.config.value.modelEntries.single().copy(uuid = "duplicate"))
        assertSame(before, r.config.value); assertFalse(h.storage.events.contains("replace"))
        r.removeEntry("missing"); assertNotSame(before, r.config.value); assertEquals(1, h.storage.events.count { it == "replace" })
    }
    @Test fun editsUseCanonicalIdsAndPersistUserModificationTime() {
        val h = fixture(); val r = h.repository; r.ensureConfigLoaded()
        val entry = r.config.value.modelEntries.single(); val start = System.currentTimeMillis()
        r.updateEntry(entry.copy(overrides = ModelOverrides(displayName = "Edited")))
        val edited = r.config.value.modelEntries.single()
        assertEquals("p/model", edited.id); assertEquals("Edited", edited.model.displayName)
        assertTrue(edited.userModifiedAt!! >= start); assertEquals(edited.userModifiedAt, h.storage.rows.entries.single().userModifiedAt)
        assertNull(entry.userModifiedAt)
    }
    @Test fun providerRemovalSavesBeforeDeletingCredentialsAndRules() {
        val h = fixture(); val events = mutableListOf<String>()
        val dao = object : ProviderConfigDao by h.storage.dao {
            override suspend fun deleteThinkingRulesForInstance(instanceId: String) {
                assertEquals("p", instanceId); assertFalse(h.values.containsKey("apikey_p")); events += "rules"
            }
        }
        val r = ProviderRepository(h.context, h.prefs, dao, false) { h.prefs }
        h.storage.afterReplace = { assertTrue(h.values.containsKey("apikey_p")); events += "config" }
        r.removeInstance("p")
        assertEquals(listOf("config", "rules"), events); assertTrue(r.config.value.instances.isEmpty())
    }
    @Test fun ordinarySaveFailureStillPublishesAndDeletesCredentials() {
        val h = fixture(); h.repository.ensureConfigLoaded(); h.storage.failureAt = "replace"
        h.repository.removeInstance("p")
        assertTrue(h.repository.config.value.instances.isEmpty()); assertFalse(h.values.containsKey("apikey_p"))
        assertEquals(listOf("p"), h.storage.rows.instances.map { it.id })
    }
    @Test fun cancelledSaveStopsCredentialDeletionAndPublication() {
        val h = fixture(); h.repository.ensureConfigLoaded(); val before = h.repository.config.value
        h.storage.failureAt = "replace"; h.storage.failure = CancellationException("cancelled")
        assertThrows(CancellationException::class.java) { h.repository.removeInstance("p") }
        assertSame(before, h.repository.config.value); assertEquals("secret", h.values["apikey_p"])
    }
    @Test fun unchangedImageEndpointDoesNotSaveAndChangedEndpointDetachesRecord() {
        val h = fixture(); val r = h.repository; r.ensureConfigLoaded(); val old = r.instance("p")!!
        r.setImageEndpointResolved("p", ImageEndpointMode.imagesGenerations); val after = r.config.value
        r.setImageEndpointResolved("p", ImageEndpointMode.imagesGenerations)
        assertSame(after, r.config.value); assertNull(old.imageEndpointResolved)
        assertEquals(ImageEndpointMode.imagesGenerations, r.instance("p")!!.imageEndpointResolved)
    }
}
