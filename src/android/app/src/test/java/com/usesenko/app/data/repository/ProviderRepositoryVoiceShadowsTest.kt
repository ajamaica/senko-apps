package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderRepositoryVoiceShadowsTest {
    private fun provider(id: String, type: ProviderType = ProviderType.openAI, url: String? = "https://voice.example/v1") =
        ProviderInstance(id, id, type, ProviderCredential.apiKey, customBaseURL = url, createdAt = 0)
    private fun fixture(providers: List<ProviderInstance> = listOf(provider("a"), provider("b"))) =
        ProviderRepositoryLoadGuardTest.Fixture(false).also { h ->
            h.storage.seed(ProviderConfig(instances = providers.toMutableList(), modelEntries = providers.map {
                ModelEntry(it.id, LLMModel("voice", "Voice", "Vendor", outputModalities = listOf("audio")), uuid = "${it.id}/voice")
            }.toMutableList()))
        }
    @Test fun hiddenDuplicateDoesNotClaimToBeFolded() {
        val h = fixture(); h.values["voiceShadowDisabled.b"] = true
        assertEquals(listOf("a"), h.repository.shadowVoiceProviders().map { it.instanceId })
        assertFalse(h.repository.hasFoldedShadowDuplicates())
    }
    @Test fun unsupportedDuplicateDoesNotClaimToBeFolded() {
        val h = fixture(listOf(provider("a"), provider("b", ProviderType.unsupported)))
        assertEquals(listOf("a"), h.repository.shadowVoiceProviders().map { it.instanceId })
        assertFalse(h.repository.hasFoldedShadowDuplicates())
    }
    @Test fun incompleteCompoundCredentialDoesNotClaimToBeFolded() {
        val h = fixture(listOf(provider("a", ProviderType.gemini, "https://xfyun.example"), provider("b", url = "https://xfyun.example")))
        h.values["apikey_b"] = "app;key; "
        assertEquals(listOf("a"), h.repository.shadowVoiceProviders().map { it.instanceId })
        assertFalse(h.repository.hasFoldedShadowDuplicates())
    }
    @Test fun fallbackKeyCollisionThatReallyFoldsHasAHint() {
        val h = fixture(listOf(provider("a", url = null), provider("b", url = "id:a")))
        assertEquals(1, h.repository.shadowVoiceProviders().size)
        assertTrue(h.repository.hasFoldedShadowDuplicates())
    }
    @Test fun storedCompoundCredentialAndVisibilityChangesAreReadOnEachCall() {
        val h = fixture(listOf(provider("a", ProviderType.gemini, "https://xfyun.example"), provider("b", url = "https://xfyun.example")))
        h.repository.shadowVoiceProviders(); assertFalse(h.repository.hasFoldedShadowDuplicates())
        h.repository.saveApiKey("b", " app ; ; key ; secret ; ignored ")
        assertTrue(h.repository.hasFoldedShadowDuplicates())
        h.repository.setVoiceShadowDisabled("b", true); assertFalse(h.repository.hasFoldedShadowDuplicates())
        h.repository.setVoiceShadowDisabled("b", false); assertTrue(h.repository.hasFoldedShadowDuplicates())
    }
    @Test fun supportedOpenAIRequiresNoKeyButDisabledInstanceIsExcluded() {
        val h = fixture(listOf(provider("a"), provider("b").copy(isEnabled = false)))
        assertEquals(listOf("a"), h.repository.shadowVoiceProviders().map { it.instanceId }); assertFalse(h.repository.hasFoldedShadowDuplicates())
        assertTrue(h.repository.hasVoiceModels("b")); assertFalse(h.repository.hasVoiceModels("missing"))
    }
    @Test fun coldHintLoadsTheSameCatalogAsRows() {
        val h = fixture(); assertTrue(h.repository.hasFoldedShadowDuplicates()); assertTrue(h.repository.configLoaded.value)
        assertEquals(1, h.repository.shadowVoiceProviders().size)
    }
}
