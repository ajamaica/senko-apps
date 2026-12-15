package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.provider.gemini.GeminiProvider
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
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class GeminiProviderTest {

    private lateinit var server: MockWebServer
    private lateinit var provider: GeminiProvider

    @Before fun start() {
        server = MockWebServer().apply { start() }
        provider = GeminiProvider(apiKey = "test-key", model = LLMModel.gemini25Flash, basePath = server.url("/").toString().trimEnd('/'))
    }

    @After fun stop() = server.shutdown()

    // ---- fixtures ------------------------------------------------------------------------

    private fun user(text: String) = LLMMessage(LLMMessage.Role.USER, text)

    private fun candidate(texts: List<String>, finish: String? = null) = JSONObject()
        .put("content", JSONObject().put("role", "model").put("parts", JSONArray().apply { texts.forEach { put(JSONObject().put("text", it)) } }))
        .also { if (finish != null) it.put("finishReason", finish) }

    private fun answer(texts: List<String>, finish: String? = null, usage: Pair<Int, Int>? = null) = JSONObject()
        .put("candidates", JSONArray().put(candidate(texts, finish)))
        .also { body -> usage?.let { (prompt, out) -> body.put("usageMetadata", JSONObject().put("promptTokenCount", prompt).put("candidatesTokenCount", out)) } }

    private fun enqueueJson(body: JSONObject) =
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody(body.toString()))

    private fun enqueueStream(vararg events: JSONObject) =
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(events.joinToString("") { "data: $it\n\n" }))

    private fun send(messages: List<LLMMessage> = listOf(user("Hi")), system: String? = null, maxTokens: Int = 1024, temperature: Double? = null): LLMResponse =
        runBlocking { provider.sendMessage(messages, system, maxTokens, temperature) }

    private fun stream(messages: List<LLMMessage> = listOf(user("Hi")), maxTokens: Int = 1024, temperature: Double? = null): List<LLMStreamChunk> =
        runBlocking { provider.streamMessage(messages, null, maxTokens, temperature).toList() }

    private fun recorded(): RecordedRequest = server.takeRequest(5, TimeUnit.SECONDS)!!
    private fun RecordedRequest.json() = JSONObject(body.readUtf8())

    private fun sentBody(messages: List<LLMMessage> = listOf(user("test")), system: String? = null, maxTokens: Int = 1024, temperature: Double? = null): JSONObject {
        enqueueJson(answer(listOf("ok")))
        send(messages, system, maxTokens, temperature)
        return recorded().json()
    }

    // ---- one-shot parsing ----------------------------------------------------------------

    @Test
    fun `one-shot answers carry text, stop reason and usage`() {
        enqueueJson(answer(listOf("Hello from Gemini!"), "STOP", 8 to 4))
        val response = send()
        assertEquals("Hello from Gemini!", response.text)
        assertEquals("end_turn", response.stopReason)
        assertEquals(8, response.usage!!.inputTokens)
        assertEquals(4, response.usage!!.outputTokens)
    }

    @Test
    fun `finish reasons map onto stop reasons`() {
        mapOf("STOP" to "end_turn", "MAX_TOKENS" to "max_tokens", null to "end_turn").forEach { (finish, stop) ->
            enqueueJson(answer(listOf("x"), finish))
            assertEquals("$finish", stop, send().stopReason)
        }
    }

    @Test
    fun `several text parts are joined`() {
        enqueueJson(answer(listOf("Hello ", "world!")))
        assertEquals("Hello world!", send().text)
    }

    // ---- request construction ------------------------------------------------------------

    @Test
    fun `the key travels in a header, never in the url`() {
        enqueueJson(answer(listOf("ok")))
        send()
        val request = recorded()
        assertEquals("test-key", request.getHeader("x-goog-api-key"))
        assertFalse(request.path!!.contains("key="))
        assertTrue(request.path!!.contains("generateContent"))
    }

    @Test
    fun `assistant turns are sent with the model role`() {
        val body = sentBody(listOf(user("hello"), LLMMessage(LLMMessage.Role.ASSISTANT, "hi"), user("how are you")))
        val contents = body.getJSONArray("contents")
        assertEquals(listOf("user", "model", "user"), List(3) { contents.getJSONObject(it).getString("role") })
    }

    @Test
    fun `the system prompt becomes a system instruction`() {
        val body = sentBody(system = "Be concise")
        assertEquals("Be concise", body.getJSONObject("systemInstruction").getJSONArray("parts").getJSONObject(0).getString("text"))
        assertFalse(sentBody(system = null).has("systemInstruction"))
    }

    @Test
    fun `temperature and max tokens go in the generation config`() {
        val config = sentBody(temperature = 0.9, maxTokens = 100).getJSONObject("generationConfig")
        assertEquals(0.9, config.getDouble("temperature"), 0.001)
        assertEquals(100, config.getInt("maxOutputTokens"))
        assertFalse(sentBody(temperature = null).getJSONObject("generationConfig").has("temperature"))
    }

    @Test
    fun `an empty user text is never sent as an empty part`() {
        val parts = sentBody(listOf(user(""))).getJSONArray("contents").getJSONObject(0).getJSONArray("parts")
        assertTrue(parts.length() > 0)
        assertTrue(parts.getJSONObject(0).optString("text").isNotEmpty())
    }

    @Test
    fun `real user text is sent unchanged`() {
        val parts = sentBody(listOf(user("hello world"))).getJSONArray("contents").getJSONObject(0).getJSONArray("parts")
        assertEquals("hello world", parts.getJSONObject(0).getString("text"))
    }

    // ---- streaming -----------------------------------------------------------------------

    @Test
    fun `streamed text arrives in order`() {
        enqueueStream(answer(listOf("Hello")), answer(listOf(" world"), usage = 5 to 2))
        val chunks = stream()
        assertTrue(LLMStreamChunk.Started in chunks)
        assertEquals(listOf("Hello", " world"), chunks.filterIsInstance<LLMStreamChunk.Text>().map { it.text })
        assertTrue(chunks.any { it is LLMStreamChunk.Finished })
    }

    @Test
    fun `streamed finish reasons map onto exactly one finish`() {
        val cases = listOf(
            Triple(answer(listOf("Hi"), "STOP", 5 to 1), 1024, "end_turn"),
            Triple(answer(listOf("truncated"), "MAX_TOKENS"), 10, "max_tokens"),
            Triple(answer(listOf("ok")), 1024, "end_turn"),
        )
        for ((event, maxTokens, stop) in cases) {
            enqueueStream(event)
            val finishes = stream(maxTokens = maxTokens).filterIsInstance<LLMStreamChunk.Finished>()
            assertEquals(event.toString(), listOf(stop), finishes.map { it.stopReason })
        }
    }

    @Test
    fun `streaming uses the sse route and keeps temperature`() {
        enqueueStream(answer(listOf("ok"), "STOP"))
        stream(temperature = 0.3)
        val request = recorded()
        assertTrue(request.path!!, request.path!!.contains("streamGenerateContent") && request.path!!.contains("alt=sse"))
        assertEquals(0.3, request.json().getJSONObject("generationConfig").getDouble("temperature"), 0.001)
    }

    @Test
    fun `stream usage is reported once`() {
        enqueueStream(answer(listOf("ok"), usage = 10 to 3))
        val usage = stream().filterIsInstance<LLMStreamChunk.Usage>()
        assertEquals(1, usage.size)
        assertEquals(10, usage.single().usage.inputTokens)
        assertEquals(3, usage.single().usage.outputTokens)
    }

    // ---- errors --------------------------------------------------------------------------

    private fun failureFor(status: Int, body: String): Throwable {
        server.enqueue(MockResponse().setResponseCode(status).setBody(body))
        return runCatching { send(listOf(user("test")), maxTokens = 100) }.exceptionOrNull() ?: throw AssertionError("status $status did not throw")
    }

    @Test
    fun `http failures map onto app errors`() {
        assertTrue(failureFor(401, "Unauthorized") is LLMError.InvalidApiKey)
        assertTrue(failureFor(403, "Forbidden") is LLMError.InvalidApiKey)
        assertTrue(failureFor(429, "Rate limited") is LLMError.RateLimited)
        val serverError = failureFor(500, "Internal Server Error")
        assertTrue("$serverError", serverError is LLMError.TransientError)
        assertTrue(serverError.message!!.contains("500"))
    }

    @Test
    fun `the provider is named Google`() = assertEquals("Google", provider.name)
}
