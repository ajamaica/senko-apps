package com.usesenko.app.provider.voice

import com.usesenko.app.data.model.*
import okhttp3.Request
import org.junit.Assert.*
import org.junit.Test

class VoiceProviderFactoryTest {
    private fun instance(type: ProviderType = ProviderType.openAI, url: String? = null, id: String = "test") =
        ProviderInstance(id, "Voice", type, ProviderCredential.apiKey, customBaseURL = url, createdAt = 0)
    private val vendors = listOf(
        "groq.com" to GroqVoiceProvider::class.java, "dashscope" to AlibabaVoiceProvider::class.java,
        "minimax" to MiniMaxVoiceProvider::class.java, "openspeech.bytedance" to DoubaoVoiceProvider::class.java,
        "volcano" to DoubaoVoiceProvider::class.java, "xfyun" to XunfeiVoiceProvider::class.java,
        "xiaomimimo" to MimoVoiceProvider::class.java, "elevenlabs" to ElevenLabsVoiceProvider::class.java,
        "tts.speech.microsoft.com" to AzureTTSVoiceProvider::class.java, "deepgram" to DeepgramVoiceProvider::class.java,
    )

    @Test fun compatibleTypesSelectEveryVendorAndForwardOriginalEndpoints() {
        for (type in listOf(ProviderType.openAI, ProviderType.openAIResponses)) for ((marker, expected) in vendors) {
            val url = " https://RELAY.example/Path/${marker.uppercase()}?Keep=Case "
            val provider = VoiceProviderFactory.make(instance(type, url), "app;key;secret")!!
            assertEquals(expected, provider.javaClass); assertEquals("test", provider.providerId)
            when (provider) {
                is DoubaoVoiceProvider -> assertEquals("https://openspeech.bytedance.com", provider.baseURL)
                is XunfeiVoiceProvider -> assertEquals("https://iat-api.xfyun.cn", provider.baseURL)
                else -> assertEquals(url, provider.baseURL)
            }
        }
    }
    @Test fun earlierVendorMarkersWinRegardlessOfTheirPositionInTheURL() {
        for (i in vendors.indices) for (j in i + 1 until vendors.size) {
            val url = "https://${vendors[j].first}.example/${vendors[i].first}"
            assertEquals(vendors[i].second, VoiceProviderFactory.make(instance(url = url), "app;key;secret")!!.javaClass)
        }
    }
    @Test fun incompleteXunfeiDoesNotFallThroughToLaterVendor() {
        assertNull(VoiceProviderFactory.make(instance(url = "https://xfyun.example/deepgram"), "app;key"))
        assertFalse(VoiceProviderFactory.supports(instance(url = "https://xfyun.example/deepgram"), "app;key"))
    }
    @Test fun nativeTypesTakePrecedenceOverCustomVendorMarkers() {
        val cases = mapOf(ProviderType.openRouter to OpenRouterVoiceProvider::class.java,
            ProviderType.xAI to XAIVoiceProvider::class.java, ProviderType.gemini to GeminiVoiceProvider::class.java)
        for ((type, expected) in cases) for ((marker, _) in vendors) {
            assertEquals(expected, VoiceProviderFactory.make(instance(type, "https://$marker"), null)!!.javaClass)
        }
    }
    @Test fun anthropicAcceptsOnlyMinimaxAndIgnoresOtherMarkerPriority() {
        assertTrue(VoiceProviderFactory.make(instance(ProviderType.anthropic, "https://groq.com/minimax"), null) is MiniMaxVoiceProvider)
        for (url in listOf(null, "", "https://anthropic.com", "https://groq.com")) {
            assertNull(VoiceProviderFactory.make(instance(ProviderType.anthropic, url), "key"))
        }
    }
    @Test fun unsupportedTypesStayUnsupportedWithAnyVendorOrCredential() {
        for (type in listOf(ProviderType.kimiCode, ProviderType.antigravity, ProviderType.unsupported)) for ((marker, _) in vendors) {
            assertNull(VoiceProviderFactory.make(instance(type, "https://$marker"), "app;key;secret"))
            assertFalse(VoiceProviderFactory.supports(instance(type, "https://$marker"), "app;key;secret"))
        }
    }
    @Test fun managedIdOverridesTypeEndpointCredentialsAndEnabledFlag() {
        for (type in ProviderType.entries) {
            val managed = instance(type, "https://xfyun.example", "senko-managed").copy(isEnabled = false)
            val provider = VoiceProviderFactory.make(managed, null)!!
            assertEquals("senko-managed", provider.providerId); assertEquals("", provider.baseURL); assertNull(provider.apiKey)
            assertFalse(provider.supportsVoiceInput); assertTrue(provider.supportsVoiceOutput)
            assertTrue(VoiceProviderFactory.supports(managed, null))
        }
    }
    @Test fun nullDefaultsAndExplicitEmptyEndpointsStayDistinct() {
        val defaults = mapOf(ProviderType.openAI to "https://api.openai.com", ProviderType.openAIResponses to "https://api.openai.com",
            ProviderType.openRouter to "https://openrouter.ai/api", ProviderType.xAI to "https://api.x.ai",
            ProviderType.gemini to "https://generativelanguage.googleapis.com/v1beta")
        for ((type, expected) in defaults) {
            assertEquals(expected, VoiceProviderFactory.make(instance(type), null)!!.baseURL)
            assertEquals("", VoiceProviderFactory.make(instance(type, ""), null)!!.baseURL)
        }
    }
    @Test fun azureRemovesOnlyOneExactTerminalCognitiveServicesSuffix() {
        val base = "https://eastasia.tts.speech.microsoft.com"
        val cases = mapOf("/cognitiveservices" to "", "/cognitiveservices/" to "/cognitiveservices/",
            "/CognitiveServices" to "/CognitiveServices", "/cognitiveservices/cognitiveservices" to "/cognitiveservices")
        for ((suffix, expected) in cases) assertEquals(base + expected, VoiceProviderFactory.make(instance(url = base + suffix), "key")!!.baseURL)
    }
    @Test fun compoundCredentialsDropEmptyPartsAndUseTheFirstThreeNonemptyValues() {
        val raw = "  app ; ; key ; \t ; secret ; ignored "
        assertEquals(listOf("app", "key", "secret", "ignored"), VoiceProviderFactory.splitCompound(raw))
        val provider = VoiceProviderFactory.make(instance(url = "https://xfyun.example"), raw)!!
        assertEquals("key", provider.apiKey)
        // Verify constructor wiring for the two private fields without invoking network or Android Base64.
        fun field(name: String): String = provider.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(provider) as String
        assertEquals("app", field("appId")); assertEquals("secret", field("apiSecret"))
    }
    @Test fun xunfeiRequiresThreeNonemptyParts() {
        for (key in listOf(null, "", "; ; ;", "app", "app;key", "app; ;key;")) {
            val instance = instance(url = "https://xfyun.example")
            assertNull(VoiceProviderFactory.make(instance, key)); assertFalse(VoiceProviderFactory.supports(instance, key))
        }
    }
    @Test fun ordinaryProvidersKeepNullBlankAndRawCredentialsWithoutNewGates() {
        for (key in listOf(null, "", " ", " raw;credential ")) for ((marker, _) in vendors.filter { it.first != "xfyun" }) {
            val provider = VoiceProviderFactory.make(instance(url = "https://$marker"), key)!!
            assertEquals(key, provider.apiKey); assertTrue(VoiceProviderFactory.supports(instance(url = "https://$marker"), key))
        }
    }
    @Test fun disabledAndOAuthInstancesAreClassifiedWithoutCredentialTypeGates() {
        val provider = instance(url = "https://relay.example").copy(isEnabled = false, credentialType = ProviderCredential.oauth)
        assertTrue(VoiceProviderFactory.supports(provider, null)); assertEquals(VoiceProvider::class.java, VoiceProviderFactory.make(provider, null)!!.javaClass)
    }
    @Test fun requestsReceiveTheSelectedVendorEndpointAndCredential() {
        val azure = VoiceProviderFactory.make(instance(url = "https://west.tts.speech.microsoft.com/cognitiveservices"), "test-key")!!
        val request = azure.buildVoiceOutputRequest(VoiceOutputRequest("hello"))
        assertEquals("https://west.tts.speech.microsoft.com/cognitiveservices/v1", request.url.toString())
        assertEquals("test-key", request.header("Ocp-Apim-Subscription-Key"))
        val doubao = VoiceProviderFactory.make(instance(url = "https://relay.example/volcano"), "doubao-key")!!
        val builder = Request.Builder().url(doubao.baseURL); doubao.applyVoiceAuth(builder)
        assertEquals("doubao-key", builder.build().header("X-Api-Key"))
    }
    @Test fun eligibilityDoesNotCrossTheConstructionBoundary() {
        var constructions = 0
        val routing = VoiceProviderRouting { create -> constructions++; create() }
        for ((marker, _) in vendors) {
            val p = instance(url = "https://$marker")
            assertTrue(routing.supports(p, "app;key;secret")); assertEquals(0, constructions)
        }
        val managed = instance(ProviderType.unsupported, id = "senko-managed")
        assertTrue(routing.supports(managed, null)); assertEquals(0, constructions)
        assertNotNull(routing.make(managed, null)); assertEquals(1, constructions)
        assertNull(routing.make(instance(ProviderType.unsupported), null)); assertEquals(1, constructions)
        assertNotNull(routing.make(instance(url = "https://volcano.example"), null)); assertEquals(2, constructions)
    }
    @Test fun makeCreatesFreshProvidersWhileSupportsAndMakeAgree() {
        for (type in ProviderType.entries) for (url in listOf(null, "", "https://xfyun.example", "https://minimax.example", "https://deepgram.example")) {
            for (key in listOf(null, "app;key", "app;key;secret")) {
                val p = instance(type, url)
                val first = VoiceProviderFactory.make(p, key); val second = VoiceProviderFactory.make(p, key)
                assertEquals(first != null, VoiceProviderFactory.supports(p, key))
                if (first != null) assertNotSame(first, second)
            }
        }
    }
}
