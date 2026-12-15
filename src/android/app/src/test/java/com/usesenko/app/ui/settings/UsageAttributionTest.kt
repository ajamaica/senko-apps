package com.usesenko.app.ui.settings

import com.usesenko.app.data.model.ProviderType
import org.junit.Assert.assertEquals
import org.junit.Test

/** How much a usage row's model can be trusted, and how provider names are shown. */
class UsageAttributionTest {

    @Test
    fun `a model with a snapshot that still resolves is measured`() {
        assertEquals(Attribution.MEASURED, classifyAttribution("grok-4.5", hasSnapshot = true, resolvesInConfig = true))
    }

    @Test
    fun `without a snapshot the attribution is an estimate`() {
        assertEquals(Attribution.ESTIMATED, classifyAttribution("grok-4.5", hasSnapshot = false, resolvesInConfig = true))
        assertEquals(Attribution.ESTIMATED, classifyAttribution("ghost", hasSnapshot = false, resolvesInConfig = false))
    }

    @Test
    fun `a row without a model id belongs to an unknown session`() {
        assertEquals(Attribution.UNKNOWN_SESSION, classifyAttribution(null, hasSnapshot = false, resolvesInConfig = false))
        assertEquals(Attribution.UNKNOWN_SESSION, classifyAttribution("", hasSnapshot = false, resolvesInConfig = false))
    }

    @Test
    fun `a measured model that left the configuration is marked removed`() {
        for (id in listOf("my-private-model", "grok-4.5")) {
            assertEquals(id, Attribution.MEASURED_REMOVED, classifyAttribution(id, hasSnapshot = true, resolvesInConfig = false))
        }
    }

    @Test
    fun `known providers show their display names`() {
        val stored = mapOf(
            "openAI" to ProviderType.openAI,
            "gemini" to ProviderType.gemini,
            "anthropic" to ProviderType.anthropic,
        )
        stored.forEach { (raw, provider) -> assertEquals(raw, provider.displayName, providerDisplayName(raw)) }
    }

    @Test
    fun `unknown provider values are shown as stored`() {
        listOf("someFutureProvider", "").forEach { raw -> assertEquals(raw, providerDisplayName(raw)) }
    }
}
