package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class ProviderCatalogEditsTest {
    private val edits = ProviderCatalogEdits { 1234L }
    private fun provider(id: String = "p") = ProviderInstance(id, id, ProviderType.openAI, ProviderCredential.apiKey, createdAt = 0)
    private fun entry(owner: String = "p", id: String = "m", uuid: String = "$owner/$id", custom: Boolean = false) =
        ModelEntry(owner, LLMModel(id, id, "Vendor"), uuid = uuid, isCustom = custom)
    private fun group(id: String = "g", vararg members: String = arrayOf("p/m")) = ModelGroup(id, id, members.toMutableList())
    private fun config() = ProviderConfig(instances = mutableListOf(provider(), provider("q")),
        modelEntries = mutableListOf(entry(), entry("q")), modelGroups = mutableListOf(group(), group("keep", "q/m")),
        defaultPrimaryGroupId = "g", defaultSubGroupId = "g", voiceInputGroupId = "g", voiceOutputGroupId = "g", visionGroupId = "g",
        agentLoopModelEntryIds = mutableListOf("p/m", "q/m", "p/m"), agentLoopGroupIds = mutableListOf("g", "keep", "g"))

    @Test fun providerDeletionRemovesAllOwnedRecordsAndClearsEveryDeletedGroupReference() {
        val source = config(); source.instances += provider(); source.modelEntries += entry()
        val result = edits.removeProvider(source, "p")
        assertEquals(listOf("q"), result.instances.map { it.id }); assertEquals(listOf("q/m"), result.modelEntries.map { it.id })
        assertEquals(listOf("keep"), result.modelGroups.map { it.id }); assertEquals(listOf("q/m"), result.agentLoopModelEntryIds)
        assertEquals(listOf("keep"), result.agentLoopGroupIds)
        assertNull(result.defaultPrimaryGroupId); assertNull(result.defaultSubGroupId); assertNull(result.voiceInputGroupId)
        assertNull(result.voiceOutputGroupId); assertNull(result.visionGroupId)
    }
    @Test fun providerDeletionKeepsMixedGroupsAndMemberOrder() {
        val source = config(); source.modelGroups[0].memberEntryIds.addAll(listOf("q/m", "missing", "p/m", "q/m"))
        val result = edits.removeProvider(source, "p")
        assertEquals(listOf("q/m", "missing", "q/m"), result.modelGroups[0].memberEntryIds)
        assertEquals("g", result.voiceInputGroupId); assertEquals(listOf("g", "keep", "g"), result.agentLoopGroupIds)
    }
    @Test fun providerRemovalStillPrunesPreexistingEmptyGroupsAndDuplicateGroupIds() {
        val source = config(); source.modelGroups += group("empty", *emptyArray()); source.modelGroups += group("empty", "q/m")
        source.agentLoopGroupIds += "empty"; source.visionGroupId = "empty"
        val result = edits.removeProvider(source, "missing")
        assertEquals(listOf("g", "keep"), result.modelGroups.map { it.id }); assertNull(result.visionGroupId)
        assertFalse("empty" in result.agentLoopGroupIds); assertEquals(source.instances, result.instances)
    }
    @Test fun duplicateEntryIdsAcrossOwnersKeepOtherOwnersButPruneSharedReferences() {
        val source = config(); source.modelEntries += entry("q", "shared", "p/m")
        val result = edits.removeProvider(source, "p")
        assertTrue(result.modelEntries.any { it.id == "p/m" && it.providerInstanceId == "q" })
        assertFalse(result.agentLoopModelEntryIds.contains("p/m"))
    }
    @Test fun removeEntryRetainsEmptyGroupsAndGroupBindings() {
        val result = edits.removeEntry(config(), "p/m")
        assertTrue(result.modelGroups.first().memberEntryIds.isEmpty()); assertEquals("g", result.voiceOutputGroupId)
        assertEquals(listOf("g", "keep", "g"), result.agentLoopGroupIds); assertEquals(listOf("q/m"), result.agentLoopModelEntryIds)
    }
    @Test fun removeAbsentEntryStillPrunesStaleReferences() {
        val source = config(); source.modelEntries.clear()
        val result = edits.removeEntry(source, "p/m")
        assertTrue(result.modelGroups.first().memberEntryIds.isEmpty()); assertEquals(listOf("q/m"), result.agentLoopModelEntryIds)
    }
    @Test fun removeGroupClearsMissingGroupBindingsAndPinsWithoutTouchingModels() {
        val source = config(); source.modelGroups.removeAt(0)
        val result = edits.removeGroup(source, "g")
        assertNull(result.voiceInputGroupId); assertNull(result.visionGroupId); assertNull(result.defaultPrimaryGroupId)
        assertEquals(listOf("keep"), result.agentLoopGroupIds); assertEquals(source.modelEntries, result.modelEntries)
        assertEquals(source.agentLoopModelEntryIds, result.agentLoopModelEntryIds)
    }
    @Test fun noncustomDuplicateDetectionUsesOwnerAndBaseModelIncludingExistingCustomModels() {
        val source = config(); source.modelEntries[0] = entry(custom = true)
        assertNull(edits.addEntry(source, entry(uuid = "other")))
        assertNotNull(edits.addEntry(source, entry("new-owner")))
        assertEquals(3, edits.addEntry(source, entry(uuid = "other", custom = true))!!.modelEntries.size)
    }
    @Test fun entryUpdateChangesFirstMatchingIdAndCallsClockOnlyWhenMatched() {
        var calls = 0; val editor = ProviderCatalogEdits { calls++; 73L }
        val source = config(); source.modelEntries += entry(uuid = "p/m")
        assertNull(editor.updateEntry(source, entry(uuid = "missing"))); assertEquals(0, calls)
        val incoming = entry().copy(isHidden = true, userModifiedAt = -1)
        val result = editor.updateEntry(source, incoming)!!
        assertEquals(73L, result.modelEntries.first().userModifiedAt); assertTrue(result.modelEntries.first().isHidden)
        assertNull(result.modelEntries.last().userModifiedAt); assertEquals(1, calls); assertEquals(-1L, incoming.userModifiedAt)
    }
    @Test fun groupUpdatesReplaceFirstMatchAndOwnIncomingMutableFieldsAndMembers() {
        val source = config(); source.modelGroups += group()
        val incoming = group("g", "new"); val result = edits.updateGroup(source, incoming)!!
        incoming.name = "later"; incoming.memberEntryIds.clear()
        assertEquals("g", result.modelGroups.first().name); assertEquals(listOf("new"), result.modelGroups.first().memberEntryIds)
        assertEquals(listOf("p/m"), result.modelGroups.last().memberEntryIds)
        assertNull(edits.updateGroup(source, group("missing")))
    }
    @Test fun groupAddsAllowDuplicatesAndOwnSuppliedMembers() {
        val source = config(); val incoming = group()
        val result = edits.addGroup(source, incoming); incoming.memberEntryIds.clear(); incoming.name = "changed"
        assertEquals(listOf("g", "keep", "g"), result.modelGroups.map { it.id })
        assertEquals("g", result.modelGroups.last().name); assertEquals(listOf("p/m"), result.modelGroups.last().memberEntryIds)
    }
    @Test fun providerUpdateDetachesIncomingAndInvalidatesOnlyOnEndpointChanges() {
        val source = config(); val incoming = provider().copy(imageEndpointResolved = ImageEndpointMode.imagesGenerations)
        val kept = edits.updateProvider(source, incoming)!!
        assertEquals(ImageEndpointMode.imagesGenerations, kept.instances.first().imageEndpointResolved)
        val moved = incoming.copy(customBaseURL = "https://new.example")
        assertNull(edits.updateProvider(source, moved)!!.instances.first().imageEndpointResolved)
        assertEquals(ImageEndpointMode.imagesGenerations, moved.imageEndpointResolved)
        assertNull(edits.updateProvider(source, incoming.copy(appendV1Suffix = false))!!.instances.first().imageEndpointResolved)
        incoming.label = "later"; assertEquals("p", kept.instances.first().label)
    }
    @Test fun providerUpdatesUseFirstDuplicateAndMissingIdsDoNotPublish() {
        val source = config(); source.instances += provider().copy(label = "second")
        val result = edits.updateProvider(source, provider().copy(label = "first"))!!
        assertEquals(listOf("first", "q", "second"), result.instances.map { it.label })
        assertNull(edits.updateProvider(source, provider("missing")))
    }
    @Test fun imageEndpointUpdatesFirstMatchAndSkipsUnchangedOrAbsentValues() {
        val source = config(); source.instances += provider()
        assertNull(edits.imageEndpoint(source, "missing", ImageEndpointMode.imagesGenerations))
        val result = edits.imageEndpoint(source, "p", ImageEndpointMode.imagesGenerations)!!
        assertEquals(ImageEndpointMode.imagesGenerations, result.instances.first().imageEndpointResolved)
        assertNull(result.instances.last().imageEndpointResolved); assertNull(source.instances.first().imageEndpointResolved)
        assertNull(edits.imageEndpoint(result, "p", ImageEndpointMode.imagesGenerations))
    }
    @Test fun editsDoNotMutatePublishedInputSnapshots() {
        val actions: List<(ProviderConfig) -> ProviderConfig?> = listOf(
            { edits.updateProvider(it, provider().copy(customBaseURL = "https://new.example")) }, { edits.removeProvider(it, "p") },
            { edits.imageEndpoint(it, "p", ImageEndpointMode.imagesGenerations) }, { edits.addEntry(it, entry(id = "new")) },
            { edits.updateEntry(it, entry().copy(isHidden = true)) }, { edits.removeEntry(it, "p/m") },
            { edits.addGroup(it, group("new")) }, { edits.updateGroup(it, group("g", "changed")) }, { edits.removeGroup(it, "g") })
        val json = Json { encodeDefaults = true }
        for (action in actions) {
            val source = config(); val before = json.encodeToString(source)
            assertNotNull(action(source)); assertEquals(before, json.encodeToString(source))
        }
    }
    @Test fun unrelatedBindingsAndPinsSurviveDeletionInOriginalOrder() {
        val source = config().copy(defaultPrimaryGroupId = "keep", voiceInputGroupId = "keep", agentLoopGroupIds = mutableListOf("keep", "g", "keep", "missing"))
        val result = edits.removeProvider(source, "p")
        assertEquals("keep", result.defaultPrimaryGroupId); assertEquals("keep", result.voiceInputGroupId)
        assertEquals(listOf("keep", "keep", "missing"), result.agentLoopGroupIds)
    }
}
