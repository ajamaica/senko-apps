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
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class MistralReasoningFieldTest {

    private lateinit var server: MockWebServer

    @Before fun start() { server = MockWebServer().apply { start() } }
    @After fun stop() = server.shutdown()

    private val mistralLarge = LLMModel(id = "mistral-large-latest", displayName = "Mistral Large", provider = "CPA", supportsReasoning = true)

    private val history = listOf(
        LLMMessage(LLMMessage.Role.USER, "first question"),
        LLMMessage(LLMMessage.Role.ASSISTANT, "first answer", reasoningContent = "some captured chain of thought"),
        LLMMessage(LLMMessage.Role.USER, "second question"),
    )

    private fun echoesReasoning(path: String): Boolean {
        repeat(4) {
            server.enqueue(MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"choices":[{"index":0,"message":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}"""))
        }
        val provider = OpenAIProvider(apiKey = "test-key", model = mistralLarge, basePath = server.url(path).toString().trimEnd('/'))
        runBlocking {
            runCatching { provider.sendMessageClamped(history, null, 1024, null, emptyList(), emptyList(), ThinkingLevel.MEDIUM) }
        }
        val body = JSONObject(server.takeRequest(5, TimeUnit.SECONDS)!!.body.readUtf8())
        val messages = body.getJSONArray("messages")
        return (0 until messages.length()).any { messages.getJSONObject(it).has("reasoning_content") }
    }

    @Test fun `mistral endpoints never receive reasoning_content`() = assertEquals(false, echoesReasoning("/mistral.ai/v1"))

    @Test fun `mistral detection ignores case`() = assertEquals(false, echoesReasoning("/API.MISTRAL.AI/v1"))

    @Test fun `other endpoints still echo reasoning_content`() = assertEquals(true, echoesReasoning("/v1"))
}
