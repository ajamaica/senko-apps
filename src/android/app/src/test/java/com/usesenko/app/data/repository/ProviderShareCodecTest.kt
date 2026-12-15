package com.usesenko.app.data.repository

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelOverrides
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.ThinkingLevel
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ProviderShareCodecTest {
    private val instance = ProviderInstance("original", "Relay", ProviderType.openAI, ProviderCredential.apiKey)

    private fun document(extra: String = "") = ProviderShareCodec.decode(
        """{"providerType":"openAI","label":"Relay"$extra}"""
    )!!

    private fun models(json: String) = document(""","models":$json""").models(instance)

    @Test fun invalidEnvelopeDoesNotProduceAnImport() {
        for (text in listOf("", "garbage", "[]", "{}", """{"providerType":"future","label":"X"}""",
            """{"providerType":"openAI"}""", """{"providerType":"openAI","label":""}""")) {
            assertNull(text, ProviderShareCodec.decode(text))
        }
    }

    @Test fun allProviderAndCredentialNamesRemainPortable() {
        for (type in ProviderType.entries) for (credential in ProviderCredential.entries) {
            val original = instance.copy(providerType = type, credentialType = credential)
            val imported = ProviderShareCodec.decode(ProviderShareCodec.encode(original, emptyList()).toString())!!
                .instance("new", emptySet())
            assertEquals(type, imported.providerType)
            assertEquals(credential, imported.credentialType)
            assertEquals("new", imported.id)
        }
    }

    @Test fun unknownCredentialAndAbsentOptionsUseLegacyDefaults() {
        val value = document(""","credentialType":"future","ignored":true""").instance("new", emptySet())
        assertEquals(ProviderCredential.apiKey, value.credentialType)
        assertNull(value.customBaseURL)
        assertNull(value.customUserAgent)
        assertTrue(value.appendV1Suffix)
        assertFalse(value.useResponsesAPI)
        assertTrue(value.isEnabled)
    }

    @Test fun labelConflictsFillFirstAvailableSuffixWithoutTrimming() {
        val labels = setOf("Relay", "Relay (2)", "Relay (4)")
        assertEquals("Relay (3)", document().instance("new", labels).label)
        assertEquals("Relay", document().instance("new", setOf("relay")).label)
        val spaced = ProviderShareCodec.decode("""{"providerType":"openAI","label":" "}""")!!
        assertEquals(" ", spaced.instance("new", emptySet()).label)
    }

    @Test fun explicitConnectionOptionsSurviveTheShareFormat() {
        val original = instance.copy(customBaseURL = "https://relay.invalid/path/",
            customUserAgent = " Client/1 ", appendV1Suffix = false, useResponsesAPI = true)
        val wire = ProviderShareCodec.encode(original, emptyList())
        val imported = ProviderShareCodec.decode(wire.toString())!!.instance("new", emptySet())
        assertEquals(original.customBaseURL, imported.customBaseURL)
        assertEquals(original.customUserAgent, imported.customUserAgent)
        assertFalse(imported.appendV1Suffix)
        assertTrue(imported.useResponsesAPI)
    }

    @Test fun optionalExportFieldsStayAbsentAndWhitespaceImportStaysLiteral() {
        val wire = ProviderShareCodec.encode(instance.copy(customUserAgent = "  "), emptyList())
        for (key in listOf("customBaseURL", "customUserAgent", "appendV1Suffix", "useResponsesAPI",
            "apiKey", "manualOAuthToken", "oauthToken")) assertFalse(key, wire.has(key))
        val imported = document(""","customBaseURL":"","customUserAgent":"  """").instance("new", emptySet())
        assertNull(imported.customBaseURL)
        assertEquals("  ", imported.customUserAgent)
    }

    @Test fun credentialsDecodeOnlyWhenRequestedAndPreservePlainTextFallback() {
        val imported = document(""","apiKey":"fixture","oauthToken":"encoded","manualOAuthToken":"" """)
        val calls = mutableListOf<String>()
        assertEquals("fixture", imported.secret("apiKey") { calls += it; throw IllegalArgumentException() })
        assertEquals("decoded", imported.secret("oauthToken") { calls += it; "decoded" })
        assertNull(imported.secret("manualOAuthToken") { fail("empty credential"); it })
        assertNull(imported.secret("oauthEmail") { fail("absent credential"); it })
        assertEquals(listOf("fixture", "encoded"), calls)
    }

    @Test fun unicodeAndStructuredCredentialsUseTheSuppliedCodec() {
        val value = """{"access_token":"fake-雪","refresh_token":"fixture"}"""
        val encoded = java.util.Base64.getEncoder().encodeToString(value.toByteArray())
        val imported = document(""","oauthToken":"$encoded"""")
        assertEquals(value, imported.secret("oauthToken") { String(java.util.Base64.getDecoder().decode(it)) })
    }

    @Test fun absentEmptyOrNonArrayModelsRetainDefaultModels() {
        assertNull(document().models(instance))
        for (value in listOf("[]", "null", "{}", "false", "\"bad\"")) assertNull(models(value))
    }

    @Test fun nonemptyArrayWithOnlyMissingIdsClearsDefaultModels() {
        assertEquals(emptyList<ModelEntry>(), models("""[{},{"modelId":""}]"""))
    }

    @Test fun invalidModelShapeThrowsOnlyAtModelImportAfterSecretsCanBeRead() {
        val imported = document(""","apiKey":"fixture","models":[{"modelId":"ok"},17]""")
        assertEquals("fixture", imported.secret("apiKey") { it })
        assertEquals("Relay", imported.instance("new", emptySet()).label)
        assertThrows(JSONException::class.java) { imported.models(instance) }
    }

    @Test fun repeatedModelIdsAndDisplayNameDefaultsRetainOrderAndDistinctEntryIds() {
        val entries = models("""[{"modelId":"x"},{"modelId":""},{"modelId":"x","displayName":""}]""")!!
        assertEquals(listOf("x", "x"), entries.map { it.baseModel.id })
        assertEquals(listOf("x", ""), entries.map { it.baseModel.displayName })
        assertNotEquals(entries[0].uuid, entries[1].uuid)
        assertTrue(entries.all { it.providerInstanceId == "original" && it.baseModel.provider == "OpenAI" })
    }

    @Test fun numericAndBooleanCoercionDistinguishesMissingFromExplicitValues() {
        val entries = models("""[
            {"modelId":"a"},
            {"modelId":"b","contextWindow":"8192","maxOutputTokens":-1,"supportsReasoning":false},
            {"modelId":"c","contextWindow":0,"maxOutputTokens":"16","supportsReasoning":"true"},
            {"modelId":"d","contextWindow":"bad","supportsReasoning":null}
        ]""")!!.map { it.baseModel }
        assertNull(entries[0].supportsReasoning)
        assertEquals(8192, entries[1].contextWindow)
        assertNull(entries[1].maxOutputTokens)
        assertEquals(false, entries[1].supportsReasoning)
        assertNull(entries[2].contextWindow)
        assertEquals(16, entries[2].maxOutputTokens)
        assertEquals(true, entries[2].supportsReasoning)
        assertNull(entries[3].contextWindow)
        assertEquals(false, entries[3].supportsReasoning)
    }

    @Test fun baseCapabilitiesAndCompleteOverridesRoundTripIndependently() {
        val model = LLMModel("custom", "Base", "OpenAI", 8192, 1024, true, "reasoning_content",
            inputModalities = listOf("text", "IMAGE", "future"), outputModalities = listOf("audio"))
        val overrides = ModelOverrides("Edited", 512, 4096, false, listOf("pdf"), listOf("video"))
        val entry = ModelEntry(instance.id, model, overrides, isCustom = true, isHidden = true)
        val wire = ProviderShareCodec.encode(instance, listOf(entry))
        val imported = ProviderShareCodec.decode(wire.toString())!!.models(instance)!!.single()
        assertEquals(model, imported.baseModel)
        assertEquals(overrides, imported.overrides)
        assertTrue(imported.isCustom)
        assertTrue(imported.isHidden)
        val encoded = wire.getJSONArray("models").getJSONObject(0)
        assertEquals(133, encoded.getInt("modalityOverride"))
        assertEquals(264, encoded.getJSONObject("overrides").getInt("modalityOverride"))
    }

    @Test fun partialOverridesDoNotFillMissingValuesFromBaseModel() {
        val value = models("""[{"modelId":"x","contextWindow":8192,"supportsReasoning":true,
            "overrides":{"supportsReasoning":false,"displayName":"","maxOutputTokens":0}}]""")!!.single()
        assertEquals(ModelOverrides(supportsReasoning = false), value.overrides)
        assertEquals(8192, value.model.contextWindow)
        assertEquals(false, value.model.supportsReasoning)
    }

    @Test fun shareFormatRetainsItsExistingSubsetOfModelSettings() {
        val model = LLMModel("x", "X", "OpenAI", reasoningEffortValues = listOf("high"), declaresNoEffortTiers = false)
        val entry = ModelEntry(instance.id, model, ModelOverrides(maxThinkingLevel = ThinkingLevel.HIGH))
        val wire = ProviderShareCodec.encode(instance, listOf(entry)).getJSONArray("models").getJSONObject(0)
        assertFalse(wire.has("reasoningEffortValues"))
        assertFalse(wire.has("declaresNoEffortTiers"))
        assertEquals(0, wire.getJSONObject("overrides").length())
        assertFalse(wire.has("isCustom"))
        assertEquals(false, wire.getBoolean("isHidden"))
    }

    @Test fun allIosBitfieldsDecodeInStableDirectionOrder() {
        val inputOrder = listOf("text", "image", "pdf", "audio", "video")
        val outputOrder = listOf("text", "image", "audio", "video")
        val inputPowers = listOf(1, 4, 8, 16, 32)
        val outputPowers = listOf(2, 64, 128, 256)
        for (bits in 0..511) {
            val value = models("""[{"modelId":"x","modalityOverride":$bits,"overrides":{"modalityOverride":$bits}}]""")!!.single()
            val inputs = inputOrder.filterIndexed { index, _ -> bits and inputPowers[index] != 0 }.ifEmpty { null }
            val outputs = outputOrder.filterIndexed { index, _ -> bits and outputPowers[index] != 0 }.ifEmpty { null }
            assertEquals(inputs, value.baseModel.inputModalities)
            assertEquals(outputs, value.baseModel.outputModalities)
            assertEquals(inputs, value.overrides.inputModalities)
            assertEquals(outputs, value.overrides.outputModalities)
        }
    }

    @Test fun unknownBitPositionsAreIgnoredIncludingNegativeMasks() {
        assertNull(models("""[{"modelId":"x","modalityOverride":1024}]""")!!.single().baseModel.inputModalities)
        val all = models("""[{"modelId":"x","modalityOverride":-1}]""")!!.single().baseModel
        assertEquals(listOf("text", "image", "pdf", "audio", "video"), all.inputModalities)
        assertEquals(listOf("text", "image", "audio", "video"), all.outputModalities)
    }

    @Test fun anyNonemptyNativeDirectionSuppressesBothBitfieldDirections() {
        val values = models("""[
            {"modelId":"a","inputModalities":["IMAGE","IMAGE","future"],"modalityOverride":511},
            {"modelId":"b","outputModalities":["audio"],"modalityOverride":511}
        ]""")!!
        assertEquals(listOf("IMAGE", "IMAGE", "future"), values[0].baseModel.inputModalities)
        assertNull(values[0].baseModel.outputModalities)
        assertNull(values[1].baseModel.inputModalities)
        assertEquals(listOf("audio"), values[1].baseModel.outputModalities)
    }

    @Test fun emptyNativeListsUseBitfieldsAndNonStringElementsKeepOrgJsonCoercion() {
        val value = models("""[{"modelId":"a","inputModalities":[""],"outputModalities":[],"modalityOverride":9}]""")!!.single()
        assertEquals(listOf("text", "pdf"), value.baseModel.inputModalities)
        val array = JSONArray().put("").put(17).put(false).put(JSONObject.NULL)
        val model = JSONObject().put("modelId", "x").put("inputModalities", array)
        val imported = models(JSONArray().put(model).toString())!!.single()
        val expected = (0 until array.length()).map { array.optString(it) }.filter { it.isNotEmpty() }
        assertEquals(expected, imported.baseModel.inputModalities)
    }

    @Test fun exportKeepsNativeListsAndOnlyRecognizesBareCaseInsensitiveModalities() {
        val model = LLMModel("x", "X", "OpenAI", inputModalities = listOf("TEXT", "image_input", "future"),
            outputModalities = listOf("pdf", "Video", "Video"))
        val wire = ProviderShareCodec.encode(instance, listOf(ModelEntry(instance.id, model)))
            .getJSONArray("models").getJSONObject(0)
        assertEquals(257, wire.getInt("modalityOverride"))
        assertEquals(JSONArray(model.inputModalities).toString(), wire.getJSONArray("inputModalities").toString())
        assertEquals(JSONArray(model.outputModalities).toString(), wire.getJSONArray("outputModalities").toString())
    }
}
