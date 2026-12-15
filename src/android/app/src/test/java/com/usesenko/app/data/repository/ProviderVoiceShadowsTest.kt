package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderVoiceShadowsTest {
    private fun provider(id: String, url: String? = "https://voice.example/v1", created: Long = 0, label: String = id) =
        ProviderInstance(id, label, ProviderType.openAI, ProviderCredential.apiKey, customBaseURL = url, createdAt = created)
    private fun entry(owner: String, id: String = owner, input: Boolean = false, output: Boolean = true, modified: Long? = null) =
        ModelEntry(owner, LLMModel(id, id, "Vendor", inputModalities = if (input) listOf("audio") else listOf("text"),
            outputModalities = if (output) listOf("audio") else listOf("text")), uuid = "$owner/$id", userModifiedAt = modified)
    private fun config(providers: List<ProviderInstance>, entries: List<ModelEntry> = providers.map { entry(it.id) }) =
        ProviderConfig(instances = providers.toMutableList(), modelEntries = entries.toMutableList())
    private fun project(config: ProviderConfig) = ProviderVoiceShadows.project(config, { false }, { true })

    @Test fun emptyCatalogHasNoRowsOrFold() {
        assertEquals(ProviderRepository.VoiceShadowProjection(emptyList(), false), project(ProviderConfig()))
        assertTrue(project(config(listOf(provider("p")), emptyList())).providers.isEmpty())
    }
    @Test fun normalizationPreservesRawCompatibilityIncludingOneVersionSuffix() {
        val cases = mapOf<String?, String>(null to "", " // " to "", " HTTPS://Host/Path/V1/// " to "https://host/path",
            "https://host/v1/v1/" to "https://host/v1", "https://host/v1?q=A/" to "https://host/v1?q=a", "ID:P/" to "id:p")
        for ((raw, expected) in cases) assertEquals(expected, ProviderRepository.normalizedShadowKey(raw))
    }
    @Test fun representativeUsesTextOnlyModificationTimeBeforeCreationAndId() {
        val a = provider("a", created = 0); val b = provider("b", created = 10)
        val result = project(config(listOf(a, b), listOf(entry("a", modified = 5), entry("b"), entry("b", "text", output = false, modified = 6))))
        assertEquals("b", result.providers.single().instanceId); assertTrue(result.hasFoldedDuplicates)
        assertEquals(listOf("b/b"), result.providers.single().outputModels.map { it.id })
    }
    @Test fun tiesUseOldestCreationThenLexicalIdAndStableInputOrder() {
        assertEquals("b", project(config(listOf(provider("a", created = 4), provider("b", created = 3)))).providers.single().instanceId)
        assertEquals("a", project(config(listOf(provider("b"), provider("a")))).providers.single().instanceId)
        val duplicates = listOf(provider("a", label = "first"), provider("a", label = "second"))
        assertEquals("first", project(config(duplicates)).providers.single().displayName)
    }
    @Test fun extremeModificationTimesDoNotOverflowComparison() {
        val result = project(config(listOf(provider("a"), provider("b")), listOf(entry("a", modified = Long.MIN_VALUE), entry("b", modified = Long.MAX_VALUE))))
        assertEquals("b", result.providers.single().instanceId)
    }
    @Test fun representativeListsPreserveSourceOrderHiddenEntriesAndEffectiveOverrides() {
        val entries = listOf(entry("p", "both", input = true).copy(isHidden = true), entry("other"),
            entry("p", "override", output = false).copy(overrides = ModelOverrides(inputModalities = listOf("audio"))),
            entry("p", "removed").copy(overrides = ModelOverrides(outputModalities = listOf("text"))), entry("p", "last"))
        val row = project(config(listOf(provider("p")), entries)).providers.single()
        assertEquals(listOf("p/both", "p/override"), row.inputModels.map { it.id })
        assertEquals(listOf("p/both", "p/last"), row.outputModels.map { it.id }); assertTrue(row.outputModels.first().isHidden)
    }
    @Test fun foldingUsesOnlyRepresentativeModelsWithoutUnion() {
        val result = project(config(listOf(provider("a"), provider("b")), listOf(entry("a", output = false, input = true), entry("b"))))
        assertEquals(listOf("a/a"), result.providers.single().inputModels.map { it.id }); assertTrue(result.providers.single().outputModels.isEmpty())
    }
    @Test fun rowsSortByCaseSensitiveDisplayNameThenId() {
        val providers = listOf(provider("b", "b", label = "same"), provider("z", "z", label = "Same"), provider("a", "a", label = "same"))
        assertEquals(listOf("z", "a", "b"), project(config(providers)).providers.map { it.instanceId })
    }
    @Test fun nullAndEmptyKeysRemainSeparateByIdButRepeatedIdsActuallyFold() {
        val providers = listOf(provider("a", null), provider("b", ""))
        assertFalse(project(config(providers)).hasFoldedDuplicates)
        assertEquals(2, project(config(providers)).providers.size)
        assertTrue(project(config(providers + provider("a", "///"))).hasFoldedDuplicates)
    }
    @Test fun fallbackKeyCollisionsPreserveExistingGroupingAndReportActualFold() {
        val providers = listOf(provider("a", null), provider("b", "id:a"))
        assertEquals(1, project(config(providers)).providers.size)
        assertTrue(project(config(providers)).hasFoldedDuplicates)
    }
    @Test fun gatesShortCircuitInProviderOrderAndHintCountsOnlyEligibleCandidates() {
        val providers = listOf(provider("disabled").copy(isEnabled = false), provider("text"), provider("hidden"), provider("unsupported"), provider("visible"))
        val events = mutableListOf<String>()
        val result = ProviderVoiceShadows.project(config(providers, providers.filter { it.id != "text" }.map { entry(it.id) }),
            { events += "disabled:$it"; it == "hidden" }, { events += "supported:${it.id}"; it.id != "unsupported" })
        assertEquals(listOf("disabled:hidden", "disabled:unsupported", "supported:unsupported", "disabled:visible", "supported:visible"), events)
        assertEquals(listOf("visible"), result.providers.map { it.instanceId }); assertFalse(result.hasFoldedDuplicates)
    }
    @Test fun eligibilityCallbacksCannotChangeTheCapturedInstanceSequence() {
        val source = config(listOf(provider("a"), provider("b")))
        val result = ProviderVoiceShadows.project(source, { false }, { source.instances.clear(); true })
        assertEquals("a", result.providers.single().instanceId); assertTrue(result.hasFoldedDuplicates)
    }
    @Test fun projectionDoesNotMutateSourceAndResultsAreRecomputed() {
        val source = config(listOf(provider("a"), provider("b")))
        val before = source.copy(instances = source.instances.toMutableList(), modelEntries = source.modelEntries.toMutableList())
        assertTrue(project(source).hasFoldedDuplicates)
        assertFalse(ProviderVoiceShadows.project(source, { it == "b" }, { true }).hasFoldedDuplicates)
        assertEquals(before, source)
    }
    @Test fun catalogIsReadOnceForOneThousandCandidates() {
        val providers = (0 until 1000).map { provider(it.toString()) }
        val entries = providers.map { entry(it.id) }
        var reads = 0
        val counted = object : AbstractMutableList<ModelEntry>() {
            override val size get() = entries.size
            override fun get(index: Int): ModelEntry { reads++; return entries[index] }
            override fun set(index: Int, element: ModelEntry): ModelEntry = error("unexpected mutation")
            override fun add(index: Int, element: ModelEntry) = error("unexpected mutation")
            override fun removeAt(index: Int): ModelEntry = error("unexpected mutation")
        }
        val source = ProviderConfig(instances = providers.toMutableList(), modelEntries = counted)
        assertEquals(1, project(source).providers.size); assertEquals(1000, reads)
    }
}
