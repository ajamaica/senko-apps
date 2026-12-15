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

class ResponsesApiFinishedTest {

    private lateinit var server: MockWebServer

    @Before fun start() { server = MockWebServer().apply { start() } }
    @After fun stop() = server.shutdown()

    private fun sse(events: List<Any>): String = events.joinToString("") { "data: $it\n\n" }

    private fun collect(vararg events: Any): List<LLMStreamChunk> {
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(sse(events.toList())))
        val provider = OpenAIProvider(apiKey = "test-key", model = LLMModel.gpt4oMini,
            basePath = server.url("/v1").toString().trimEnd('/'), useResponsesAPI = true)
        return runBlocking {
            provider.streamMessageClamped(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 256, null,
                emptyList(), emptyList(), ThinkingLevel.OFF).toList()
        }
    }

    private fun textDelta(text: String) = JSONObject().put("type", "response.output_text.delta").put("delta", text)
    private fun completed(output: JSONArray? = null) = JSONObject().put("type", "response.completed")
        .put("response", JSONObject().put("status", "completed").also { if (output != null) it.put("output", output) })

    private fun List<LLMStreamChunk>.text() = filterIsInstance<LLMStreamChunk.Text>().joinToString("") { it.text }
    private fun List<LLMStreamChunk>.finishes() = filterIsInstance<LLMStreamChunk.Finished>()

    @Test
    fun `a completed response ends the turn without a done sentinel`() {
        val chunks = collect(textDelta("complete reply"), completed())
        assertEquals("complete reply", chunks.text())
        assertEquals("stop", chunks.finishes().first().stopReason)
    }

    @Test
    fun `a trailing done sentinel does not finish twice`() {
        val chunks = collect(textDelta("complete reply"), completed(), "[DONE]")
        assertEquals(listOf("stop"), chunks.finishes().map { it.stopReason })
    }

    @Test
    fun `a function call turn finishes as tool use`() {
        val call = JSONObject().put("type", "response.output_item.done").put("item", JSONObject()
            .put("type", "function_call").put("call_id", "c1").put("name", "shell_execute").put("arguments", "{}"))
        val chunks = collect(call, completed(JSONArray().put(JSONObject().put("type", "function_call"))))
        assertEquals("tool_use", chunks.finishes().first().stopReason)
    }

    @Test
    fun `a stream cut before completion claims no stop reason`() {
        val chunks = collect(textDelta("partial reply "), textDelta("that got cut"))
        assertTrue(chunks.text().isNotEmpty())
        assertTrue(chunks.finishes().all { it.stopReason == null })
    }
}
