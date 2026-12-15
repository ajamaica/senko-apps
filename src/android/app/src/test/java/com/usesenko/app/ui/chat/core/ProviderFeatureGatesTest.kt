package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProviderFeatureGatesTest {

    private fun config(
        type: ProviderType,
        modelId: String = "m",
        credential: ProviderCredential = ProviderCredential.apiKey,
        baseUrl: String? = null,
        responses: Boolean = false,
    ): Pair<String, ProviderConfig> {
        val instance = ProviderInstance(id = "i", label = "I", providerType = type, credentialType = credential).apply {
            customBaseURL = baseUrl
            useResponsesAPI = responses
        }
        val entry = ModelEntry(providerInstanceId = "i", baseModel = LLMModel(id = modelId, displayName = modelId, provider = "p"), uuid = "e")
        return "e" to ProviderConfig(instances = mutableListOf(instance), modelEntries = mutableListOf(entry))
    }

    @Test
    fun `enhanced cache needs the official anthropic api`() {
        config(ProviderType.anthropic).let { (id, c) -> assertTrue(ProviderFeatureGates.enhancedCache(id, c)) }
        config(ProviderType.anthropic, baseUrl = "  ").let { (id, c) -> assertTrue(ProviderFeatureGates.enhancedCache(id, c)) }
        config(ProviderType.anthropic, baseUrl = "https://relay").let { (id, c) -> assertFalse(ProviderFeatureGates.enhancedCache(id, c)) }
        config(ProviderType.openAI).let { (id, c) -> assertFalse(ProviderFeatureGates.enhancedCache(id, c)) }
        config(ProviderType.anthropic).let { (_, c) -> assertFalse(ProviderFeatureGates.enhancedCache(null, c)) }
        config(ProviderType.anthropic).let { (_, c) -> assertFalse(ProviderFeatureGates.enhancedCache("missing", c)) }
    }

    @Test
    fun `fast mode for xai regardless of model`() {
        config(ProviderType.xAI, modelId = "grok-4").let { (id, c) -> assertTrue(ProviderFeatureGates.fastMode(id, c)) }
    }

    @Test
    fun `fast mode for gpt over responses or codex oauth`() {
        config(ProviderType.openAI, modelId = "GPT-5.5", responses = true).let { (id, c) -> assertTrue(ProviderFeatureGates.fastMode(id, c)) }
        config(ProviderType.openAI, modelId = "gpt-5.4", credential = ProviderCredential.oauth).let { (id, c) -> assertTrue(ProviderFeatureGates.fastMode(id, c)) }
        config(ProviderType.openAI, modelId = "gpt-5.4", credential = ProviderCredential.oauth, baseUrl = "https://x")
            .let { (id, c) -> assertFalse(ProviderFeatureGates.fastMode(id, c)) }
        config(ProviderType.openAI, modelId = "gpt-5.4").let { (id, c) -> assertFalse(ProviderFeatureGates.fastMode(id, c)) }
        config(ProviderType.openAI, modelId = "o3", responses = true).let { (id, c) -> assertFalse(ProviderFeatureGates.fastMode(id, c)) }
        config(ProviderType.anthropic, modelId = "gpt-like", responses = true).let { (id, c) -> assertTrue(ProviderFeatureGates.fastMode(id, c)) }
        config(ProviderType.xAI).let { (_, c) -> assertFalse(ProviderFeatureGates.fastMode(null, c)) }
    }
}
