package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.ModelsDevApi.ModelDevEntry
import com.usesenko.app.provider.ModelsDevApi.ProviderEntry
import org.junit.Assert.*
import org.junit.Test

class ModelCatalogTest {
    private val model = LLMModel("shared-id", "My model", "Custom")

    private fun entry(context: Int? = null, efforts: List<String>? = null) = ModelDevEntry(
        id = model.id, name = null, family = null, contextWindow = context,
        maxOutputTokens = null, reasoning = null, interleavedField = null,
        inputModalities = null, outputModalities = null, reasoningEffortValues = efforts,
        releaseDate = null, outputCost = null,
    )

    private fun registry(vararg entries: Pair<String, ModelDevEntry>) = entries.associate { (key, entry) ->
        key to ProviderEntry(key, key, null, mapOf(entry.id to entry))
    }

    @Test fun `fallback prefers effort metadata then alphabetical provider regardless of insertion order`() {
        val entries = arrayOf("z" to entry(300, listOf("high")), "a" to entry(100), "b" to entry(200, listOf("low")))
        for (order in listOf(entries, entries.reversedArray())) {
            val enriched = ModelCatalog(registry(*order)).enrich(model)
            assertEquals(200, enriched.contextWindow)
            assertEquals(listOf("low"), enriched.reasoningEffortValues)
        }
        assertEquals(100, ModelCatalog(registry("z" to entry(300), "a" to entry(100))).enrich(model).contextWindow)
    }

    @Test fun `mapped provider priority outranks richer fallback and secondary mapped provider`() {
        val catalog = ModelCatalog(registry(
            "a" to entry(999, listOf("high")), "google-vertex" to entry(200), "google" to entry(100),
        ))
        assertEquals(100, catalog.enrich(model.copy(provider = "Google")).contextWindow)
        val vertexOnly = ModelCatalog(registry("google-vertex" to entry(200)))
        assertEquals(200, vertexOnly.enrich(model.copy(provider = "Google")).contextWindow)
    }

    @Test fun `missing models and missing fields preserve caller data`() {
        val original = model.copy(contextWindow = 42, supportsReasoning = true, declaresNoEffortTiers = true)
        assertSame(original, ModelCatalog(emptyMap()).enrich(original))
        assertEquals(original, ModelCatalog(registry("a" to entry())).enrich(original))
        val affirmative = entry().copy(declaresNoEffortTiers = true, reasoning = false)
        val enriched = ModelCatalog(registry("a" to affirmative)).enrich(model)
        assertEquals(true, enriched.declaresNoEffortTiers)
        assertEquals(false, enriched.supportsReasoning)
    }

    private fun endpoint(id: String, api: String, model: ModelDevEntry = entry()) =
        ProviderEntry(id, null, api, mapOf(model.id to model))

    @Test fun `endpoint spellings preserve registry priority rather than preferring exact spelling`() {
        val plain = endpoint("plain", "https://example.test")
        val versioned = endpoint("versioned", "https://example.test/v1/")
        for (providers in listOf(listOf(plain, versioned), listOf(versioned, plain))) {
            val catalog = ModelCatalog(providers.associateBy { it.id })
            for (url in listOf("https://example.test", "https://example.test/v1", "https://example.test/v1///")) {
                assertEquals(providers.first().id, catalog.modelsForBaseURL(url).single().provider)
            }
        }
    }

    @Test fun `exact path beats earlier host fallback and host matching is case insensitive`() {
        val catalog = ModelCatalog(linkedMapOf(
            "host" to endpoint("host", "https://example.test/other"),
            "exact" to endpoint("exact", "https://example.test/api"),
        ))
        assertEquals("exact", catalog.modelsForBaseURL("https://example.test/api").single().provider)
        assertEquals("host", catalog.modelsForBaseURL("https://EXAMPLE.test/unknown").single().provider)
        assertTrue(catalog.modelsForBaseURL("https://another.test/api").isEmpty())
        assertTrue(catalog.modelsForBaseURL("not a URL").isEmpty())
    }

    @Test fun `endpoint model conversion filters unsupported families and preserves capability declarations`() {
        val chat = entry(4096, listOf("high")).copy(
            name = "Chat", maxOutputTokens = 512, reasoning = true,
            interleavedField = "thought", inputModalities = listOf("text", "image"),
            outputModalities = listOf("text"), declaresNoEffortTiers = true,
        )
        val provider = ProviderEntry("p", "Display", "https://example.test", linkedMapOf(
            "chat" to chat,
            "embed" to chat.copy(id = "embed", family = "Text-Embedding"),
            "moderate" to chat.copy(id = "moderate", family = "Moderation"),
        ))
        val result = ModelCatalog(mapOf("p" to provider)).modelsForBaseURL("https://example.test").single()
        assertEquals(LLMModel(
            id = model.id, displayName = "Chat", provider = "Display", contextWindow = 4096,
            maxOutputTokens = 512, supportsReasoning = true, interleavedReasoningField = "thought",
            inputModalities = listOf("text", "image"), outputModalities = listOf("text"),
            reasoningEffortValues = listOf("high"), declaresNoEffortTiers = true,
        ), result)
        val silent = ModelCatalog(mapOf("p" to endpoint("p", "https://example.test")))
            .modelsForBaseURL("https://example.test").single()
        assertNull(silent.declaresNoEffortTiers)
    }

    @Test fun `empty endpoint is skipped and duplicate endpoints keep the first provider`() {
        val catalog = ModelCatalog(linkedMapOf(
            "empty" to endpoint("empty", ""),
            "first" to endpoint("first", "https://example.test"),
            "last" to endpoint("last", "https://example.test"),
        ))
        assertTrue(catalog.modelsForBaseURL("").isEmpty())
        assertEquals("first", catalog.modelsForBaseURL("https://example.test").single().provider)
    }
}
