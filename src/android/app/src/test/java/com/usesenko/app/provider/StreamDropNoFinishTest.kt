package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class StreamDropNoFinishTest {

    private lateinit var server: MockWebServer

    @Before fun start() { server = MockWebServer().apply { start() } }
    @After fun stop() = server.shutdown()

    private fun collect(vararg events: Any): List<LLMStreamChunk> {
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream")
            .setBody(events.joinToString("") { "data: $it\n\n" }))
        val provider = OpenAIProvider(apiKey = "test-key", model = LLMModel.gpt4oMini, basePath = server.url("/v1").toString().trimEnd('/'))
        return runBlocking {
            provider.streamMessageClamped(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 256, null,
                emptyList(), emptyList(), ThinkingLevel.OFF).toList()
        }
    }

    private fun choice(delta: JSONObject, finish: String? = null) = JSONObject().put("choices", JSONArray().put(
        JSONObject().put("index", 0).put("delta", delta).also { if (finish != null) it.put("finish_reason", finish) }))

    private fun content(text: String) = choice(JSONObject().put("content", text))

    @Test
    fun `a stream that drops mid-reply claims no stop reason`() {
        val chunks = collect(content("partial reply "), content("that got cut"))
        assertTrue(chunks.filterIsInstance<LLMStreamChunk.Text>().joinToString("") { it.text }.isNotEmpty())
        assertTrue(chunks.filterIsInstance<LLMStreamChunk.Finished>().all { it.stopReason == null })
    }

    @Test
    fun `a normal stream finishes with stop`() {
        val chunks = collect(content("complete reply"), choice(JSONObject(), "stop"), "[DONE]")
        assertEquals("stop", chunks.filterIsInstance<LLMStreamChunk.Finished>().first().stopReason)
    }
}
