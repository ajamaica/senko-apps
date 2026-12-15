package com.usesenko.app.provider

import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class EmptyKeyRefreshTest {

    private fun instance(type: ProviderType, credential: ProviderCredential, base: String?) =
        ProviderInstance(id = "test", label = "Test", providerType = type, credentialType = credential, customBaseURL = base)

    private data class Case(val type: ProviderType, val credential: ProviderCredential, val base: String?, val allowed: Boolean)

    @Test
    fun `only self-hosted OpenAI and Anthropic endpoints may run without a key`() {
        val cases = listOf(
            Case(ProviderType.openAI, ProviderCredential.apiKey, "http://192.168.1.10:11434/v1", true),
            Case(ProviderType.anthropic, ProviderCredential.apiKey, "http://10.0.0.5:8080", true),
            Case(ProviderType.openAI, ProviderCredential.apiKey, null, false),
            Case(ProviderType.anthropic, ProviderCredential.apiKey, null, false),
            Case(ProviderType.openAI, ProviderCredential.apiKey, "   ", false),
            Case(ProviderType.openAI, ProviderCredential.oauth, "https://relay.example.com/v1", false),
            Case(ProviderType.gemini, ProviderCredential.apiKey, "https://example.com/v1", false),
            Case(ProviderType.openRouter, ProviderCredential.apiKey, "https://example.com/v1", false),
        )
        for (case in cases) {
            assertEquals(case.toString(), case.allowed, instance(case.type, case.credential, case.base).allowsEmptyAPIKey)
        }
    }

    @Test
    fun `on-device models never need a key`() {
        assertTrue(instance(ProviderType.onDevice, ProviderCredential.apiKey, null).allowsEmptyAPIKey)
    }
}
