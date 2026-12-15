package com.usesenko.app.provider.openai

import com.usesenko.app.data.FastModePrefs
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.thinking.ThinkingRule
import com.usesenko.app.provider.thinking.ThinkingRuleResolver
import com.usesenko.app.provider.thinking.ThinkingWireFormat
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class OpenAIRequestEncoderTest {
    private val user = LLMMessage(LLMMessage.Role.USER, "hello")
    private val model = LLMModel("gpt-example", "Example", "test", supportsReasoning = true)
    private val tool = AgentToolDefinition("lookup", "Find a value", emptyMap())

    @After
    fun resetGlobals() {
        FastModePrefs.setCachedEnabledForTest(false)
        ThinkingRuleResolver.setAllCustomRules(emptyMap())
    }

    private fun provider(
        model: LLMModel = this.model,
        base: String = "https://api.openai.com/v1",
        azure: Boolean = false,
    ) = OpenAIProvider("key", model, base, isAzure = azure)

    private fun chat(
        provider: OpenAIProvider,
        tokens: Int = 100,
        level: ThinkingLevel = ThinkingLevel.OFF,
        messages: List<LLMMessage> = listOf(user),
        tools: List<AgentToolDefinition> = emptyList(),
    ) = provider.buildRequestBody(messages, null, tokens, true, 0.25, emptyList(), tools, level)

    private fun responses(
        provider: OpenAIProvider,
        tokens: Int = 100,
        level: ThinkingLevel = ThinkingLevel.OFF,
        messages: List<LLMMessage> = listOf(user),
        system: String? = null,
        tools: List<AgentToolDefinition> = emptyList(),
    ) = provider.buildResponsesAPIBody(messages, system, tokens, true, tools = tools, thinkingLevel = level)

    @Test
    fun `endpoint tool envelopes and token fields stay distinct`() {
        val p = provider()
        val c = chat(p, tools = listOf(tool))
        val r = responses(p, tools = listOf(tool))
        assertEquals("lookup", c.getJSONArray("tools").getJSONObject(0).getJSONObject("function").getString("name"))
        assertEquals("lookup", r.getJSONArray("tools").getJSONObject(0).getString("name"))
        assertFalse(r.getJSONArray("tools").getJSONObject(0).has("function"))
        assertEquals("auto", c.getString("tool_choice"))
        assertEquals("auto", r.getString("tool_choice"))
        assertEquals(100, c.getInt("max_completion_tokens"))
        assertEquals(100, r.getInt("max_output_tokens"))
        assertTrue(c.getJSONObject("stream_options").getBoolean("include_usage"))
        assertFalse(r.has("stream_options"))
        assertEquals(0.25, c.getDouble("temperature"), 0.0)
        assertFalse(r.has("temperature"))
    }

    @Test
    fun `empty tools remain absent on both endpoints`() {
        val p = provider()
        for (body in listOf(chat(p), responses(p))) {
            assertFalse(body.has("tools"))
            assertFalse(body.has("tool_choice"))
        }
    }

    @Test
    fun `OpenRouter cache control follows model changes and stays Chat only`() {
        val p = provider(model.copy(id = "anthropic/claude-example"), "https://openrouter.ai/api/v1")
        val c = chat(p)
        assertEquals(100, c.getInt("max_tokens"))
        assertFalse(c.has("max_completion_tokens"))
        assertFalse(c.has("stream_options"))
        assertEquals("ephemeral", c.getJSONObject("cache_control").getString("type"))
        assertFalse(responses(p).has("cache_control"))
        p.model = model
        assertFalse(chat(p).has("cache_control"))
        assertFalse(chat(provider(model.copy(id = "anthropic/claude-example"))).has("cache_control"))
    }

    @Test
    fun `managed Chat clamps limits and omits automatic thinking`() {
        val p = OpenAIProvider.oauthOpenAICompat({ "token" }, model.copy(maxOutputTokens = 500), "https://managed.test/v1", true)
        assertEquals(1, chat(p, tokens = -5).getInt("max_completion_tokens"))
        val high = chat(p, tokens = 5000, level = ThinkingLevel.HIGH)
        assertEquals(500, high.getInt("max_completion_tokens"))
        assertFalse(high.has("reasoning_effort"))
        p.model = model
        assertEquals(4096, chat(p, tokens = 5000).getInt("max_completion_tokens"))
        assertEquals(100, chat(p).getInt("max_completion_tokens"))
    }

    @Test
    fun `ordinary Chat passes nonpositive limits while Responses omits them`() {
        val p = provider()
        for (tokens in listOf(-1, 0)) {
            assertEquals(tokens, chat(p, tokens).getInt("max_completion_tokens"))
            assertFalse(responses(p, tokens).has("max_output_tokens"))
        }
    }

    @Test
    fun `Codex reserves its body while compatible OAuth permits overrides`() {
        val extras = mapOf("model" to "wrong", "stream" to false, "custom" to null, "max_output_tokens" to 123)
        val codex = OpenAIProvider(oauthTokenProvider = { "token" }, model = model).also { it.chatExtraBody = extras }
        val compat = OpenAIProvider.oauthOpenAICompat({ "token" }, model, "https://relay.test/v1")
            .also { it.chatExtraBody = extras }
        for (body in listOf(chat(codex), responses(codex))) {
            assertTrue(body.getBoolean("stream"))
            assertFalse(body.has("custom"))
            assertFalse(body.has("max_output_tokens"))
            assertEquals(model.id, body.getString("model"))
        }
        for (body in listOf(chat(compat), responses(compat))) {
            assertFalse(body.getBoolean("stream"))
            assertTrue(body.has("custom"))
            assertTrue(body.isNull("custom"))
            assertEquals(123, body.getInt("max_output_tokens"))
            assertEquals(model.id, body.getString("model"))
        }
    }

    @Test
    fun `OAuth Responses retains encrypted content and low fallback without token limit`() {
        val providers = listOf(
            OpenAIProvider(oauthTokenProvider = { "token" }, model = model),
            OpenAIProvider.oauthOpenAICompat({ "token" }, model, "https://relay.test/v1"),
            OpenAIProvider.oauthOpenAICompat({ "token" }, model, "https://relay.test/v1", true),
        )
        for (p in providers) {
            val body = responses(p)
            assertEquals("reasoning.encrypted_content", body.getJSONArray("include").getString(0))
            assertEquals("low", body.getJSONObject("reasoning").getString("effort"))
            assertEquals("auto", body.getJSONObject("reasoning").getString("summary"))
            assertFalse(body.has("max_output_tokens"))
            assertFalse(body.getBoolean("store"))
            assertTrue(body.getBoolean("parallel_tool_calls"))
        }
        assertFalse(responses(provider()).has("include"))
    }

    @Test
    fun `Mistral suppresses reasoning before OAuth fallback`() {
        val p = OpenAIProvider.oauthOpenAICompat({ "token" }, model, "https://api.mistral.ai/v1")
        for (level in ThinkingLevel.entries) {
            assertFalse(responses(p, level = level).has("reasoning"))
            assertFalse(chat(p, level = level).has("reasoning_effort"))
            val history = listOf(LLMMessage(LLMMessage.Role.ASSISTANT, "answer", reasoningContent = "private"))
            assertFalse(chat(p, level = level, messages = history).getJSONArray("messages")
                .getJSONObject(0).has("reasoning_content"))
        }
    }

    @Test
    fun `explicit off tiers respect endpoint and model allowlists`() {
        assertEquals("none", responses(provider()).getJSONObject("reasoning").getString("effort"))
        val ark = provider(base = "https://ark.example/v1")
        assertEquals("minimal", responses(ark).getJSONObject("reasoning").getString("effort"))
        assertFalse(responses(ark).getJSONObject("reasoning").has("summary"))
        for (p in listOf(
            provider(azure = true),
            provider(base = "https://relay.test/v1"),
            provider(model.copy(supportsReasoning = false)),
            provider(model.copy(id = "MiMo-v2.5")),
            provider(model.copy(id = "Agnes-example")),
        )) assertFalse(responses(p).has("reasoning"))
    }

    @Test
    fun `Responses effort tiers reuse family clamp without clamping max`() {
        val expected = listOf("none", "low", "medium", "high", "xhigh", "max", "max")
        for ((index, level) in ThinkingLevel.entries.withIndex()) {
            assertEquals(expected[index], responses(provider(), level = level).getJSONObject("reasoning").getString("effort"))
        }
        for (id in listOf("MiMo-v2.5-pro", "Agnes-example")) {
            val p = provider(model.copy(id = id))
            assertEquals("high", responses(p, level = ThinkingLevel.XHIGH).getJSONObject("reasoning").getString("effort"))
            assertEquals("max", responses(p, level = ThinkingLevel.MAX).getJSONObject("reasoning").getString("effort"))
        }
    }

    @Test
    fun `request options follow mutable provider state and Fast Mode`() {
        val p = provider()
        assertFalse(responses(p).has("service_tier"))
        FastModePrefs.setCachedEnabledForTest(true)
        assertEquals("priority", responses(p).getString("service_tier"))
        assertFalse(chat(p).has("service_tier"))
        p.model = model.copy(id = "grok-example")
        assertFalse(responses(p).has("service_tier"))
        p.supportsPriorityProcessing = true
        assertEquals("priority", responses(p).getString("service_tier"))
        assertEquals("priority", chat(p).getString("service_tier"))
        p.chatExtraBody = mapOf("service_tier" to "custom")
        assertEquals("custom", responses(p).getString("service_tier"))
        p.chatExtraBody = emptyMap()
        FastModePrefs.setCachedEnabledForTest(false)
        assertFalse(chat(p).has("service_tier"))
        assertFalse(responses(p).has("service_tier"))
    }

    @Test
    fun `extra fields replace encoded history and tools without mutation or model redirection`() {
        val p = provider()
        val history = JSONArray().put("custom")
        val tools = JSONArray().put("external")
        val reasoning = JSONObject().put("effort", "custom")
        p.chatExtraBody = mapOf("model" to "wrong", "messages" to history, "input" to history,
            "tools" to tools, "reasoning" to reasoning, "nullable" to null)
        for (body in listOf(chat(p, tools = listOf(tool)), responses(p, tools = listOf(tool)))) {
            assertSame(history, body.get("messages"))
            assertSame(history, body.get("input"))
            assertSame(tools, body.get("tools"))
            assertSame(reasoning, body.get("reasoning"))
            assertTrue(body.has("nullable"))
            assertTrue(body.isNull("nullable"))
            assertEquals(model.id, body.getString("model"))
        }
        assertEquals(1, history.length())
        assertEquals("wrong", p.chatExtraBody["model"])
    }

    @Test
    fun `empty instructions are retained but null is absent`() {
        val p = provider()
        assertFalse(responses(p).has("instructions"))
        assertEquals("", responses(p, system = "").getString("instructions"))
    }

    @Test
    fun `cache key follows first nonempty user text and structured text wins`() {
        val p = provider()
        val expected = "senko-2cf24dba5fb0a30e26e83b2ac5b9e29e"
        assertEquals(expected, responses(p).getString("prompt_cache_key"))
        val structured = user.copy(content = "ignored", contentParts = listOf(
            AgentContentPart.Text("hel"), AgentContentPart.Text("lo")))
        val history = listOf(LLMMessage(LLMMessage.Role.ASSISTANT, "ignore"),
            user.copy(content = ""), structured, user.copy(content = "later"))
        assertEquals(expected, responses(p, messages = history).getString("prompt_cache_key"))
        val emptyParts = user.copy(contentParts = listOf(AgentContentPart.Text("")))
        assertEquals(expected, responses(p, messages = listOf(emptyParts)).getString("prompt_cache_key"))
    }

    @Test
    fun `textless requests receive distinct UUID cache keys`() {
        val p = provider()
        val first = responses(p, messages = emptyList()).getString("prompt_cache_key")
        val second = responses(p, messages = listOf(user.copy(content = ""))).getString("prompt_cache_key")
        assertNotEquals(first, second)
        java.util.UUID.fromString(first.removePrefix("senko-"))
        java.util.UUID.fromString(second.removePrefix("senko-"))
    }

    @Test
    fun `custom Chat rules remain live and extras retain final precedence`() {
        val p = provider().also { it.thinkingRuleInstanceId = "request-encoder-test" }
        assertEquals("high", chat(p, level = ThinkingLevel.HIGH).getString("reasoning_effort"))
        ThinkingRuleResolver.setCustomRules("request-encoder-test", listOf(ThinkingRule(
            kind = ThinkingRule.Kind.CUSTOM,
            scope = ThinkingRule.Scope.AllModels,
            wireFormat = ThinkingWireFormat.OmitEverything,
            label = "omit",
        )))
        assertFalse(chat(p, level = ThinkingLevel.HIGH).has("reasoning_effort"))
        p.chatExtraBody = mapOf("reasoning_effort" to "custom")
        assertEquals("custom", chat(p, level = ThinkingLevel.HIGH).getString("reasoning_effort"))
        assertEquals("high", responses(p, level = ThinkingLevel.HIGH).getJSONObject("reasoning").getString("effort"))
    }

    @Test
    fun `reasoning history follows changed model capability`() {
        val p = provider()
        val history = listOf(LLMMessage(LLMMessage.Role.ASSISTANT, "answer"))
        assertEquals("", chat(p, messages = history).getJSONArray("messages").getJSONObject(0).getString("reasoning_content"))
        p.model = model.copy(supportsReasoning = false)
        assertFalse(chat(p, level = ThinkingLevel.HIGH, messages = history).getJSONArray("messages")
            .getJSONObject(0).has("reasoning_content"))
    }

    @Test
    fun `endpoint history uses injected image encoders without platform codecs`() {
        val policy = OpenAIRequestPolicy(model.copy(inputModalities = listOf("image_input")),
            OpenAIRequestPolicy.Auth.API_KEY, false, false, false, false, null, emptyMap())
        val calls = mutableListOf<String>()
        val encoder = OpenAIRequestEncoder(policy,
            chatImageURL = { bytes, mime ->
                calls.add("chat:$mime:${bytes.single()}")
                "data:$mime;base64,AQ=="
            },
            responsesImage = { bytes, mime, placeholder ->
                calls.add("responses:$mime:${bytes.single()}:$placeholder")
                JSONObject().put("type", "input_image").put("image_url", "data:$mime;base64,AQ==")
            },
            applyChatThinking = { _, _, _ -> },
            reportRenamedIds = { fail("No duplicate IDs in this request") },
        )
        val input = OpenAIRequestInput(listOf(user, user.copy(content = "later")), null, 10, true,
            listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png", noVisionPlaceholder = "fallback")),
            emptyList(), ThinkingLevel.OFF)
        val chatHistory = encoder.chat(input, null).getJSONArray("messages")
        val responsesHistory = encoder.responses(input).getJSONArray("input")
        assertEquals(listOf("chat:image/png:1", "responses:image/png:1:fallback"), calls)
        assertEquals("hello", chatHistory.getJSONObject(0).getString("content"))
        assertEquals("hello", responsesHistory.getJSONObject(0).getString("content"))
        assertEquals("image_url", chatHistory.getJSONObject(1).getJSONArray("content").getJSONObject(0).getString("type"))
        assertEquals("input_image", responsesHistory.getJSONObject(1).getJSONArray("content").getJSONObject(1).getString("type"))
    }
}
