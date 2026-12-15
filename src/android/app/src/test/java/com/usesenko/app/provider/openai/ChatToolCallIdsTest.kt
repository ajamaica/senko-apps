package com.usesenko.app.provider.openai

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatToolCallIdsTest {
    private fun call(id: Any) = JSONObject().put("id", id).put("type", "function")
    private fun assistant(vararg calls: JSONObject) = JSONObject()
        .put("role", "assistant").put("tool_calls", JSONArray(calls.toList()))
    private fun reply(id: String) = JSONObject().put("role", "tool").put("tool_call_id", id)

    @Test
    fun `unmatched reply IDs cannot be captured by a generated suffix`() {
        val first = call("x")
        val second = call("x")
        val orphan = reply("x-2")
        val paired = reply("x")
        val messages = JSONArray(listOf(assistant(first), reply("x"), assistant(second), orphan, paired))
        assertEquals(1, ChatToolCallIds.deduplicate(messages))
        assertEquals("x-3", second.getString("id"))
        assertEquals("x-2", orphan.getString("tool_call_id"))
        assertEquals("x-3", paired.getString("tool_call_id"))
    }

    @Test
    fun `truncated suffixes reserve other raw and generated IDs`() {
        val firstRaw = "a".repeat(63) + "x"
        val secondRaw = "a".repeat(63) + "y"
        val calls = listOf(call(firstRaw), call(firstRaw), call(secondRaw), call(secondRaw),
            call("a".repeat(62) + "-2"))
        assertEquals(2, ChatToolCallIds.deduplicate(JSONArray(listOf(assistant(*calls.toTypedArray())))))
        assertEquals(listOf(firstRaw, "a".repeat(62) + "-3", secondRaw,
            "a".repeat(62) + "-4", "a".repeat(62) + "-2"), calls.map { it.getString("id") })
    }

    @Test
    fun `calls with extra fields remain calls and objects are preserved`() {
        val first = call("x").put("tool_call_id", "unrelated").put("vendor", JSONObject().put("flag", true))
        val second = JSONObject(first.toString())
        val response = reply("x").put("content", "answer").put("vendor", 7)
        val message = assistant(first, second).put("reasoning_content", "reasoning")
        val messages = JSONArray(listOf(message, response))
        assertEquals(1, ChatToolCallIds.deduplicate(messages))
        assertSame(message, messages.getJSONObject(0))
        assertSame(second, message.getJSONArray("tool_calls").getJSONObject(1))
        assertEquals("x-2", second.getString("id"))
        assertEquals("unrelated", second.getString("tool_call_id"))
        assertTrue(second.getJSONObject("vendor").getBoolean("flag"))
        assertEquals("reasoning", message.getString("reasoning_content"))
        assertEquals("x-2", response.getString("tool_call_id"))
        assertEquals("answer", response.getString("content"))
        assertEquals(7, response.getInt("vendor"))
    }

    @Test
    fun `malformed entries and empty IDs preserve the existing JSON coercion`() {
        val empty = call("")
        val first = call(4)
        val second = call(4)
        val message = JSONObject().put("role", "assistant")
            .put("tool_calls", JSONArray(listOf(JSONObject.NULL, 7, empty, first, second)))
        val missing = JSONObject().put("role", "tool")
        val messages = JSONArray(listOf(JSONObject.NULL, "ignored", JSONObject(), message, missing, reply("4")))
        assertEquals(1, ChatToolCallIds.deduplicate(messages))
        assertEquals("", empty.getString("id"))
        assertEquals(4, first.get("id"))
        assertEquals("4-2", second.getString("id"))
        assertEquals("4-2", messages.getJSONObject(5).getString("tool_call_id"))
        assertEquals(1, missing.length())
    }

    @Test
    fun `suffix truncation does not split surrogate pairs`() {
        val raw = "a".repeat(61) + "😀b"
        assertEquals(64, raw.length)
        val second = call(raw)
        ChatToolCallIds.deduplicate(JSONArray(listOf(assistant(call(raw), second))))
        assertEquals("a".repeat(61) + "-2", second.getString("id"))
    }

    @Test
    fun `normalization preserves the call half and existing SHA identifiers`() {
        assertEquals("", ChatToolCallIds.cap("|item"))
        assertEquals("call", ChatToolCallIds.cap("call|item|another"))
        assertEquals("x".repeat(64), ChatToolCallIds.cap("x".repeat(64) + "|item"))
        assertEquals("call_9537c5fdf120482f7d58d25e9ed583f52c02b4e304ea814db1633ad5",
            ChatToolCallIds.cap("x".repeat(65)))
    }

    @Test
    fun `a repaired history is stable when serialized again`() {
        val messages = JSONArray(listOf(assistant(call("x")), reply("x"),
            assistant(call("x")), reply("x"), assistant(call("x-2")), reply("x-2")))
        assertEquals(1, ChatToolCallIds.deduplicate(messages))
        val encoded = messages.toString()
        assertEquals(0, ChatToolCallIds.deduplicate(messages))
        assertEquals(encoded, messages.toString())
    }

    @Test
    fun `dense suffix namespace keeps later raw IDs intact`() {
        val second = call("x")
        val calls = listOf(call("x"), second) + (2..1000).map { call("x-$it") }
        assertEquals(1, ChatToolCallIds.deduplicate(JSONArray(listOf(assistant(*calls.toTypedArray())))))
        assertEquals("x-1001", second.getString("id"))
        assertEquals((2..1000).map { "x-$it" }, calls.drop(2).map { it.getString("id") })
    }
}
