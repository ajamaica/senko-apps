package com.usesenko.app.provider

import org.junit.Assert.*
import org.junit.Test

class ModelCatalogDecoderTest {
    private fun model(fields: String) = ModelCatalogDecoder.decode("""{"p":{"models":{"m":{$fields}}}}""")!!
        .getValue("p").models.getValue("m")

    @Test fun `invalid roots and roots without provider objects are unavailable`() {
        for (json in listOf("", "broken", "[]", "{}", """{"p":null,"q":3}""")) {
            assertNull(json, ModelCatalogDecoder.decode(json))
        }
        val registry = ModelCatalogDecoder.decode("""{"p":{},"skip":42}""")!!
        assertEquals(setOf("p"), registry.keys)
        assertTrue(registry.getValue("p").models.isEmpty())
    }

    @Test fun `provider and model identifiers come from map keys and malformed entries are skipped`() {
        val provider = ModelCatalogDecoder.decode("""{"p":{"id":"wrong","name":"Provider","api":"https://example.test/v1","models":{"m":{"id":"also-wrong"},"skip":false}}}""")!!.getValue("p")
        assertEquals("p", provider.id)
        assertEquals("Provider", provider.name)
        assertEquals("https://example.test/v1", provider.api)
        assertEquals(setOf("m"), provider.models.keys)
        assertEquals("m", provider.models.getValue("m").id)
    }

    @Test fun `effort declarations distinguish absent malformed empty and populated arrays`() {
        assertFalse(model("").declaresNoEffortTiers)
        assertFalse(model(""""reasoning_options":null""").declaresNoEffortTiers)
        assertFalse(model(""""reasoning_options":{}""").declaresNoEffortTiers)
        for (options in listOf("[]", """[{"type":"budget"}]""", """[{"type":"effort","values":[]}]""")) {
            val parsed = model(""""reasoning_options":$options""")
            assertTrue(parsed.declaresNoEffortTiers)
            assertNull(parsed.reasoningEffortValues)
        }
        val parsed = model(""""reasoning_options":[{"type":"effort"},{"type":"effort","values":["HIGH","","Low","HIGH"]}]""")
        assertFalse(parsed.declaresNoEffortTiers)
        assertEquals(listOf("high", "low", "high"), parsed.reasoningEffortValues)
    }

    @Test fun `first valid effort array wins even when empty`() {
        val parsed = model(""""reasoning_options":[{"type":"effort","values":[]},{"type":"effort","values":["high"]}]""")
        assertNull(parsed.reasoningEffortValues)
        assertTrue(parsed.declaresNoEffortTiers)
    }

    @Test fun `optional fields retain coercion and absence semantics`() {
        val parsed = model(""""name":123,"family":"","limit":{"context":"4096","output":-2},"reasoning":null,"modalities":{"input":["text","","image"],"output":[]},"release_date":"2026-01","cost":{"output":"1.25"}""")
        assertEquals("123", parsed.name)
        assertNull(parsed.family)
        assertEquals(4096, parsed.contextWindow)
        assertNull(parsed.maxOutputTokens)
        assertEquals(false, parsed.reasoning) // Present null differs from a missing declaration.
        assertNull(model("").reasoning)
        assertEquals(listOf("text", "image"), parsed.inputModalities)
        assertNull(parsed.outputModalities)
        assertEquals("2026-01", parsed.releaseDate)
        assertEquals(1.25, parsed.outputCost!!, 0.0)
        assertNull(model(""""cost":{"output":"invalid"}""").outputCost)
    }

    @Test fun `interleaved accepts true or a field object but not a boolean string`() {
        assertEquals("reasoning_content", model(""""interleaved":true""").interleavedField)
        assertEquals("custom", model(""""interleaved":{"field":"custom"}""").interleavedField)
        for (value in listOf("false", "\"true\"", "{}", "null")) {
            assertNull(model(""""interleaved":$value""").interleavedField)
        }
    }
}
