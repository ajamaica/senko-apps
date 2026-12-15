package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.anthropic.AnthropicProvider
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

class AnthropicProviderTest {

    private lateinit var server: MockWebServer
    private lateinit var provider: AnthropicProvider
    private val base get() = server.url("/").toString().trimEnd('/')

    @Before fun start() {
        server = MockWebServer().apply { start() }
        provider = AnthropicProvider("test-key", LLMModel.claudeHaiku45, base)
    }

    @After fun stop() = server.shutdown()

    // ---- fixtures ------------------------------------------------------------------------

    private val identifierMustNotBeRead: () -> String = { throw AssertionError("API-key mode must not read the OAuth identifier") }
    private val fixedIdentifier: () -> String = { "test identity" }

    private fun user(text: String) = LLMMessage(LLMMessage.Role.USER, text)
    private fun assistant(text: String) = LLMMessage(LLMMessage.Role.ASSISTANT, text)

    private fun usage(input: Int, output: Int, creation: Int? = null, read: Int? = null) = JSONObject()
        .put("input_tokens", input).put("output_tokens", output)
        .also { u -> creation?.let { u.put("cache_creation_input_tokens", it) }; read?.let { u.put("cache_read_input_tokens", it) } }

    private fun answer(texts: List<String> = emptyList(), stop: String? = null, usage: JSONObject = usage(0, 0)) = JSONObject()
        .put("content", JSONArray().apply { texts.forEach { put(JSONObject().put("type", "text").put("text", it)) } })
        .put("usage", usage)
        .also { if (stop != null) it.put("stop_reason", stop) }

    private fun enqueue(body: JSONObject) = server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody(body.toString()))

    private fun enqueueStream(vararg lines: String) =
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(lines.joinToString("\n") + "\n"))

    private fun data(event: JSONObject) = "data: $event\n"

    private fun send(
        messages: List<LLMMessage> = listOf(user("Hi")),
        system: String? = null,
        maxTokens: Int = 1024,
        temperature: Double? = null,
        level: ThinkingLevel = ThinkingLevel.OFF,
        on: AnthropicProvider = provider,
    ): LLMResponse = runBlocking { on.sendMessage(messages, system, maxTokens, temperature, thinkingLevel = level) }

    private fun next(): RecordedRequest = server.takeRequest(5, TimeUnit.SECONDS)!!
    private fun RecordedRequest.json() = JSONObject(body.readUtf8())

    private fun sentBody(system: String? = null, maxTokens: Int = 1024, temperature: Double? = null,
                         messages: List<LLMMessage> = listOf(user("Hi"))): JSONObject {
        enqueue(answer())
        send(messages, system, maxTokens, temperature)
        return next().json()
    }

    // ---- system prompt -------------------------------------------------------------------

    @Test
    fun `api-key mode resolves the system prompt without the OAuth identity`() {
        val apiKeyProvider = AnthropicProvider("test-key", LLMModel.claudeHaiku45, base, oauthIdentifierPrompt = identifierMustNotBeRead)
        assertNull(apiKeyProvider.resolveSystemPrompt(null))
        val blocks = apiKeyProvider.resolveSystemPrompt("Help with phone tasks")!!
        assertEquals("Help with phone tasks", blocks.getJSONObject(0).getString("text"))
    }

    // ---- one-shot parsing ----------------------------------------------------------------

    @Test
    fun `a one-shot answer gives text, stop reason and usage`() {
        enqueue(answer(listOf("Hello from Claude!"), "end_turn", usage(10, 5)))
        val response = send()
        assertEquals("Hello from Claude!", response.text)
        assertEquals("end_turn", response.stopReason)
        assertEquals(10, response.usage!!.inputTokens)
        assertEquals(5, response.usage!!.outputTokens)
    }

    @Test
    fun `text blocks are joined`() {
        enqueue(answer(listOf("Hello ", "world!")))
        assertEquals("Hello world!", send().text)
    }

    @Test
    fun `cache counts are reported when present and dropped when zero`() {
        enqueue(answer(usage = usage(100, 20, creation = 50, read = 30)))
        val cached = send().usage!!
        assertEquals(50, cached.cacheCreationInputTokens)
        assertEquals(30, cached.cacheReadInputTokens)

        enqueue(answer(usage = usage(100, 20, creation = 0, read = 0)))
        val uncached = send().usage!!
        assertNull(uncached.cacheCreationInputTokens)
        assertNull(uncached.cacheReadInputTokens)
    }

    // ---- request construction ------------------------------------------------------------

    @Test
    fun `a custom base uses bearer auth on the messages route`() {
        enqueue(answer())
        send(system = "system", maxTokens = 100)
        val request = next()
        assertEquals("POST /v1/messages", "${request.method} ${request.requestUrl!!.encodedPath}")
        mapOf("Authorization" to "Bearer test-key", "anthropic-version" to "2023-06-01")
            .forEach { (name, value) -> assertEquals(name, value, request.getHeader(name)) }
    }

    @Test
    fun `the system prompt is sent as one block or not at all`() {
        val system = sentBody(system = "You are helpful").getJSONArray("system")
        assertEquals(1, system.length())
        assertEquals("You are helpful", system.getJSONObject(0).getString("text"))
        assertFalse(sentBody(system = null).has("system"))
    }

    @Test
    fun `temperature is sent only when given`() {
        assertEquals(0.7, sentBody(temperature = 0.7).getDouble("temperature"), 0.001)
        assertFalse(sentBody(temperature = null).has("temperature"))
    }

    @Test
    fun `model id and max tokens are sent`() {
        val body = sentBody(maxTokens = 2048)
        assertEquals("claude-haiku-4-5", body.getString("model"))
        assertEquals(2048, body.getInt("max_tokens"))
    }

    @Test
    fun `history roles are kept in order`() {
        val messages = sentBody(messages = listOf(user("hello"), assistant("hi"), user("bye"))).getJSONArray("messages")
        assertEquals(listOf("user", "assistant", "user"), List(3) { messages.getJSONObject(it).getString("role") })
    }

    // ---- streaming -----------------------------------------------------------------------

    private fun stream(temperature: Double? = null): List<LLMStreamChunk> =
        runBlocking { provider.streamMessage(listOf(user("Hi")), null, 1024, temperature).toList() }

    private fun messageStart(input: Int) = JSONObject().put("type", "message_start")
        .put("message", JSONObject().put("usage", JSONObject().put("input_tokens", input)))
    private fun textDelta(text: String) = JSONObject().put("type", "content_block_delta").put("index", 0)
        .put("delta", JSONObject().put("type", "text_delta").put("text", text))
    private fun messageDelta(stop: String, output: Int) = JSONObject().put("type", "message_delta")
        .put("delta", JSONObject().put("stop_reason", stop)).put("usage", JSONObject().put("output_tokens", output))

    @Test
    fun `a stream yields start, text, usage and one finish`() {
        enqueueStream(data(messageStart(5)), data(textDelta("Hello")), data(textDelta(" world")), data(messageDelta("end_turn", 3)))
        val chunks = stream()
        assertTrue(LLMStreamChunk.Started in chunks)
        assertEquals(listOf("Hello", " world"), chunks.filterIsInstance<LLMStreamChunk.Text>().map { it.text })
        val usage = chunks.filterIsInstance<LLMStreamChunk.Usage>()
        assertTrue("usage chunks: $usage", usage.size >= 2)
        assertEquals(5, usage[0].usage.inputTokens)
        assertEquals(3, usage[1].usage.outputTokens)
        assertEquals(listOf("end_turn"), chunks.filterIsInstance<LLMStreamChunk.Finished>().map { it.stopReason })
    }

    @Test
    fun `event names and comments in the stream are ignored`() {
        enqueueStream("event: message_start", data(messageStart(1)), ": comment line", "event: content_block_delta",
            data(textDelta("ok")), "event: message_delta", data(messageDelta("end_turn", 1)))
        assertEquals(listOf("ok"), stream().filterIsInstance<LLMStreamChunk.Text>().map { it.text })
    }

    @Test
    fun `a streamed request carries temperature and the stream flag`() {
        enqueueStream(data(messageStart(1)), data(messageDelta("end_turn", 1)))
        stream(temperature = 0.5)
        val body = next().json()
        assertEquals(0.5, body.getDouble("temperature"), 0.001)
        assertTrue(body.getBoolean("stream"))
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
        assertTrue(failureFor(429, "Too many requests") is LLMError.RateLimited)
    }

    @Test
    fun `a bad request keeps the error type and message`() {
        val body = JSONObject().put("type", "error")
            .put("error", JSONObject().put("type", "invalid_request_error").put("message", "max_tokens too large"))
        val error = failureFor(400, body.toString())
        assertTrue("$error", error is LLMError.ProviderError)
        assertTrue(error.message!!, error.message!!.contains("invalid_request_error"))
        assertTrue(error.message!!, error.message!!.contains("max_tokens too large"))
    }

    // ---- version rules -------------------------------------------------------------------

    @Test
    fun `newer claude generations reject temperature`() {
        val expected = mapOf(
            "claude-fable-5" to true, "claude-opus-5" to true, "claude-sonnet-5-20260301" to true,
            "claude-opus-4-8" to true, "claude-sonnet-4-6-thinking" to true, "anthropic/claude-opus-4.7" to true,
            "claude-3-5-sonnet" to false, "claude-3-haiku-20240307" to false, "gpt-4o" to false,
        )
        expected.forEach { (id, rejects) -> assertEquals(id, rejects, AnthropicProvider.modelRejectsTemperature(id)) }
    }

    @Test
    fun `adaptive thinking and thinking support follow the version`() {
        assertTrue(AnthropicProvider.modelUsesAdaptiveThinking("claude-fable-5"))
        assertTrue(AnthropicProvider.supportsThinking("claude-fable-5"))
        assertTrue(AnthropicProvider.supportsThinking("claude-opus-5"))
        assertFalse(AnthropicProvider.modelUsesAdaptiveThinking("claude-3-5-sonnet"))
        assertFalse(AnthropicProvider.supportsThinking("claude-3-5-sonnet"))
    }

    @Test
    fun `the provider is named Anthropic`() = assertEquals("Anthropic", provider.name)

    // ---- thinking budget and catalog -----------------------------------------------------

    @Test
    fun `thinking budgets stay below max tokens`() {
        for (level in listOf(ThinkingLevel.HIGH, ThinkingLevel.XHIGH, ThinkingLevel.MAX, ThinkingLevel.ULTRA)) {
            assertEquals("$level", 39_999, AnthropicProvider.thinkingBudget(40_000, level))
        }
        val roomy = mapOf(ThinkingLevel.OFF to 0, ThinkingLevel.LOW to 8192, ThinkingLevel.MEDIUM to 32768, ThinkingLevel.HIGH to 65536)
        roomy.forEach { (level, budget) -> assertEquals("$level", budget, AnthropicProvider.thinkingBudget(100_000, level)) }
    }

    @Test
    fun `opus 4 family declares max as its ceiling`() {
        for (id in listOf("claude-opus-4-8", "claude-opus-4-6", "claude-opus-4.7", "claude-opus-4-9-preview")) {
            assertEquals(id, ThinkingLevel.MAX, ThinkingLevelCatalog.declaredMaxLevel(id))
        }
        assertNull(ThinkingLevelCatalog.declaredMaxLevel("claude-3-5-sonnet"))
    }

    // ---- interleaved reasoning echo ------------------------------------------------------

    private val compatModel = LLMModel(id = "deepseek-v4-flash", displayName = "DeepSeek V4 Flash", provider = "Anthropic",
        supportsReasoning = true, interleavedReasoningField = "reasoning_content")

    private fun toolTurn(callId: String, tool: String, input: JSONObject, reasoning: String?, result: String) = listOf(
        LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.ToolUse(callId, tool, input)), reasoningContent = reasoning),
        LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(AgentContentPart.ToolResult(callId, tool, result))),
    )

    private val weatherHistory = listOf(user("what's the weather?")) +
        toolTurn("toolu_1", "get_weather", JSONObject().put("city", "SF"), "I should call the weather tool.", "sunny, 20C")

    /** The content blocks of the first assistant message the provider sent. */
    private fun firstAssistantContent(model: LLMModel, history: List<LLMMessage>): List<JSONObject> {
        enqueue(answer())
        send(history, maxTokens = 1024, level = ThinkingLevel.MEDIUM, on = AnthropicProvider("test-key", model, base))
        val messages = next().json().getJSONArray("messages")
        val assistantTurn = (0 until messages.length()).map(messages::getJSONObject).firstOrNull { it.getString("role") == "assistant" }
            ?: throw AssertionError("no assistant message in the request")
        val content = assistantTurn.getJSONArray("content")
        return List(content.length()) { content.getJSONObject(it) }
    }

    @Test
    fun `interleaved models get the captured reasoning before the tool call`() {
        val content = firstAssistantContent(compatModel, weatherHistory)
        assertEquals("thinking", content[0].getString("type"))
        assertEquals("I should call the weather tool.", content[0].getString("thinking"))
        assertTrue(content.any { it.getString("type") == "tool_use" })
    }

    @Test
    fun `a turn without reasoning gets an empty thinking placeholder`() {
        val history = listOf(user("hi")) + toolTurn("toolu_9", "noop", JSONObject(), null, "ok")
        val content = firstAssistantContent(compatModel, history)
        assertEquals("thinking", content[0].getString("type"))
        assertEquals("", content[0].getString("thinking"))
    }

    @Test
    fun `plain text turns echo reasoning before the text`() {
        val history = listOf(
            user("hi"),
            LLMMessage(LLMMessage.Role.ASSISTANT, "Hello there.", reasoningContent = "The user greeted me."),
            user("how are you?"),
        )
        val content = firstAssistantContent(compatModel, history)
        assertEquals("thinking", content[0].getString("type"))
        assertEquals("The user greeted me.", content[0].getString("thinking"))
        assertEquals("text", content[1].getString("type"))
        assertEquals("Hello there.", content[1].getString("text"))
    }

    @Test
    fun `models without an interleaved field echo no thinking`() {
        val plain = LLMModel(id = "claude-sonnet-5", displayName = "claude-sonnet-5", provider = "Anthropic", supportsReasoning = true)
        assertTrue(firstAssistantContent(plain, weatherHistory).none { it.getString("type") == "thinking" })
    }

    // ---- thinking display and OAuth betas ------------------------------------------------

    @Test
    fun `adaptive thinking asks for a summarized display`() {
        enqueue(answer())
        send(listOf(user("hi")), maxTokens = 4096, level = ThinkingLevel.MEDIUM, on = AnthropicProvider("test-key", LLMModel.claudeSonnet5, base))
        val thinking = next().json().getJSONObject("thinking")
        assertEquals("adaptive" to "summarized", thinking.getString("type") to thinking.getString("display"))
    }

    @Test
    fun `oauth betas include oauth and do not redact thinking`() {
        enqueue(answer())
        val oauth = AnthropicProvider("test-oauth-token", LLMModel.claudeSonnet5, base, isOAuth = true, oauthIdentifierPrompt = fixedIdentifier)
        send(listOf(user("hi")), maxTokens = 4096, level = ThinkingLevel.MEDIUM, on = oauth)
        val beta = next().getHeader("anthropic-beta").orEmpty()
        assertFalse(beta, beta.contains("redact-thinking"))
        assertTrue(beta, beta.contains("oauth-2025-04-20"))
    }
}
