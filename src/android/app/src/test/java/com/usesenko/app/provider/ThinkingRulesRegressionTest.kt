package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class ThinkingRulesRegressionTest {

    private lateinit var server: MockWebServer
    private var answer: String = CHAT_ANSWER

    @Before fun start() {
        server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) =
                MockResponse().setResponseCode(200).setHeader("Content-Type", "application/json").setBody(answer)
        }
        server.start()
    }

    @After fun stop() = server.shutdown()

    private companion object {
        const val CHAT_ANSWER = """{"id":"x","object":"chat.completion","choices":[{"index":0,"message":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}"""
        const val RESPONSES_ANSWER = """{"type":"response.completed","response":{"output":[],"status":"completed"}}"""
        val THINKING_KEYS = listOf("reasoning_effort", "reasoning", "thinking", "enable_thinking", "thinking_budget", "reasoningEffort", "thinkingConfig")
    }

    private fun model(id: String, reasoning: Boolean? = true, efforts: List<String>? = null, interleaved: String? = null) =
        LLMModel(id = id, displayName = id, provider = "TestProvider", supportsReasoning = reasoning,
            reasoningEffortValues = efforts, interleavedReasoningField = interleaved)

    private val plainHistory = listOf(LLMMessage(LLMMessage.Role.USER, "question"))
    private val reasoningHistory = listOf(
        LLMMessage(LLMMessage.Role.USER, "first question"),
        LLMMessage(LLMMessage.Role.ASSISTANT, "first answer", reasoningContent = "captured chain of thought"),
        LLMMessage(LLMMessage.Role.USER, "second question"),
    )

    private fun base(path: String = "/v1") = server.url(path).toString().trimEnd('/')
    private val mistral get() = base("/mistral.ai/v1")
    private val ark get() = base("/ark.volces.com/api/v3")
    private val venice get() = base("/api.venice.ai/api/v1")

    /** Sends one request through the real provider and returns the body the server saw first. */
    private fun capture(
        model: LLMModel,
        level: ThinkingLevel,
        basePath: String = base(),
        history: List<LLMMessage> = plainHistory,
        maxTokens: Int = 4096,
        responses: Boolean = false,
    ): JSONObject {
        while (server.takeRequest(0, TimeUnit.MILLISECONDS) != null) Unit
        val provider = OpenAIProvider(apiKey = "test-key", model = model, basePath = basePath, useResponsesAPI = responses)
        runBlocking {
            runCatching { provider.sendMessageClamped(history, null, maxTokens, null, emptyList(), emptyList(), level) }
        }
        val request = server.takeRequest(5, TimeUnit.SECONDS) ?: error("no request reached the server")
        return JSONObject(request.body.readUtf8())
    }

    private fun JSONObject.thinkingKeys() = THINKING_KEYS.filter(::has)

    private fun JSONObject.anyMessageHas(key: String): Boolean {
        val messages = getJSONArray("messages")
        return (0 until messages.length()).any { messages.getJSONObject(it).has(key) }
    }

    @Test
    fun `mistral gets no thinking control at any level`() {
        val mistralLarge = model("mistral-large-latest", efforts = listOf("low", "high"))
        for (level in listOf(ThinkingLevel.OFF, ThinkingLevel.LOW, ThinkingLevel.HIGH, ThinkingLevel.MAX)) {
            assertEquals("$level", emptyList<String>(), capture(mistralLarge, level, mistral).thinkingKeys())
        }
    }

    @Test
    fun `mistral on the responses path gets no reasoning object`() {
        answer = RESPONSES_ANSWER
        val mistralLarge = model("mistral-large-latest", efforts = listOf("low", "high"))
        for (level in listOf(ThinkingLevel.OFF, ThinkingLevel.HIGH)) {
            assertFalse("$level", capture(mistralLarge, level, mistral, responses = true).has("reasoning"))
        }
    }

    @Test
    fun `other responses endpoints still get a reasoning object`() {
        answer = RESPONSES_ANSWER
        val body = capture(model("gpt-5.3", efforts = listOf("low", "medium", "high")), ThinkingLevel.HIGH, responses = true)
        assertTrue(body.has("reasoning"))
    }

    @Test
    fun `mistral history drops reasoning_content`() {
        val body = capture(model("mistral-large-latest"), ThinkingLevel.MEDIUM, mistral, reasoningHistory)
        assertFalse(body.anyMessageHas("reasoning_content"))
    }

    @Test
    fun `venice never gets a root thinking key`() {
        val flash = model("deepseek-v4-flash", efforts = listOf("low", "high", "max"))
        for (level in listOf(ThinkingLevel.OFF, ThinkingLevel.HIGH)) {
            assertFalse("$level", capture(flash, level, venice).has("thinking"))
        }
    }

    @Test
    fun `a family without declared tiers sends nothing`() {
        assertEquals(emptyList<String>(), capture(model("glm-4.5-air", reasoning = null), ThinkingLevel.HIGH).thinkingKeys())
    }

    @Test
    fun `a declared-tier model gets a root reasoning_effort`() {
        val body = capture(model("glm-5.2", efforts = listOf("high", "max")), ThinkingLevel.HIGH)
        assertEquals("high", body.optString("reasoning_effort"))
    }

    @Test
    fun `a requested tier lands on the declared set`() {
        val effort = capture(model("glm-5.2", efforts = listOf("high", "max")), ThinkingLevel.XHIGH).optString("reasoning_effort")
        assertTrue("got '$effort'", effort == "high" || effort == "max")
    }

    @Test
    fun `ultra is never sent literally`() {
        val sol = model("gpt-5.6-sol", efforts = listOf("low", "medium", "high", "xhigh", "max"))
        assertNotEquals("ultra", capture(sol, ThinkingLevel.ULTRA).optString("reasoning_effort"))
    }

    @Test
    fun `off on mimo and agnes omits the effort`() {
        for (id in listOf("mimo-v2.5", "mimo-2.5", "agnes-1")) {
            assertFalse(id, capture(model(id), ThinkingLevel.OFF).has("reasoning_effort"))
        }
    }

    @Test
    fun `off on an unlisted custom base omits the effort`() {
        val relay = model("some-relay-model", efforts = listOf("low", "medium", "high"))
        assertFalse(capture(relay, ThinkingLevel.OFF).has("reasoning_effort"))
    }

    @Test
    fun `volcano ark sends minimal at off`() {
        assertEquals("minimal", capture(model("doubao-pro"), ThinkingLevel.OFF, ark).optString("reasoning_effort"))
    }

    @Test
    fun `deepseek v4 sends the switch and the tier as root siblings`() {
        val body = capture(model("deepseek-v4-pro", efforts = listOf("high", "max")), ThinkingLevel.HIGH)
        val thinking = body.getJSONObject("thinking")
        assertEquals("enabled", thinking.optString("type"))
        assertTrue(body.has("reasoning_effort"))
        assertFalse(thinking.has("reasoning_effort"))
    }

    @Test
    fun `deepseek v4 disables thinking explicitly at off`() {
        val body = capture(model("deepseek-v4-pro", efforts = listOf("high", "max")), ThinkingLevel.OFF)
        assertEquals("disabled", body.getJSONObject("thinking").optString("type"))
    }

    @Test
    fun `deepseek on ark uses only reasoning_effort`() {
        val body = capture(model("deepseek-v4-flash", efforts = listOf("low", "high", "max")), ThinkingLevel.HIGH, ark)
        assertFalse(body.has("thinking"))
        assertTrue(body.has("reasoning_effort"))
    }

    @Test
    fun `qwen sends the switch at the root and in extra_body`() {
        val body = capture(model("qwen3-32b"), ThinkingLevel.MEDIUM)
        assertTrue(body.has("enable_thinking"))
        assertTrue(body.getJSONObject("extra_body").has("enable_thinking"))
    }

    @Test
    fun `qwen budget stays strictly below max tokens`() {
        for (maxTokens in listOf(16384, 64000, 4096)) {
            val budget = capture(model("qwen3-32b"), ThinkingLevel.MAX, maxTokens = maxTokens).optInt("thinking_budget", 0)
            if (budget > 0) assertTrue("budget $budget for max $maxTokens", budget < maxTokens)
        }
    }

    @Test
    fun `qwen drops the budget when there is no room`() {
        val body = capture(model("qwen3-32b"), ThinkingLevel.MAX, maxTokens = 1)
        assertTrue(!body.has("thinking_budget") || body.optInt("thinking_budget") <= 0)
    }

    @Test
    fun `interleaved reasoning models echo reasoning_content`() {
        val flash = model("deepseek-v4-flash", efforts = listOf("low", "high", "max"), interleaved = "reasoning_content")
        assertTrue(capture(flash, ThinkingLevel.MEDIUM, history = reasoningHistory).anyMessageHas("reasoning_content"))
    }

    @Test
    fun `both mimo spellings stay below xhigh`() {
        for (id in listOf("mimo-2.5", "mimo-v2.5", "mimo-v2.5-pro")) {
            assertNotEquals(id, "xhigh", capture(model(id), ThinkingLevel.XHIGH).optString("reasoning_effort"))
        }
    }

    @Test
    fun `declared tiers set the selectable ceiling and options`() {
        val glm = model("glm-5.2", efforts = listOf("high", "max"))
        assertEquals(ThinkingLevel.MAX, glm.catalogMaxThinkingLevel)
        assertEquals(listOf(ThinkingLevel.HIGH, ThinkingLevel.MAX), glm.selectableThinkingLevels)
    }

    @Test
    fun `max reaches the wire as max`() {
        for (id in listOf("deepseek-v4-flash", "deepseek-v4-pro", "glm-5.2")) {
            val body = capture(model(id, efforts = listOf("high", "max")), ThinkingLevel.MAX)
            assertEquals(id, "max", body.optString("reasoning_effort"))
        }
    }

    @Test
    fun `a narrow declaration lowers the ceiling`() {
        val narrow = model("gpt-5.3", efforts = listOf("low", "high"))
        assertEquals(ThinkingLevel.HIGH, narrow.catalogMaxThinkingLevel)
        assertEquals("high", capture(narrow, ThinkingLevel.MAX).optString("reasoning_effort"))
    }

    @Test
    fun `undeclared models keep the id rule or default ceiling`() {
        assertEquals(ThinkingLevel.XHIGH, model("some-unknown-reasoner").catalogMaxThinkingLevel)
        assertEquals(ThinkingLevel.HIGH, model("mimo-v2.5").catalogMaxThinkingLevel)
        assertEquals(ThinkingLevel.OFF, model("gpt-4o", reasoning = false, efforts = listOf("high", "max")).catalogMaxThinkingLevel)
    }
}
