package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.coroutines.CancellationException
import org.junit.Assert.*
import org.junit.Test

class ProviderRepositoryBackupMergeTest {
    private fun provider(id: String, label: String = id) = ProviderInstance(id, label, ProviderType.openAI, ProviderCredential.apiKey, createdAt = 0)
    private fun fixture() = ProviderRepositoryLoadGuardTest.Fixture(false)
    @Test fun duplicateNewProviderIsImportedOnlyOnce() {
        val h = fixture(); val remote = ProviderConfig(instances = mutableListOf(provider("q", "First"), provider("q", "Second")))
        assertEquals(1 to 2, h.repository.mergeBackupProviderConfig(remote))
        assertEquals(listOf("q", "p"), h.repository.config.value.instances.map { it.id })
        assertEquals("First", h.repository.instance("q")!!.label)
    }
    @Test fun repeatedExistingProviderDoesNotCountAsImported() {
        val h = fixture(); val remote = ProviderConfig(instances = mutableListOf(provider("p"), provider("p"), provider("p")))
        val (before, after) = h.repository.mergeBackupProviderConfig(remote)
        assertEquals(0, maxOf(0, after - before)); assertEquals(3, maxOf(0, remote.instances.size - (after - before)))
        assertEquals(listOf("p"), h.repository.config.value.instances.map { it.id })
    }
    @Test fun duplicatePackageGroupUsesItsFirstRecordOnce() {
        val h = fixture(); h.repository.mergeBackupProviderConfig(ProviderConfig(modelGroups = mutableListOf(
            ModelGroup("new", "First", mutableListOf("p/model")), ModelGroup("new", "Second"))))
        assertEquals(listOf("new", "g"), h.repository.config.value.modelGroups.map { it.id })
        assertEquals("First", h.repository.group("new")!!.name)
    }
    @Test fun duplicateLocalProvidersDoNotDistortImportCounts() {
        val h = fixture(); val source = h.storage.config()
        h.storage.seed(source.copy(instances = mutableListOf(provider("p", "First"), provider("p", "Second"))))
        assertEquals(1 to 2, h.repository.mergeBackupProviderConfig(ProviderConfig(instances = mutableListOf(provider("q")))))
        assertEquals(listOf("q", "p"), h.repository.config.value.instances.map { it.id })
        assertEquals("First", h.repository.instance("p")!!.label)
    }
    @Test fun failedSaveDoesNotAliasRemoteProviderObjects() {
        val h = fixture(); h.repository.ensureConfigLoaded(); h.storage.failureAt = "replace"
        val incoming = provider("q", "Restored")
        h.repository.mergeBackupProviderConfig(ProviderConfig(instances = mutableListOf(incoming)))
        incoming.label = "Changed later"
        assertEquals("Restored", h.repository.instance("q")!!.label)
    }
    @Test fun failedSaveDoesNotAliasPreviouslyPublishedProviderObjects() {
        val h = fixture(); h.repository.ensureConfigLoaded(); val previous = h.repository.instance("p")!!
        h.storage.failureAt = "replace"; h.repository.mergeBackupProviderConfig(ProviderConfig())
        previous.label = "Changed later"; assertEquals("Original", h.repository.instance("p")!!.label)
    }
    @Test fun packageOrderAndLocalContentWinTogether() {
        val h = fixture(); val result = h.repository.mergeBackupProviderConfig(ProviderConfig(
            instances = mutableListOf(provider("q"), provider("p", "Remote")),
            modelGroups = mutableListOf(ModelGroup("new", "New"), ModelGroup("g", "Remote", mutableListOf("missing")))))
        assertEquals(1 to 2, result); assertEquals(listOf("q", "p"), h.repository.config.value.instances.map { it.id })
        assertEquals("Original", h.repository.instance("p")!!.label); assertEquals("Group", h.repository.group("g")!!.name)
        assertEquals(listOf("p/model"), h.repository.group("g")!!.memberEntryIds)
    }
    @Test fun mergeLeavesLocalBindingsAndUsesLocalFirstPinUnion() {
        val h = fixture(); val local = h.storage.config().copy(defaultSubGroupId = "g", voiceInputGroupId = "g", voiceOutputGroupId = "g", visionGroupId = "g",
            agentLoopGroupIds = mutableListOf("g", "g"))
        h.storage.seed(local)
        h.repository.mergeBackupProviderConfig(ProviderConfig(defaultPrimaryGroupId = "remote", defaultSubGroupId = "remote",
            voiceInputGroupId = "remote", voiceOutputGroupId = "remote", visionGroupId = "remote",
            agentLoopGroupIds = mutableListOf("remote", "g", "remote")))
        val result = h.repository.config.value
        assertEquals(listOf("g", "g", "g", "g", "g"), listOf(result.defaultPrimaryGroupId, result.defaultSubGroupId, result.voiceInputGroupId, result.voiceOutputGroupId, result.visionGroupId))
        assertEquals(listOf("g", "remote"), result.agentLoopGroupIds)
    }
    @Test fun emptyPackageStillSavesAndPublishesWithoutTouchingCredentials() {
        val h = fixture(); h.repository.ensureConfigLoaded(); val old = h.repository.config.value; h.storage.events.clear()
        assertEquals(1 to 1, h.repository.mergeBackupProviderConfig(ProviderConfig()))
        assertNotSame(old, h.repository.config.value); assertEquals(1, h.storage.events.count { it == "replace" })
        assertEquals("secret", h.values["apikey_p"])
    }
    @Test fun failedLoadStopsRestoreBeforePublication() {
        val h = ProviderRepositoryLoadGuardTest.Fixture(); val old = h.repository.config.value
        assertEquals(0 to 0, h.repository.mergeBackupProviderConfig(ProviderConfig(instances = mutableListOf(provider("q")))))
        assertSame(old, h.repository.config.value); assertFalse(h.storage.events.contains("replace"))
    }
    @Test fun ordinarySaveFailureStillPublishesIntendedUnion() {
        val h = fixture(); h.repository.ensureConfigLoaded(); h.storage.failureAt = "replace"
        assertEquals(1 to 2, h.repository.mergeBackupProviderConfig(ProviderConfig(instances = mutableListOf(provider("q")))))
        assertEquals(listOf("q", "p"), h.repository.config.value.instances.map { it.id })
        assertEquals(listOf("p"), h.storage.rows.instances.map { it.id })
    }
    @Test fun cancellationStopsPublicationAndKeepsOriginalRecords() {
        val h = fixture(); h.repository.ensureConfigLoaded(); val old = h.repository.config.value
        h.storage.failureAt = "replace"; h.storage.failure = CancellationException("cancelled")
        assertThrows(CancellationException::class.java) { h.repository.mergeBackupProviderConfig(ProviderConfig(instances = mutableListOf(provider("q")))) }
        assertSame(old, h.repository.config.value)
    }
}
