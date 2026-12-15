package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMStreamChunk
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ChatStreamDecoderTest {
    private class Trace {
        val events = mutableListOf<ChatStreamDecoder.Event>()
        val decoder = ChatStreamDecoder { events.add(it); Unit }
        val chunks get() = events.mapNotNull { (it as? ChatStreamDecoder.Event.Chunk)?.value }
        suspend fun accept(json: String) = decoder.accept(JSONObject(json))
    }

    @Test fun `sentinel finishes before accumulated tools are completed`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"tool_calls":[{"index":2,"id":"x","function":{"name":"run","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}""")
        trace.decoder.finishSentinel()
        trace.decoder.finishInput()
        assertEquals(listOf("start", "input", "finished", "complete"), trace.chunks.map {
            when (it) {
                is LLMStreamChunk.ToolUseStart -> "start"
                is LLMStreamChunk.ToolInputDelta -> "input"
                is LLMStreamChunk.Finished -> "finished"
                is LLMStreamChunk.ToolCallComplete -> "complete"
                else -> error("Unexpected $it")
            }
        })
    }

    @Test fun `EOF drain precedes terminal emission when a finish reason exists`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"tool_calls":[{"id":"x","function":{"name":"run","arguments":"{"}}]},"finish_reason":"length"}]}""")
        trace.decoder.finishInput()
        trace.decoder.finishSentinel()
        val tail = trace.chunks.takeLast(2)
        assertEquals(0, (tail[0] as LLMStreamChunk.ToolCallComplete).args.length())
        assertEquals(LLMStreamChunk.Finished("length"), tail[1])
    }

    @Test fun `truncated input flushes visible prefix and tools without fabricating Finished`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"content":"<thi","tool_calls":[{"id":"x","function":{"name":"run"}}]}}]}""")
        trace.decoder.finishInput()
        assertTrue(trace.chunks.any { it == LLMStreamChunk.Text("<thi") })
        assertEquals(1, trace.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().size)
        assertTrue(trace.chunks.none { it is LLMStreamChunk.Finished || it is LLMStreamChunk.ReasoningContent })
    }

    @Test fun `reasoning absence differs from explicit empty or null fields`() = runBlocking {
        for (delta in listOf("{}", """{"reasoning_content":""}""", """{"reasoning":null}""")) {
            val trace = Trace()
            trace.accept("""{"choices":[{"delta":$delta}]}""")
            trace.decoder.finishSentinel()
            val blobs = trace.chunks.filterIsInstance<LLMStreamChunk.ReasoningContent>()
            assertEquals(if (delta == "{}") 0 else 1, blobs.size)
            if (blobs.isNotEmpty()) assertEquals("", blobs.single().content)
            assertEquals(LLMStreamChunk.Finished(null), trace.chunks.last())
        }
    }

    @Test fun `reasoning fallback and prefix thinking retain append order`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"reasoning_content":"a","reasoning":"ignored","content":"<think>b"}}]}""")
        trace.accept("""{"choices":[{"delta":{"reasoning_content":"","reasoning":"c","content":"</think>\nbody "}}]}""")
        trace.decoder.finishSentinel()
        trace.decoder.finishInput()
        assertEquals("abc", trace.chunks.filterIsInstance<LLMStreamChunk.ReasoningContent>().single().content)
        assertEquals("body", trace.chunks.filterIsInstance<LLMStreamChunk.Text>().joinToString("") { it.text })
        assertEquals(1, trace.events.count { it == ChatStreamDecoder.Event.FirstReasoning })
    }

    @Test fun `prefix-only reasoning persists without a raw reasoning field`() = runBlocking {
        val trace = Trace()
        for (part in listOf("<thi", "nk>thought</thi", "nk>\n\nanswer  ")) {
            trace.decoder.accept(JSONObject().put("choices", org.json.JSONArray().put(
                JSONObject().put("delta", JSONObject().put("content", part)))))
        }
        trace.decoder.finishSentinel()
        assertEquals("thought", trace.chunks.filterIsInstance<LLMStreamChunk.ReasoningContent>().single().content)
        assertEquals("answer", trace.chunks.filterIsInstance<LLMStreamChunk.Text>().joinToString("") { it.text })
        assertFalse(trace.events.contains(ChatStreamDecoder.Event.FirstReasoning))
    }

    @Test fun `tool fragments emit accumulated input before name arrives`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"tool_calls":[{"index":9,"function":{"arguments":"{\"x\":"}}]}}]}""")
        assertTrue(trace.chunks.isEmpty())
        trace.accept("""{"choices":[{"delta":{"tool_calls":[{"index":9,"id":"id"}]}}]}""")
        assertEquals(listOf(LLMStreamChunk.ToolInputDelta("id", """{"x":""")), trace.chunks)
        trace.accept("""{"choices":[{"delta":{"tool_calls":[{"index":9,"function":{"name":"run","arguments":"1}"}}]}}]}""")
        trace.decoder.finishInput()
        assertEquals(1, trace.chunks.filterIsInstance<LLMStreamChunk.ToolUseStart>().size)
        assertEquals(1, trace.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().args.getInt("x"))
    }

    @Test fun `tool completion order follows first index appearance`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"tool_calls":[
            {"index":8,"id":"eight","function":{"name":"run"}},
            {"index":-2,"id":"negative","function":{"name":"run"}},
            {"id":"zero","function":{"name":"run"}}]}}]}""")
        trace.decoder.finishInput()
        assertEquals(listOf("eight", "negative", "zero"),
            trace.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().map { it.id })
    }

    @Test fun `replaced IDs and names do not restart a tool index`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"tool_calls":[{"id":"old","function":{"name":"first","arguments":"{"}}]}}]}""")
        trace.accept("""{"choices":[{"delta":{"tool_calls":[{"id":"new","function":{"name":"last","arguments":"}"}}]}}]}""")
        trace.decoder.finishInput()
        assertEquals(listOf(LLMStreamChunk.ToolUseStart("old", "first")),
            trace.chunks.filterIsInstance<LLMStreamChunk.ToolUseStart>())
        assertEquals("new", trace.chunks.filterIsInstance<LLMStreamChunk.ToolInputDelta>().last().id)
        val result = trace.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single()
        assertEquals("new", result.id)
        assertEquals("last", result.name)
    }

    @Test fun `malformed later tool keeps emissions already delivered`() = runBlocking {
        val trace = Trace()
        try {
            trace.accept("""{"choices":[{"delta":{"content":"visible","tool_calls":[
                {"id":"x","function":{"name":"run","arguments":"{}"}},7]}}]}""")
            fail("Malformed tool should fail")
        } catch (_: JSONException) { }
        assertEquals(LLMStreamChunk.Text("visible"), trace.chunks[0])
        assertEquals(LLMStreamChunk.ToolUseStart("x", "run"), trace.chunks[1])
        assertEquals(LLMStreamChunk.ToolInputDelta("x", "{}"), trace.chunks[2])
    }

    @Test fun `malformed first choice fails and later choices are ignored`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"delta":{"content":"first"}},{"delta":{"content":"ignored"}}]}""")
        try {
            trace.accept("""{"choices":[null]}""")
            fail("Malformed choice should fail")
        } catch (_: JSONException) { }
        assertEquals(listOf(LLMStreamChunk.Text("first")), trace.chunks)
    }

    @Test fun `last nonempty finish reason and usage-only events are retained`() = runBlocking {
        val trace = Trace()
        trace.accept("""{"choices":[{"finish_reason":"length"}]}""")
        trace.accept("""{"choices":[{"finish_reason":""}]}""")
        trace.accept("""{"choices":[{"finish_reason":"stop"}],"usage":{"prompt_tokens":7}}""")
        trace.accept("""{"choices":[],"usage":{}}""")
        trace.decoder.finishSentinel()
        assertEquals(listOf(ChatStreamDecoder.Event.FinishReason("length", true, 0),
            ChatStreamDecoder.Event.FinishReason("stop", false, 0)),
            trace.events.filterIsInstance<ChatStreamDecoder.Event.FinishReason>())
        assertEquals(2, trace.events.filterIsInstance<ChatStreamDecoder.Event.Usage>().size)
        assertEquals(LLMStreamChunk.Finished("stop"), trace.chunks.last())
    }

    @Test fun `consumer cancellation stops emission in the middle of an event`() = runBlocking {
        val emitted = mutableListOf<ChatStreamDecoder.Event>()
        val decoder = ChatStreamDecoder {
            emitted.add(it)
            if (it is ChatStreamDecoder.Event.Chunk && it.value is LLMStreamChunk.ToolUseStart) {
                throw CancellationException("consumer stopped")
            }
        }
        try {
            decoder.accept(JSONObject("""{"choices":[{"delta":{"tool_calls":[
                {"id":"x","function":{"name":"run","arguments":"{}"}}]}}]}"""))
            fail("Cancellation should propagate")
        } catch (_: CancellationException) { }
        assertEquals(1, emitted.size)
    }
}
