package com.usesenko.app.provider

import com.usesenko.app.data.FastModePrefs
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.openai.OpenAIProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class XAIPriorityProcessingTest {

    @After fun resetFastMode() = FastModePrefs.setCachedEnabledForTest(false)

    private val grok = LLMModel(id = "grok-4", displayName = "Grok 4", provider = "xai")
    private val history = listOf(LLMMessage(LLMMessage.Role.USER, "hello"))

    private fun provider(eligible: Boolean, responses: Boolean = false) =
        OpenAIProvider(apiKey = "test-key", model = grok, basePath = "https://api.x.ai/v1", useResponsesAPI = responses)
            .apply { supportsPriorityProcessing = eligible }

    private fun OpenAIProvider.chatBody(fastMode: Boolean): JSONObject {
        FastModePrefs.setCachedEnabledForTest(fastMode)
        return buildRequestBody(history, null, 1024, false, null, emptyList())
    }

    private fun OpenAIProvider.responsesBody(fastMode: Boolean): JSONObject {
        FastModePrefs.setCachedEnabledForTest(fastMode)
        return buildResponsesAPIBody(history, null, 1024, false)
    }

    @Test
    fun `chat completions asks for priority only when eligible and fast mode is on`() {
        assertEquals("priority", provider(eligible = true).chatBody(fastMode = true).optString("service_tier"))
        assertFalse(provider(eligible = true).chatBody(fastMode = false).has("service_tier"))
        assertFalse(provider(eligible = false).chatBody(fastMode = true).has("service_tier"))
        assertFalse(provider(eligible = false).chatBody(fastMode = false).has("service_tier"))
    }

    @Test
    fun `responses api follows the same toggle`() {
        assertEquals("priority", provider(eligible = true, responses = true).responsesBody(fastMode = true).optString("service_tier"))
        assertFalse(provider(eligible = true, responses = true).responsesBody(fastMode = false).has("service_tier"))
    }

    @Test
    fun `fast mode is read for every request, not at construction`() {
        val shared = provider(eligible = true)
        assertFalse(shared.chatBody(fastMode = false).has("service_tier"))
        assertEquals("priority", shared.chatBody(fastMode = true).optString("service_tier"))
        assertFalse(shared.chatBody(fastMode = false).has("service_tier"))
    }
}
