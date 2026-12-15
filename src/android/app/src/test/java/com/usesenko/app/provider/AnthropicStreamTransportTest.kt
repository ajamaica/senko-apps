package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.provider.anthropic.AnthropicProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class AnthropicStreamTransportTest {
    private fun collect(vararg lines: String): List<LLMStreamChunk> = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setBody(lines.joinToString("\n", postfix = "\n\n"))
                .setHeader("Content-Type", "text/event-stream"))
            AnthropicProvider("test", basePath = server.url("/").toString().trimEnd('/'))
                .streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hello")), null, 1024).toList()
        } finally {
            server.shutdown()
        }
    }

    @Test fun toolStreamRetainsOrderingArgumentsAndCacheUsage() {
        val events = collect(
            """data: {"type":"message_start","message":{"usage":{"input_tokens":8,"cache_creation_input_tokens":4,"cache_read_input_tokens":3}}}""",
            """data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"reason"}}""",
            """data: {"type":"content_block_start","content_block":{"type":"tool_use","id":"call","name":"run"}}""",
            """data: {"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{\"x\":"}}""",
            """data: {"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"1}"}}""",
            """data: {"type":"content_block_stop"}""",
            """data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":5}}""",
        )
        assertEquals(listOf("Started", "Usage", "ThinkingDelta", "ToolUseStart", "ToolInputDelta",
            "ToolInputDelta", "ToolCallComplete", "Usage", "Finished"), events.map { it::class.simpleName })
        val usage = (events[1] as LLMStreamChunk.Usage).usage
        assertEquals(8, usage.latestContextTokens)
        assertEquals(4, usage.cacheCreationInputTokens)
        assertEquals(3, usage.cacheReadInputTokens)
        val tool = events[6] as LLMStreamChunk.ToolCallComplete
        assertEquals("call", tool.id)
        assertEquals("run", tool.name)
        assertEquals(1, tool.args.getInt("x"))
        assertEquals("tool_use", (events.last() as LLMStreamChunk.Finished).stopReason)
    }

    @Test fun malformedAndNonDataLinesAreSkippedAndDoneEndsReading() {
        val events = collect(
            "event: content_block_delta", ": heartbeat", "data: broken", "data:{}",
            """data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"ok"}}""",
            "data: [DONE]",
            """data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"ignored"}}""",
        )
        assertEquals(listOf(LLMStreamChunk.Text("ok")), events)
    }

    @Test fun unfinishedToolIsNotCompletedAtEof() {
        val events = collect(
            """data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"working"}}""",
            """data: {"type":"content_block_start","content_block":{"type":"tool_use","id":"call","name":"run"}}""",
            """data: {"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{"}}""",
        )
        assertEquals(3, events.size)
        assertTrue(events.none { it is LLMStreamChunk.ToolCallComplete || it is LLMStreamChunk.Finished })
    }

    @Test fun invalidArgumentsCompleteAsEmptyObjectAndStopReasonCanBeAbsent() {
        val events = collect(
            """data: {"type":"content_block_start","content_block":{"type":"tool_use","id":"call","name":"run"}}""",
            """data: {"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"broken"}}""",
            """data: {"type":"content_block_stop"}""",
            """data: {"type":"message_delta","usage":{"output_tokens":0,"cache_read_input_tokens":0}}""",
        )
        assertEquals(0, events.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().args.length())
        assertNull(events.filterIsInstance<LLMStreamChunk.Usage>().single().usage.cacheReadInputTokens)
        assertEquals(LLMStreamChunk.Finished(null), events.last())
    }
}
