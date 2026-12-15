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
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class ResponsesIncompletePartialTest {

    private lateinit var server: MockWebServer

    @Before fun start() { server = MockWebServer().apply { start() } }
    @After fun stop() = server.shutdown()

    private fun collect(vararg events: JSONObject): List<LLMStreamChunk> {
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream")
            .setBody(events.joinToString("") { "data: $it\n\n" }))
        val provider = OpenAIProvider(apiKey = "test-key", model = LLMModel.gpt4oMini,
            basePath = server.url("/v1").toString().trimEnd('/'), useResponsesAPI = true)
        return runBlocking {
            provider.streamMessageClamped(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 256, null,
                emptyList(), emptyList(), ThinkingLevel.OFF).toList()
        }
    }

    private fun failureOf(vararg events: JSONObject): Throwable {
        try {
            collect(*events)
        } catch (error: Throwable) {
            return error
        }
        throw AssertionError("collecting the stream should have failed")
    }

    private fun incomplete(reason: String) = JSONObject()
        .put("type", "response.incomplete")
        .put("sequence_number", 10)
        .put("response", JSONObject()
            .put("status", "incomplete")
            .put("usage", JSONObject().put("input_tokens", 171671).put("output_tokens", 0).put("total_tokens", 171671))
            .put("incomplete_details", JSONObject().put("reason", reason)))

    private fun text(delta: String) = JSONObject().put("type", "response.output_text.delta").put("delta", delta)

    private fun List<LLMStreamChunk>.joined() = filterIsInstance<LLMStreamChunk.Text>().joinToString("") { it.text }
    private fun List<LLMStreamChunk>.finishes() = filterIsInstance<LLMStreamChunk.Finished>()

    @Test
    fun `partial text cut by the output limit is kept and finishes as length`() {
        val chunks = collect(text("Here is the first half of the ans"), incomplete("max_output_tokens"))
        assertEquals("Here is the first half of the ans", chunks.joined())
        assertEquals(listOf("length"), chunks.finishes().map { it.stopReason })
    }

    @Test
    fun `partial text stopped by the content filter also finishes as length`() {
        val chunks = collect(text("partial before filter"), incomplete("content_filter"))
        assertEquals("partial before filter", chunks.joined())
        assertEquals("length", chunks.finishes().first().stopReason)
    }

    @Test
    fun `whitespace-only output fails and points at the output budget`() {
        val error = failureOf(text(" "), incomplete("max_output_tokens"))
        val messages = generateSequence(error) { it.cause }.joinToString(" | ") { it.message.orEmpty() }
        assertTrue(messages, messages.contains("max_output_tokens"))
        assertTrue(messages, messages.contains("output budget") || messages.contains("Thinking"))
    }

    @Test
    fun `an incomplete response with no output fails`() {
        failureOf(incomplete("max_output_tokens"))
    }

    @Test
    fun `reasoning alone is not usable output`() {
        failureOf(
            JSONObject().put("type", "response.reasoning_summary_text.delta").put("delta", "thinking hard about it"),
            incomplete("max_output_tokens"),
        )
    }

    @Test
    fun `a completed response finishes as stop`() {
        val chunks = collect(text("full answer"), JSONObject().put("type", "response.completed")
            .put("response", JSONObject().put("status", "completed")))
        assertEquals("full answer", chunks.joined())
        assertEquals("stop", chunks.finishes().first().stopReason)
    }
}
