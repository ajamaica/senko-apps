package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMStreamChunk
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenAIStreamEventsTest {
    private val chatTool = """{"choices":[{"delta":{"tool_calls":[{"id":"call","function":{"name":"lookup","arguments":"{\"x\":1}"}}]}}]}"""
    private val chatFinish = """{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"""
    private val added = """{"type":"response.output_item.added","item":{"type":"function_call","id":"fc_call","call_id":"call","name":"lookup"}}"""
    private val arguments = """{"type":"response.function_call_arguments.delta","item_id":"fc_call","delta":"{\"x\":1}"}"""
    private val complete = """{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":8,"output_tokens":2}}}"""
    private val incomplete = """{"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}"""
    private val text = """{"type":"response.output_text.delta","delta":"answer"}"""
    private val responses = OpenAIStreamEvents.Format.RESPONSES

    private class Result {
        val chunks = mutableListOf<LLMStreamChunk>()
        val logs = mutableListOf<Pair<OpenAIStreamEvents.Level, String>>()
        var error: Throwable? = null
        var reads = 0
        fun names() = chunks.map { it.javaClass.simpleName }
    }

    private fun read(
        vararg events: String,
        format: OpenAIStreamEvents.Format = OpenAIStreamEvents.Format.CHAT,
        raw: Boolean = false,
        inline: (Int, String) -> Throwable = { code, body -> LLMError.ProviderError("$code:$body") },
    ): Result = runBlocking {
        val result = Result()
        val iterator = events.iterator()
        val pump = OpenAIStreamEvents(format, { "test" }, inline, { result.chunks.add(it) },
            { level, message -> result.logs.add(level to message) })
        result.error = runCatching {
            pump.read {
                result.reads++
                if (iterator.hasNext()) iterator.next().let { if (raw) it else "data:$it" } else null
            }
        }.exceptionOrNull()
        result
    }

    @Test fun `SSE framing ignores metadata accepts optional space and skips malformed JSON`() {
        val result = read(": heartbeat", "event: message", "data:not-json",
            """data:{"choices":[{"delta":{"content":"a"}}]}""",
            """data: {"choices":[{"delta":{"content":"b"}}]}""", "data: [DONE]", raw = true)
        assertNull(result.error)
        assertEquals(listOf("a", "b"), result.chunks.filterIsInstance<LLMStreamChunk.Text>().map { it.text })
        assertTrue(result.logs.any { it.first == OpenAIStreamEvents.Level.WARNING && it.second.contains("SSE JSON parse failed") })
        assertTrue(result.logs.last().second.contains("events=2 contentLen=2"))
    }

    @Test fun `sentinel stops reading and emits Chat Finished before tool drain`() {
        val result = read(chatTool, chatFinish, "[DONE]", """{"choices":[{"delta":{"content":"ignored"}}]}""")
        assertNull(result.error)
        assertEquals(3, result.reads)
        assertEquals(listOf("Started", "ToolUseStart", "ToolInputDelta", "Finished", "ToolCallComplete"), result.names())
    }

    @Test fun `Chat EOF drains tools before emitting Finished`() {
        val result = read(chatTool, chatFinish)
        assertEquals(listOf("ToolCallComplete", "Finished"), result.names().takeLast(2))
        assertEquals("tool_calls", result.chunks.filterIsInstance<LLMStreamChunk.Finished>().single().stopReason)
    }

    @Test fun `truncated Chat drains tools without inventing a finish`() {
        val result = read(chatTool)
        assertNull(result.error)
        assertEquals("ToolCallComplete", result.names().last())
        assertTrue(result.chunks.none { it is LLMStreamChunk.Finished })
        assertTrue(result.logs.last().second.contains("WITHOUT finish_reason"))
    }

    @Test fun `Responses sentinel and EOF preserve distinct tool drain order`() {
        val sentinel = read(added, arguments, complete, "[DONE]", format = responses)
        val eof = read(added, arguments, complete, format = responses)
        assertEquals(listOf("Finished", "ToolCallComplete"), sentinel.names().takeLast(2))
        assertEquals(listOf("ToolCallComplete", "Finished"), eof.names().takeLast(2))
        assertEquals(1, sentinel.chunks.filterIsInstance<LLMStreamChunk.Finished>().size)
        assertEquals(1, eof.chunks.filterIsInstance<LLMStreamChunk.Finished>().size)
    }

    @Test fun `Responses incomplete with usable text stops and finishes length`() {
        val result = read(added, text, incomplete, complete, format = responses)
        assertNull(result.error)
        assertEquals(3, result.reads)
        assertEquals("length", result.chunks.filterIsInstance<LLMStreamChunk.Finished>().single().stopReason)
        assertTrue(result.chunks.none { it is LLMStreamChunk.Usage })
        assertEquals(listOf("ToolCallComplete", "Finished"), result.names().takeLast(2))
    }

    @Test fun `whitespace text and reasoning alone do not make incomplete output usable`() {
        for (event in listOf("""{"type":"response.output_text.delta","delta":" \n\t"}""",
            """{"type":"response.reasoning_text.delta","delta":"reasoning"}""")) {
            val result = read(event, incomplete, format = responses)
            assertTrue(result.error is LLMError.ProviderError)
            assertTrue(result.error!!.message.orEmpty().contains("Response ended incomplete"))
            assertTrue(result.chunks.none { it is LLMStreamChunk.Finished })
        }
    }

    @Test fun `mixed Chat envelope retains precedence in usable-output classification`() {
        val result = read("""{"type":"response.output_text.delta","delta":"visible","choices":[{"delta":{}}]}""",
            incomplete, format = responses)
        assertEquals("visible", result.chunks.filterIsInstance<LLMStreamChunk.Text>().single().text)
        assertTrue(result.error is LLMError.ProviderError)
    }

    @Test fun `Responses completion with absent response still emits nullable terminal reason`() {
        val result = read("""{"type":"response.completed"}""", format = responses)
        assertNull(result.error)
        assertEquals(LLMStreamChunk.Finished(null), result.chunks.last())
        assertTrue(result.logs.last().second.contains("stream complete"))
    }

    @Test fun `repeated completion updates final reason without duplicate terminal chunks`() {
        val result = read(complete, """{"type":"response.completed","response":{"status":"incomplete"}}""", format = responses)
        assertEquals("incomplete", result.chunks.filterIsInstance<LLMStreamChunk.Finished>().single().stopReason)
        assertEquals(1, result.logs.count { it.second.contains("[T321] Responses finish_reason=") })
    }

    @Test fun `endpoint usage conversion and counters remain distinct`() {
        val chat = read("""{"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":2,"prompt_tokens_details":{"cached_tokens":3}}}""",
            "[DONE]")
        val rsp = read(complete, format = responses)
        assertEquals(7, chat.chunks.filterIsInstance<LLMStreamChunk.Usage>().single().usage.inputTokens)
        assertEquals(3, chat.chunks.filterIsInstance<LLMStreamChunk.Usage>().single().usage.cacheReadInputTokens)
        assertEquals(8, rsp.chunks.filterIsInstance<LLMStreamChunk.Usage>().single().usage.inputTokens)
        assertTrue(chat.logs.last().second.contains("sawUsage=true"))
        assertTrue(rsp.logs.last().second.contains("sawUsage=true"))
    }

    @Test fun `inline Chat errors use injected mapping before processing delta`() {
        var code: Int? = null
        var body: JSONObject? = null
        val result = read("""{"error":{"code":429,"message":"slow"},"choices":[{"delta":{"content":"ignored"}}]}""",
            inline = { value, raw -> code = value; body = JSONObject(raw); LLMError.RateLimited() })
        assertEquals(429, code)
        assertEquals("slow", body!!.getJSONObject("error").getString("message"))
        assertTrue(result.error is LLMError.RateLimited)
        assertEquals(listOf("Started"), result.names())
    }

    @Test fun `Responses does not consult Chat inline error mapper`() {
        val result = read("""{"error":{"code":429},"type":"response.output_text.delta","delta":"ok"}""", complete,
            format = responses, inline = { _, _ -> error("Must not map Chat error") })
        assertNull(result.error)
        assertEquals("ok", result.chunks.filterIsInstance<LLMStreamChunk.Text>().single().text)
    }

    @Test fun `Responses failures retain transient and permanent classes`() {
        for (code in listOf("server_error", "rate_limit_exceeded", "invalid_request")) {
            val result = read("""{"type":"response.failed","response":{"error":{"code":"$code","message":"detail"}}}""", format = responses)
            if (code == "invalid_request") assertTrue(result.error is LLMError.ProviderError)
            else assertTrue(result.error is LLMError.TransientError)
            assertTrue(result.error!!.message.orEmpty().contains("[$code] detail"))
        }
    }

    @Test fun `reasoning replay is emitted once before Chat terminal chunk`() {
        val result = read("""{"choices":[{"delta":{"reasoning_content":"why","content":"answer"},"finish_reason":"stop"}]}""", "[DONE]")
        assertEquals("why", result.chunks.filterIsInstance<LLMStreamChunk.ReasoningContent>().single().content)
        assertEquals(listOf("ReasoningContent", "Finished"), result.names().takeLast(2))
    }

    @Test fun `drained Responses tools warn without duplicate completion debug message`() {
        val result = read(added, arguments, format = responses)
        assertEquals(1, result.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().size)
        assertTrue(result.logs.any { it.second.contains("Stream ended mid-tool-call") })
        assertFalse(result.logs.any { it.first == OpenAIStreamEvents.Level.TOOL && it.second.startsWith("→ ToolCallComplete") })
    }

    @Test fun `wire counters count raw reasoning aliases and tool fragments`() {
        val result = read("""{"choices":[{"delta":{"content":"ab","reasoning_content":"123","reasoning":"45","tool_calls":[{}]}}]}""")
        assertTrue(result.logs.last().second.contains("events=1 contentLen=2 reasoningLen=5 toolCallEvents=1 sawUsage=false"))
    }

    @Test fun `reader failure propagates without draining unfinished tools`() = runBlocking {
        val chunks = mutableListOf<LLMStreamChunk>()
        val logs = mutableListOf<String>()
        var reads = 0
        val expected = java.io.IOException("read failed")
        val pump = OpenAIStreamEvents(OpenAIStreamEvents.Format.CHAT, { "test" }, { _, _ -> error("unused") },
            { chunks.add(it) }, { _, message -> logs.add(message) })
        val failure = runCatching { pump.read { if (reads++ == 0) "data:$chatTool" else throw expected } }.exceptionOrNull()
        assertSame(expected, failure)
        assertTrue(chunks.none { it is LLMStreamChunk.Finished || it is LLMStreamChunk.ToolCallComplete })
        assertTrue(logs.last().contains("events=1"))
    }
}
