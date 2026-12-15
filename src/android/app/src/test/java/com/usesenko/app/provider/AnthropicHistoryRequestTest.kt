package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.anthropic.AnthropicProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AnthropicHistoryRequestTest {
    private fun request(history: List<LLMMessage>, enhanced: Boolean = false): JSONArray {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setBody("""{"content":[{"type":"text","text":"ok"}],"stop_reason":"end_turn"}"""))
            val provider = AnthropicProvider("test", LLMModel.claudeHaiku45,
                basePath = server.url("/").toString().trimEnd('/'))
            provider.enhancedCache = enhanced
            runBlocking { provider.sendMessage(history, null, 1024) }
            return JSONObject(server.takeRequest().body.readUtf8()).getJSONArray("messages")
        } finally { server.shutdown() }
    }
    private fun user(text: String, vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.USER, text, contentParts = parts.toList())
    private fun assistant(text: String, vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.ASSISTANT, text, contentParts = parts.toList())
    private fun call(id: String) = AgentContentPart.ToolUse(id, "tool", JSONObject())
    private fun result(id: String) = AgentContentPart.ToolResult(id, "tool", "answer")
    private fun JSONArray.blocks(index: Int) = getJSONObject(index).getJSONArray("content")

    @Test fun requestDropsOrphansAndRetainsFallbackText() {
        val source = user("fallback", result("missing"))
        val messages = request(listOf(source))
        assertEquals("fallback", messages.getJSONObject(0).get("content"))
        assertEquals(1, source.contentParts.size)
    }

    @Test fun requestMatchesRawToolIdsThenSanitizesBothSides() {
        val messages = request(listOf(assistant("", call("a|b")),
            user("", result("a|b"), result("a-b"))))
        assertEquals("a-b", messages.blocks(0).getJSONObject(0).getString("id"))
        assertEquals(1, messages.blocks(1).length())
        assertEquals("a-b", messages.blocks(1).getJSONObject(0).getString("tool_use_id"))
    }

    @Test fun enhancedCacheMarksOnlyLastTwoUserTurns() {
        val messages = request(listOf(user("a"), assistant("b"), user("c"), assistant("d"), user("e")), true)
        assertFalse(messages.blocks(0).getJSONObject(0).has("cache_control"))
        for (index in listOf(2, 4)) assertEquals("1h",
            messages.blocks(index).getJSONObject(0).getJSONObject("cache_control").getString("ttl"))
    }

    @Test fun ordinaryCacheHasNoTtlAndSingleUserStringIsPreserved() {
        assertEquals("a", request(listOf(user("a"))).getJSONObject(0).get("content"))
        val cache = request(listOf(assistant("hello"), user("a"))).blocks(1).getJSONObject(0).getJSONObject("cache_control")
        assertEquals("ephemeral", cache.getString("type")); assertFalse(cache.has("ttl"))
    }

    @Test fun adjacentAssistantMessagesMergeTextBeforeToolCalls() {
        val messages = request(listOf(assistant("", call("a")), assistant("following")))
        assertEquals(1, messages.length())
        assertEquals("text", messages.blocks(0).getJSONObject(0).getString("type"))
        assertEquals("following", messages.blocks(0).getJSONObject(0).getString("text"))
        assertEquals("tool_use", messages.blocks(0).getJSONObject(1).getString("type"))
    }
}
