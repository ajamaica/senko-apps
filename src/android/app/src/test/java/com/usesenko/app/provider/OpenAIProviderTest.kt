package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class OpenAIProviderTest {

    private lateinit var server: MockWebServer
    private lateinit var provider: OpenAIProvider

    @Before fun start() {
        server = MockWebServer().apply { start() }
        provider = OpenAIProvider(apiKey = "test-key", model = LLMModel.gpt4oMini, basePath = server.url("/").toString().trimEnd('/'))
    }

    @After fun stop() = server.shutdown()

    // ---- fixtures ------------------------------------------------------------------------

    private fun user(text: String) = LLMMessage(LLMMessage.Role.USER, text)

    private fun usage(prompt: Int, completion: Int, cached: Int? = null) = JSONObject()
        .put("prompt_tokens", prompt).put("completion_tokens", completion)
        .also { u -> cached?.let { u.put("prompt_tokens_details", JSONObject().put("cached_tokens", it)) } }

    /** A Chat Completions (non-streaming) answer. */
    private fun completion(content: String?, finish: String? = "stop", usage: JSONObject = usage(0, 0)): JSONObject {
        val choices = JSONArray()
        if (content != null) choices.put(JSONObject().put("index", 0)
            .put("message", JSONObject().put("role", "assistant").put("content", content))
            .also { if (finish != null) it.put("finish_reason", finish) })
        return JSONObject().put("id", "c").put("object", "chat.completion").put("choices", choices).put("usage", usage)
    }

    /** The one-shot call streams, so a completion is served as one SSE event with `delta` in place of `message`. */
    private fun asStream(completion: JSONObject): String {
        val event = JSONObject(completion.toString())
        val choices = event.getJSONArray("choices")
        for (i in 0 until choices.length()) {
            val choice = choices.getJSONObject(i)
            choice.put("delta", (choice.remove("message") as? JSONObject) ?: JSONObject())
        }
        return "data: $event\n\ndata: [DONE]\n\n"
    }

    private fun enqueueCompletion(completion: JSONObject) =
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(asStream(completion)))

    private fun enqueueEvents(vararg events: Any) =
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(events.joinToString("") { "data: $it\n\n" }))

    private fun delta(content: String?, usage: JSONObject? = null) = JSONObject()
        .put("choices", JSONArray().put(JSONObject().put("index", 0).put("delta", JSONObject().also { d -> content?.let { d.put("content", it) } })))
        .also { e -> usage?.let { e.put("usage", it) } }

    private fun send(messages: List<LLMMessage> = listOf(user("Hi")), system: String? = null, maxTokens: Int = 1024, temperature: Double? = null): LLMResponse =
        runBlocking { provider.sendMessage(messages, system, maxTokens, temperature) }

    private fun stream(temperature: Double? = null): List<LLMStreamChunk> =
        runBlocking { provider.streamMessage(listOf(user("Hi")), null, 1024, temperature).toList() }

    private fun next(): RecordedRequest = server.takeRequest(5, TimeUnit.SECONDS)!!
    private fun RecordedRequest.json() = JSONObject(body.readUtf8())

    private fun sentBody(system: String? = null, maxTokens: Int = 1024, temperature: Double? = null): JSONObject {
        enqueueCompletion(completion("ok"))
        send(system = system, maxTokens = maxTokens, temperature = temperature)
        return next().json()
    }

    // ---- one-shot parsing ----------------------------------------------------------------

    @Test
    fun `a one-shot answer gives text, stop reason and usage`() {
        enqueueCompletion(completion("Hello from GPT!", usage = usage(10, 5)))
        val response = send()
        assertEquals("Hello from GPT!", response.text)
        assertEquals("stop", response.stopReason)
        assertEquals(10, response.usage!!.inputTokens)
        assertEquals(5, response.usage!!.outputTokens)
    }

    @Test
    fun `cached prompt tokens are split out of the input count`() {
        enqueueCompletion(completion("ok", usage = usage(100, 10, cached = 50)))
        val usage = send().usage!!
        assertEquals(50, usage.inputTokens)
        assertEquals(10, usage.outputTokens)
        assertEquals(50, usage.cacheReadInputTokens)
        assertNull(usage.cacheCreationInputTokens)
    }

    @Test
    fun `zero cached tokens report no cache read`() {
        enqueueCompletion(completion("ok", usage = usage(10, 5, cached = 0)))
        assertNull(send().usage!!.cacheReadInputTokens)
    }

    @Test
    fun `an answer without choices is a transient failure`() {
        enqueueCompletion(completion(null, usage = usage(5, 0)))
        val error = runCatching { send() }.exceptionOrNull()
        assertTrue("$error", error is LLMError.TransientError)
    }

    // ---- request construction ------------------------------------------------------------

    @Test
    fun `requests use bearer auth on the chat completions route`() {
        enqueueCompletion(completion("ok"))
        send()
        val request = next()
        assertEquals("/chat/completions", request.requestUrl!!.encodedPath)
        assertEquals("Bearer test-key", request.getHeader("Authorization"))
    }

    @Test
    fun `the system prompt leads the messages when given`() {
        val withSystem = sentBody(system = "You are helpful").getJSONArray("messages")
        assertEquals("system", withSystem.getJSONObject(0).getString("role"))
        assertEquals("You are helpful", withSystem.getJSONObject(0).getString("content"))
        assertEquals("user", withSystem.getJSONObject(1).getString("role"))

        val without = sentBody(system = null).getJSONArray("messages")
        assertEquals(1, without.length())
        assertEquals("user", without.getJSONObject(0).getString("role"))
    }

    @Test
    fun `temperature is sent only when given`() {
        assertEquals(0.8, sentBody(temperature = 0.8).getDouble("temperature"), 0.001)
        assertFalse(sentBody(temperature = null).has("temperature"))
    }

    @Test
    fun `max tokens use the completion tokens field`() {
        val body = sentBody(maxTokens = 2048)
        assertEquals(2048, body.getInt("max_completion_tokens"))
        assertFalse(body.has("max_tokens"))
    }

    @Test
    fun `one-shot and streamed calls both ask for a stream with usage`() {
        val oneShot = sentBody()
        enqueueEvents(delta("ok"), "[DONE]")
        stream()
        val streamed = next().json()
        for (body in listOf(oneShot, streamed)) {
            assertTrue(body.getBoolean("stream"))
            assertTrue(body.getJSONObject("stream_options").getBoolean("include_usage"))
        }
    }

    // ---- streaming -----------------------------------------------------------------------

    @Test
    fun `a stream yields start, text, one usage and a finish`() {
        enqueueEvents(delta("Hello"), delta(" world"), delta(null, usage(5, 2)), "[DONE]")
        val chunks = stream()
        assertTrue(LLMStreamChunk.Started in chunks)
        assertEquals(listOf("Hello", " world"), chunks.filterIsInstance<LLMStreamChunk.Text>().map { it.text })
        val usage = chunks.filterIsInstance<LLMStreamChunk.Usage>()
        assertEquals(1, usage.size)
        assertEquals(5, usage.single().usage.inputTokens)
        assertEquals(2, usage.single().usage.outputTokens)
        assertTrue(chunks.any { it is LLMStreamChunk.Finished })
    }

    @Test
    fun `a streamed request keeps temperature`() {
        enqueueEvents(delta("ok"), "[DONE]")
        stream(temperature = 1.0)
        assertEquals(1.0, next().json().getDouble("temperature"), 0.001)
    }

    @Test
    fun `streamed usage reports cached tokens`() {
        enqueueEvents(delta("ok"), delta(null, usage(100, 10, cached = 50)), "[DONE]")
        val usage = stream().filterIsInstance<LLMStreamChunk.Usage>()
        assertEquals(1, usage.size)
        assertEquals(50, usage.single().usage.cacheReadInputTokens)
    }

    // ---- errors --------------------------------------------------------------------------

    private fun failureFor(status: Int, body: String): Throwable {
        server.enqueue(MockResponse().setResponseCode(status).setBody(body))
        return runCatching { send(listOf(user("test")), maxTokens = 100) }.exceptionOrNull()
            ?: throw AssertionError("status $status did not throw")
    }

    @Test
    fun `auth and rate failures map onto app errors`() {
        assertTrue(failureFor(401, "Unauthorized") is LLMError.InvalidApiKey)
        assertTrue(failureFor(403, "Forbidden") is LLMError.InvalidApiKey)
        assertTrue(failureFor(429, "Rate limited") is LLMError.RateLimited)
    }

    @Test
    fun `a bad request keeps the status and the server message`() {
        val body = JSONObject().put("error", JSONObject().put("message", "The model does not exist").put("type", "invalid_request_error"))
        val error = failureFor(400, body.toString())
        assertTrue("$error", error is LLMError.ProviderError)
        assertTrue(error.message!!, error.message!!.contains("400"))
        assertTrue(error.message!!, error.message!!.contains("The model does not exist"))
    }

    @Test
    fun `the provider is named OpenAI`() = assertEquals("OpenAI", provider.name)

    // ---- reasoning effort on the wire ----------------------------------------------------

    private fun effortSent(model: LLMModel): JSONObject {
        enqueueCompletion(completion("ok"))
        provider.model = model
        runBlocking { provider.sendMessageClamped(listOf(user("Hi")), null, 1024, null, emptyList(), emptyList(), ThinkingLevel.XHIGH) }
        return next().json()
    }

    private fun reasoner(id: String, efforts: List<String>? = null) =
        LLMModel(id = id, displayName = id, provider = "CPA", supportsReasoning = true, reasoningEffortValues = efforts)

    @Test
    fun `xhigh lands on the nearest declared tier`() {
        assertEquals("high", effortSent(reasoner("glm-5.2", listOf("high", "max"))).getString("reasoning_effort"))
    }

    @Test
    fun `undeclared glm sends no effort`() {
        assertFalse(effortSent(reasoner("glm-4.5")).has("reasoning_effort"))
    }

    @Test
    fun `an unknown reasoner gets xhigh as asked`() {
        assertEquals("xhigh", effortSent(reasoner("hermes-4-405b")).getString("reasoning_effort"))
    }

    @Test
    fun `efforts clamp onto the declared list`() {
        val cases = listOf(
            Triple("xhigh", listOf("high", "max"), "high"),
            Triple("xhigh", listOf("low", "medium", "high"), "high"),
            Triple("xhigh", listOf("high", "xhigh"), "xhigh"),
            Triple("low", listOf("high", "max"), "high"),
            Triple("xhigh", null, "xhigh"),
            Triple("xhigh", emptyList(), "xhigh"),
        )
        for ((effort, declared, result) in cases) {
            assertEquals("$effort on $declared", result, provider.clampEffort(effort, declared))
        }
    }
}
