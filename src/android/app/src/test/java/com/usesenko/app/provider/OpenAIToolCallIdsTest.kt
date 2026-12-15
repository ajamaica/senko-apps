package com.usesenko.app.provider

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.openai.OpenAIProvider
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OpenAIToolCallIdsTest {
    private fun request(ids: List<String>): JSONArray {
        val history = ids.flatMapIndexed { index, id ->
            listOf(
                LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(
                    AgentContentPart.ToolUse(id, "lookup", JSONObject().put("index", index)),
                )),
                LLMMessage(LLMMessage.Role.USER, "", contentParts = listOf(
                    AgentContentPart.ToolResult(id, "lookup", "result-$index"),
                )),
            )
        }
        return OpenAIProvider(
            apiKey = "test-key",
            model = LLMModel.gpt4oMini,
            basePath = "https://example.invalid/v1",
        ).buildRequestBody(history, null, 1024, false, null, emptyList())
            .getJSONArray("messages")
    }

    private fun calls(messages: JSONArray): List<String> = (0 until messages.length())
        .mapNotNull { messages.getJSONObject(it).optJSONArray("tool_calls") }
        .flatMap { array -> (0 until array.length()).map { array.getJSONObject(it).getString("id") } }

    private fun replies(messages: JSONArray): List<String> = (0 until messages.length())
        .map { messages.getJSONObject(it) }.filter { it.optString("role") == "tool" }
        .map { it.getString("tool_call_id") }

    @Test
    fun `generated suffix cannot claim another original call ID`() {
        val messages = request(listOf("x", "x", "x-2"))
        assertEquals(listOf("x", "x-3", "x-2"), calls(messages))
        assertEquals(calls(messages), replies(messages))
    }

    @Test
    fun `duplicate maximum length IDs remain within the request limit`() {
        val raw = "x".repeat(64)
        val messages = request(listOf(raw, raw))
        assertTrue(calls(messages).all { it.length <= 64 })
        assertEquals(listOf(raw, "x".repeat(62) + "-2"), calls(messages))
        assertEquals(calls(messages), replies(messages))
    }

    @Test
    fun `ordinary repeated IDs preserve suffix order and result payloads`() {
        val messages = request(listOf("x", "y", "x", "x"))
        assertEquals(listOf("x", "y", "x-2", "x-3"), calls(messages))
        assertEquals(calls(messages), replies(messages))
        for (index in 0..3) {
            assertEquals("result-$index", messages.getJSONObject(index * 2 + 1).getString("content"))
            val function = messages.getJSONObject(index * 2).getJSONArray("tool_calls")
                .getJSONObject(0).getJSONObject("function")
            assertEquals("lookup", function.getString("name"))
            assertEquals(index, JSONObject(function.getString("arguments")).getInt("index"))
        }
    }

    @Test
    fun `Responses IDs keep call half pairing when replayed through Chat`() {
        val messages = request(listOf("call_a|fc_first", "call_a|fc_second", "call_a-2|fc_third"))
        assertEquals(listOf("call_a", "call_a-3", "call_a-2"), calls(messages))
        assertEquals(calls(messages), replies(messages))
    }

    @Test
    fun `long IDs retain the existing deterministic hash and paired suffix`() {
        val raw = "x".repeat(65)
        val normalized = "call_9537c5fdf120482f7d58d25e9ed583f52c02b4e304ea814db1633ad5"
        val messages = request(listOf(raw, raw))
        assertEquals(listOf(normalized, "$normalized-2"), calls(messages))
        assertEquals(calls(messages), replies(messages))
    }
}
