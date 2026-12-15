package com.usesenko.app.provider

import com.usesenko.app.data.model.*
import com.usesenko.app.provider.openai.OpenAIProvider
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.provider.gemini.GeminiProvider
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** Exercise the production request builders without involving network or response parsing. */
class ToolSchemaRequestTest {
    private val tool = AgentToolDefinition("lookup", "Find a value", linkedMapOf(
        "query" to AgentToolParam("string", "Search", listOf("a", "b")),
        "limit" to AgentToolParam("integer", "Count")), listOf("query"), listOf("limit", "query"))
    private val messages = listOf(LLMMessage(LLMMessage.Role.USER, "hi"))
    private val declaration = JSONObject("""{"name":"lookup","description":"Find a value","parameters":{"type":"object","properties":{"query":{"type":"string","description":"Search","enum":["a","b"]},"limit":{"type":"integer","description":"Count"}},"required":["query"]}}""")

    private fun openai(tools: List<AgentToolDefinition>, responses: Boolean): JSONObject {
        val provider = OpenAIProvider(apiKey = "test", model = LLMModel.gpt4oMini, useResponsesAPI = responses)
        return if (responses) provider.buildResponsesAPIBody(messages, null, 256, true, tools = tools)
        else provider.buildRequestBody(messages, null, 256, true, null, emptyList(), tools)
    }

    private fun other(tools: List<AgentToolDefinition>, gemini: Boolean): JSONObject {
        val provider: Any = if (gemini) GeminiProvider(apiKey = "test", model = LLMModel.gemini25Flash)
            else AnthropicProvider(apiKey = "test", model = LLMModel.claudeHaiku45)
        val args: Array<Any?> = if (gemini) arrayOf(messages, null, 256, null, emptyList<LLMMessage.ImagePart>(), tools, ThinkingLevel.OFF)
            else arrayOf(messages, null, 256, true, null, emptyList<LLMMessage.ImagePart>(), tools, ThinkingLevel.OFF)
        val method = provider.javaClass.declaredMethods.single { it.name == "buildRequestBody" }
        method.isAccessible = true
        return method.invoke(provider, *args) as JSONObject
    }

    @Test fun chatRequestUsesNestedFunctionDefinition() {
        val expected = JSONObject().put("type", "function").put("function", declaration)
        val body = openai(listOf(tool), false)
        assertTrue(JSONArray().put(expected).similar(body.getJSONArray("tools")))
    }

    @Test fun responsesRequestUsesFlatFunctionDefinition() {
        val expected = JSONObject(declaration.toString()).put("type", "function")
        val body = openai(listOf(tool), true)
        assertTrue(JSONArray().put(expected).similar(body.getJSONArray("tools")))
    }

    @Test fun anthropicStillAddsStreamingAndLastToolCacheMetadata() {
        val body = other(listOf(tool, tool.copy(name = "second")), false)
        val encoded = body.getJSONArray("tools")
        assertEquals("auto", body.getJSONObject("tool_choice").getString("type"))
        for (i in 0 until encoded.length()) {
            val actual = encoded.getJSONObject(i)
            assertTrue(actual.getBoolean("eager_input_streaming"))
            assertEquals(i == 1, actual.has("cache_control"))
            if (i == 1) assertEquals("ephemeral", actual.getJSONObject("cache_control").getString("type"))
            actual.remove("eager_input_streaming"); actual.remove("cache_control")
            val expected = JSONObject(declaration.toString()).put("name", if (i == 0) "lookup" else "second")
            expected.put("input_schema", expected.remove("parameters"))
            assertTrue(expected.similar(actual))
        }
    }

    @Test fun geminiRetainsOuterWrapperUppercaseSchemaAndOrdering() {
        val expected = JSONObject("""{"name":"lookup","description":"Find a value","parameters":{"type":"OBJECT","properties":{"query":{"type":"STRING","description":"Search","enum":["a","b"]},"limit":{"type":"INTEGER","description":"Count"}},"required":["query"],"propertyOrdering":["limit","query"]}}""")
        val body = other(listOf(tool), true)
        val wrapper = body.getJSONArray("tools").getJSONObject(0)
        assertEquals(setOf("function_declarations"), wrapper.keySet())
        assertTrue(JSONArray().put(expected).similar(wrapper.getJSONArray("function_declarations")))
    }

    @Test fun emptyToolsAreOmittedAcrossAllFourFormats() {
        val bodies = listOf(openai(emptyList(), false), openai(emptyList(), true), other(emptyList(), false), other(emptyList(), true))
        for (body in bodies) assertFalse(body.has("tools"))
    }
}
