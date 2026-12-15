package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class ProviderModelReconciliationTest {
    private val json = Json { encodeDefaults = true }
    private fun model(id: String) = LLMModel(id, "Model $id", "Vendor")
    private fun entry(id: String, custom: Boolean = false, uuid: String = id, owner: String = "p") =
        ModelEntry(owner, model(id), isCustom = custom, uuid = uuid)
    private fun config(vararg entries: ModelEntry) = ProviderConfig(modelEntries = entries.toMutableList())
    private fun refresh(source: ProviderConfig, vararg models: LLMModel): ProviderModelReconciliation.Result {
        var next = 0
        return ProviderModelReconciliation { "new-${next++}" }.reconcile(source, "p", models.toList())
    }
    private fun withRefs(source: ProviderConfig, vararg refs: String): ProviderConfig = source.copy(
        modelGroups = mutableListOf(ModelGroup(id = "g", name = "Group", memberEntryIds = refs.toMutableList())),
        agentLoopModelEntryIds = refs.toMutableList(),
    )

    @Test fun refreshedModelsKeepUserIntentAndIdentityWhileReplacingReportedFields() {
        val old = entry("a", true).copy(overrides = ModelOverrides(displayName = "Mine", contextWindow = 123),
            isHidden = true, userModifiedAt = 42)
        val fetched = model("a").copy(displayName = "New", contextWindow = 456, supportsReasoning = true)
        val actual = refresh(config(old), fetched).config.modelEntries.single()
        assertEquals(old.copy(baseModel = fetched, isCustom = false), actual)
    }

    @Test fun duplicateHistoryPrefersFirstNonCustomEntry() {
        val source = config(entry("a", true, "custom"), entry("a", uuid = "first"), entry("a", uuid = "second"))
        assertEquals("first", refresh(source, model("a")).config.modelEntries.single().id)
    }

    @Test fun allCustomDuplicatesPreferTheLastEntry() {
        assertEquals("last", refresh(config(entry("a", true, "first"), entry("a", true, "last")), model("a"))
            .config.modelEntries.single().id)
    }

    @Test fun newIdsAreAllocatedOnlyForMissingModelsInApiOrder() {
        val rows = refresh(config(entry("a")), model("b"), model("a"), model("c")).config.modelEntries
        assertEquals(listOf("new-0", "a", "new-1"), rows.map { it.id })
        assertTrue(rows.all { !it.isCustom && !it.isHidden && it.overrides.isEmpty && it.userModifiedAt == null })
    }

    @Test fun duplicateIncomingModelsKeepExistingIdOrAllocateSeparateNewIds() {
        assertEquals(listOf("a", "a", "new-0", "new-1"),
            refresh(config(entry("a")), model("a"), model("a"), model("b"), model("b")).config.modelEntries.map { it.id })
    }

    @Test fun unrelatedThenApiThenCustomThenVoiceSeedOrderingIsStable() {
        val template = VoiceProviderTemplate.all.first()
        val seed = ModelEntry("p", template.mockModels.first(), uuid = "seed")
        val source = config(entry("removed"), entry("custom", true), entry("other", owner = "q"), seed, entry("a"))
        source.instances += ProviderInstance("p", "Provider", ProviderType.openAI, ProviderCredential.apiKey,
            customBaseURL = template.baseURL)
        val result = refresh(source, model("b"), model("a"))
        assertEquals(listOf("other", "new-0", "a", "custom", "seed"), result.config.modelEntries.map { it.id })
        assertTrue(result.notices.first().message.contains("preserved 1 voice-template seed"))
    }

    @Test fun templateVoiceShapeOverridesApiModalitiesButKeepsApiMetadata() {
        for (template in VoiceProviderTemplate.all) for (seed in template.mockModels.filter { it.hasVoiceModality }) {
            val source = config()
            source.instances += ProviderInstance("p", "Provider", ProviderType.openAI, ProviderCredential.apiKey,
                customBaseURL = template.baseURL)
            val incoming = seed.copy(displayName = "Fetched", inputModalities = listOf("text", "image"), outputModalities = listOf("text"))
            val actual = refresh(source, incoming).config.modelEntries.single().baseModel
            assertEquals(incoming.copy(inputModalities = seed.inputModalities, outputModalities = seed.outputModalities), actual)
        }
    }

    @Test fun dedicatedSpeechModelGetsInferredModalitiesWithoutATemplate() {
        val incoming = model("whisper-1")
        val actual = refresh(config(), incoming).config.modelEntries.single().baseModel
        assertEquals(incoming.withInferredVoiceModality(), actual)
        assertTrue(actual.hasVoiceModality)
    }

    @Test fun arbitraryAudioEntriesAreNotProtectedAsTemplateSeeds() {
        val audio = entry("stray").copy(baseModel = model("stray").copy(outputModalities = listOf("audio")))
        val source = config(audio)
        source.instances += ProviderInstance("p", "Provider", ProviderType.openAI, ProviderCredential.apiKey,
            customBaseURL = VoiceProviderTemplate.all.first().baseURL)
        assertTrue(refresh(source).config.modelEntries.isEmpty())
    }

    @Test fun unmatchedCustomEntriesSurviveEvenWithoutATemplate() {
        val custom = entry("custom", true)
        assertEquals(listOf(custom), refresh(config(entry("removed"), custom)).config.modelEntries)
    }

    @Test fun ordinaryRemovalPrunesAllOccurrencesButLeavesUnrelatedStaleReferences() {
        val source = withRefs(config(entry("a"), entry("b")), "a", "b", "b", "missing", "a")
        val result = refresh(source, model("a"))
        assertEquals(listOf("a", "missing", "a"), result.config.modelGroups.single().memberEntryIds)
        assertEquals(listOf("a", "missing", "a"), result.config.agentLoopModelEntryIds)
        assertEquals(listOf("[ModelList] replaceEntries pruned 2 stale refs from group 'Group'",
            "[ModelList] replaceEntries pruned 2 stale agent-loop entry pins"), result.notices.map { it.message })
    }

    @Test fun suspiciousShrinkRetainsPinsAndMembersButStillReplacesModels() {
        val source = withRefs(config(*(0..3).map { entry("$it") }.toTypedArray()), "0", "1", "2", "3")
        val result = refresh(source, model("0"))
        assertEquals(listOf("0"), result.config.modelEntries.map { it.id })
        assertEquals(source.agentLoopModelEntryIds, result.config.agentLoopModelEntryIds)
        assertEquals(source.modelGroups.single().memberEntryIds, result.config.modelGroups.single().memberEntryIds)
        assertTrue(result.notices.single().warning)
    }

    @Test fun exactlyHalfAndFewerThanFourOldEntriesDoNotTriggerSuspicion() {
        for ((oldCount, newCount) in listOf(4 to 2, 3 to 0, 5 to 3)) {
            val ids = (0 until oldCount).map { "$it" }
            val source = withRefs(config(*ids.map { entry(it) }.toTypedArray()), *ids.toTypedArray())
            val result = refresh(source, *ids.take(newCount).map { model(it) }.toTypedArray())
            assertEquals(ids.take(newCount), result.config.agentLoopModelEntryIds)
            assertFalse(result.notices.any { it.warning })
        }
    }

    @Test fun noRemovedIdsMeansNoSuspiciousWarningEvenForAnEmptyResponse() {
        val source = withRefs(config(*(0..5).map { entry("$it", true) }.toTypedArray()), "0", "1")
        val result = refresh(source)
        assertTrue(result.notices.isEmpty())
        assertEquals(source.modelEntries, result.config.modelEntries)
    }

    @Test fun idsSurvivingUnderAnotherProviderKeepTheirReferences() {
        val source = withRefs(config(entry("removed", uuid = "shared"), entry("other", uuid = "shared", owner = "q")), "shared")
        val result = refresh(source)
        assertEquals(listOf("shared"), result.config.agentLoopModelEntryIds)
        assertEquals(listOf("shared"), result.config.modelGroups.single().memberEntryIds)
        assertTrue(result.notices.isEmpty())
    }

    @Test fun sourceAndNestedGroupListsAreUnchangedAndUnaliased() {
        val source = withRefs(config(entry("a"), entry("b")), "a", "b")
        val before = json.encodeToString(source)
        val result = refresh(source, model("a")).config
        assertEquals(before, json.encodeToString(source))
        result.modelGroups.single().memberEntryIds.clear()
        result.modelGroups.single().name = "Changed"
        result.modelEntries.clear(); result.agentLoopModelEntryIds.clear()
        assertEquals(before, json.encodeToString(source))
    }

    @Test fun unrelatedConfigAndGroupSettingsArePreserved() {
        val source = withRefs(config(entry("a"), entry("b")), "a", "b").copy(
            defaultPrimaryGroupId = "primary", defaultSubGroupId = "sub", voiceInputGroupId = "in",
            voiceOutputGroupId = "out", visionGroupId = "vision", agentLoopGroupIds = mutableListOf("loop"))
        source.modelGroups[0] = source.modelGroups[0].copy(contextLimitTokens = 88, lastContextLimitTokens = 99,
            fallbackStrategy = FallbackStrategy.always)
        val result = refresh(source, model("a")).config
        val expected = source.copy(modelEntries = mutableListOf(entry("a")),
            modelGroups = mutableListOf(source.modelGroups.single().copy(memberEntryIds = mutableListOf("a"))),
            agentLoopModelEntryIds = mutableListOf("a"))
        assertEquals(json.encodeToString(expected), json.encodeToString(result))
        assertEquals(source.revision, result.revision)
    }

    @Test fun unknownInstanceRefreshLeavesAllExistingEntriesIntact() {
        val source = config(entry("other", owner = "q"))
        val result = refresh(source, model("a")).config
        assertEquals(listOf("other", "new-0"), result.modelEntries.map { it.id })
        assertEquals("p", result.modelEntries.last().providerInstanceId)
    }
}
