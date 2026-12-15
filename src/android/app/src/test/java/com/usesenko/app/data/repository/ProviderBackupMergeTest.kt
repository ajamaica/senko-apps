package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class ProviderBackupMergeTest {
    private fun provider(id: String, label: String = id) = ProviderInstance(id, label, ProviderType.openAI, ProviderCredential.apiKey, createdAt = 0)
    private fun entry(id: String, name: String = id) = ModelEntry("p", LLMModel("model", name, "Vendor"), uuid = id)
    private fun merge(local: ProviderConfig = ProviderConfig(), remote: ProviderConfig = ProviderConfig()) = ProviderBackupMerge.merge(local, remote)

    @Test fun packageOrderUsesLocalContentThenAppendsLocalOnlyRecords() {
        val local = ProviderConfig(instances = mutableListOf(provider("a", "Local A"), provider("b"), provider("c")))
        val remote = ProviderConfig(instances = mutableListOf(provider("b", "Remote B"), provider("new"), provider("a", "Remote A")))
        val result = merge(local, remote)
        assertEquals(listOf("b", "new", "a", "c"), result.config.instances.map { it.id })
        assertEquals(listOf("b", "new", "Local A", "c"), result.config.instances.map { it.label })
        assertEquals(3, result.before); assertEquals(4, result.after)
    }
    @Test fun providerIdentityIsExactAndFirstOccurrencesWin() {
        val local = ProviderConfig(instances = mutableListOf(provider("a", "First local"), provider("a", "Last local"), provider("tail"), provider("tail", "Last tail")))
        val remote = ProviderConfig(instances = mutableListOf(provider("new", "First new"), provider("a"), provider("new", "Last new"), provider("A"), provider(""), provider("")))
        val result = merge(local, remote)
        assertEquals(listOf("new", "a", "A", "", "tail"), result.config.instances.map { it.id })
        assertEquals(listOf("First new", "First local", "A", "", "tail"), result.config.instances.map { it.label })
        assertEquals(2, result.before); assertEquals(5, result.after)
    }
    @Test fun duplicateGroupsKeepFirstLocalSettingsAndFirstPackagePlacement() {
        val first = ModelGroup("a", "Local", mutableListOf("missing", "missing"), RoutingStrategy.loadBalance, FallbackStrategy.always, ThinkingLevel.HIGH, 123, 456)
        val local = ProviderConfig(modelGroups = mutableListOf(first, first.copy(name = "Last"), ModelGroup("tail", "Tail"), ModelGroup("tail", "Duplicate")))
        val remote = ProviderConfig(modelGroups = mutableListOf(ModelGroup("new", "First"), ModelGroup("a", "Remote"), ModelGroup("new", "Last")))
        val result = merge(local, remote).config
        assertEquals(listOf(ModelGroup("new", "First"), first, ModelGroup("tail", "Tail")), result.modelGroups)
    }
    @Test fun entriesRetainEveryLocalRecordAndOnlyFirstNewRemoteUuid() {
        val first = entry("same", "First"); val duplicate = entry("same", "Second")
        val local = ProviderConfig(modelEntries = mutableListOf(first, duplicate))
        val remote = ProviderConfig(modelEntries = mutableListOf(entry("same", "Remote"), entry("new", "First new"), entry("new", "Last new"), entry("another")))
        assertEquals(listOf(first, duplicate, entry("new", "First new"), entry("another")), merge(local, remote).config.modelEntries)
        // Different UUIDs with the same owner/base model remain distinct until storage remapping.
    }
    @Test fun allLocalBindingsAndRevisionSurviveRemoteConflicts() {
        val local = ProviderConfig(defaultPrimaryGroupId = "primary", defaultSubGroupId = "sub", voiceInputGroupId = "input", voiceOutputGroupId = "output", visionGroupId = "vision", revision = 123)
        val remote = ProviderConfig(defaultPrimaryGroupId = "remote", defaultSubGroupId = "remote", voiceInputGroupId = "remote", voiceOutputGroupId = "remote", visionGroupId = "remote", revision = 456)
        val result = merge(local, remote).config
        assertEquals(listOf("primary", "sub", "input", "output", "vision"), listOf(result.defaultPrimaryGroupId, result.defaultSubGroupId, result.voiceInputGroupId, result.voiceOutputGroupId, result.visionGroupId))
        assertEquals(123L, result.revision)
        assertNull(merge(ProviderConfig(), remote).config.defaultPrimaryGroupId)
    }
    @Test fun pinUnionsPreserveFirstLocalThenFirstRemoteOrderIncludingDanglingIds() {
        val local = ProviderConfig(agentLoopModelEntryIds = mutableListOf("b", "b", "a"), agentLoopGroupIds = mutableListOf("y", "x", "y"))
        val remote = ProviderConfig(agentLoopModelEntryIds = mutableListOf("a", "c", "b", "c"), agentLoopGroupIds = mutableListOf("x", "z", "z"))
        val result = merge(local, remote).config
        assertEquals(listOf("b", "a", "c"), result.agentLoopModelEntryIds); assertEquals(listOf("y", "x", "z"), result.agentLoopGroupIds)
    }
    @Test fun resultOwnsProvidersGroupsMemberListsAndAllCatalogLists() {
        val local = ProviderConfig(instances = mutableListOf(provider("local")), modelGroups = mutableListOf(ModelGroup("local", "Local", mutableListOf("member"))), modelEntries = mutableListOf(entry("local")), agentLoopModelEntryIds = mutableListOf("local"), agentLoopGroupIds = mutableListOf("local"))
        val remote = ProviderConfig(instances = mutableListOf(provider("remote")), modelGroups = mutableListOf(ModelGroup("remote", "Remote", mutableListOf("member"))), modelEntries = mutableListOf(entry("remote")), agentLoopModelEntryIds = mutableListOf("remote"), agentLoopGroupIds = mutableListOf("remote"))
        val json = Json { encodeDefaults = true }; val before = listOf(local, remote).map { json.encodeToString(it) }
        val result = merge(local, remote).config
        assertEquals(before, listOf(local, remote).map { json.encodeToString(it) })
        for (provider in result.instances) provider.label = "Changed"
        for (group in result.modelGroups) { group.name = "Changed"; group.memberEntryIds.clear() }
        result.instances.clear(); result.modelEntries.clear(); result.modelGroups.clear(); result.agentLoopModelEntryIds.clear(); result.agentLoopGroupIds.clear()
        assertEquals(before, listOf(local, remote).map { json.encodeToString(it) })
    }
    @Test fun laterCallerMutationsCannotChangeMergedProvidersOrGroups() {
        val local = ProviderConfig(instances = mutableListOf(provider("local")), modelGroups = mutableListOf(ModelGroup("local", "Local", mutableListOf("member"))))
        val remote = ProviderConfig(instances = mutableListOf(provider("remote")), modelGroups = mutableListOf(ModelGroup("remote", "Remote", mutableListOf("member"))))
        val result = merge(local, remote).config; val json = Json { encodeDefaults = true }; val before = json.encodeToString(result)
        for (source in listOf(local, remote)) {
            source.instances.single().label = "Changed"; source.modelGroups.single().name = "Changed"; source.modelGroups.single().memberEntryIds.clear()
            source.instances.clear(); source.modelGroups.clear()
        }
        assertEquals(before, json.encodeToString(result))
    }
    @Test fun emptyPackageStillReturnsDetachedLocalUnionAndExactNotice() {
        val local = ProviderConfig(instances = mutableListOf(provider("p")), modelEntries = mutableListOf(entry("e")), modelGroups = mutableListOf(ModelGroup("g", "Group")))
        val result = merge(local)
        assertNotSame(local, result.config); assertNotSame(local.instances.single(), result.config.instances.single())
        assertEquals("[Restore] provider merge: instances 1→1 entries=1 groups=1", result.notice)
        assertEquals("[Restore] provider merge: instances 0→0 entries=0 groups=0", merge().notice)
    }
    @Test fun emptyPackageCleansDuplicateLocalIdentitiesWithoutReportingImports() {
        val local = ProviderConfig(instances = mutableListOf(provider("p", "First"), provider("p", "Second")), modelGroups = mutableListOf(ModelGroup("g", "First"), ModelGroup("g", "Second")))
        val result = merge(local)
        assertEquals(1, result.before); assertEquals(1, result.after)
        assertEquals("First", result.config.instances.single().label); assertEquals("First", result.config.modelGroups.single().name)
    }
    @Test fun matchingCatalogReadsGrowLinearly() {
        val providers = Reads((0 until 1000).map { provider("p$it") })
        val groups = Reads((0 until 1000).map { ModelGroup("g$it", "Group") })
        val local = ProviderConfig(instances = providers, modelGroups = groups)
        val remote = ProviderConfig(instances = providers.values.toMutableList(), modelGroups = groups.values.toMutableList())
        val result = merge(local, remote)
        assertEquals(1000, result.after); assertEquals(1000, providers.reads); assertEquals(1000, groups.reads)
    }
    private class Reads<T>(val values: List<T>) : AbstractMutableList<T>() {
        var reads = 0
        override val size get() = values.size
        override fun get(index: Int): T { reads++; return values[index] }
        override fun add(index: Int, element: T) = error("source mutated")
        override fun removeAt(index: Int): T = error("source mutated")
        override fun set(index: Int, element: T): T = error("source mutated")
    }
}
