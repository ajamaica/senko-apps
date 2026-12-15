package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class OpenRouterCacheControlTest {

    private lateinit var server: MockWebServer

    @Before fun start() { server = MockWebServer().apply { start() } }
    @After fun stop() = server.shutdown()

    private val openRouterPath = "/openrouter.ai/api/v1"

    private fun body(path: String, modelId: String): JSONObject {
        repeat(4) {
            server.enqueue(MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"choices":[{"index":0,"message":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}"""))
        }
        val model = LLMModel(id = modelId, displayName = modelId, provider = "OpenRouter")
        val provider = OpenAIProvider(apiKey = "test-key", model = model, basePath = server.url(path).toString().trimEnd('/'))
        runBlocking {
            runCatching {
                provider.sendMessageClamped(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 1024, null,
                    emptyList(), emptyList(), ThinkingLevel.OFF)
            }
        }
        return JSONObject(server.takeRequest(5, TimeUnit.SECONDS)!!.body.readUtf8())
    }

    @Test
    fun `anthropic models on openrouter get one top-level ephemeral breakpoint`() {
        val cache = body(openRouterPath, "anthropic/claude-sonnet-4.5").getJSONObject("cache_control")
        assertEquals("ephemeral", cache.getString("type"))
    }

    @Test
    fun `other vendors on openrouter get none`() {
        assertFalse(body(openRouterPath, "openai/gpt-4o-mini").has("cache_control"))
    }

    @Test
    fun `anthropic ids on another relay get none`() {
        assertFalse(body("/api.example-relay.com/v1", "anthropic/claude-sonnet-4.5").has("cache_control"))
    }

    @Test
    fun `mistral never gets one`() {
        assertFalse(body("/mistral.ai/v1", "mistral-large-latest").has("cache_control"))
    }

    @Test
    fun `the vendor prefix is matched without regard to case`() {
        assertNotNull(body(openRouterPath, "Anthropic/Claude-Sonnet-4.5").optJSONObject("cache_control"))
    }
}
