package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class ChatStreamTransportTest {
    private lateinit var server: MockWebServer
    @Before fun start() { server = MockWebServer(); server.start() }
    @After fun stop() { server.shutdown() }

    private fun stream(body: String): List<LLMStreamChunk> {
        server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(body))
        val provider = OpenAIProvider(apiKey = "test", model = LLMModel.gpt4oMini,
            basePath = server.url("/v1").toString().trimEnd('/'))
        return runBlocking {
            provider.streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 1024).toList()
        }
    }

    @Test fun `actual sentinel stream keeps reasoning usage and tool completion order`() {
        val chunks = stream("""
            event: message
            data: not-json
            data:{"choices":[{"delta":{"reasoning_content":"","content":"<think>why</think>\nanswer","tool_calls":[{"id":"x","function":{"name":"run","arguments":"{\"a\":1}"}}]},"finish_reason":"tool_calls"}]}
            data:{"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":1,"prompt_tokens_details":{"cached_tokens":2}}}
            data:[DONE]
        """.trimIndent() + "\n")
        assertEquals(LLMStreamChunk.Started, chunks.first())
        assertEquals("answer", chunks.filterIsInstance<LLMStreamChunk.Text>().joinToString("") { it.text })
        assertEquals("why", chunks.filterIsInstance<LLMStreamChunk.ReasoningContent>().single().content)
        val usage = chunks.filterIsInstance<LLMStreamChunk.Usage>().single().usage
        assertEquals(8, usage.inputTokens)
        assertEquals(2, usage.cacheReadInputTokens)
        assertEquals(1, usage.outputTokens)
        val finished = chunks.indexOfFirst { it is LLMStreamChunk.Finished }
        val complete = chunks.indexOfFirst { it is LLMStreamChunk.ToolCallComplete }
        assertTrue(finished < complete)
        assertEquals(1, (chunks[complete] as LLMStreamChunk.ToolCallComplete).args.getInt("a"))
        assertEquals(1, chunks.count { it is LLMStreamChunk.Finished })
    }

    @Test fun `actual EOF after finish reason completes tools before terminal chunk`() {
        val chunks = stream("""
            data: {"choices":[{"delta":{"reasoning_content":"","tool_calls":[{"id":"x","function":{"name":"run","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}
        """.trimIndent() + "\n")
        assertEquals(LLMStreamChunk.Finished("tool_calls"), chunks.last())
        assertEquals("", chunks.filterIsInstance<LLMStreamChunk.ReasoningContent>().single().content)
        assertTrue(chunks.indexOfFirst { it is LLMStreamChunk.ToolCallComplete } <
            chunks.indexOfFirst { it is LLMStreamChunk.ReasoningContent })
    }

    @Test fun `actual truncated stream drains partial tools without claiming completion`() {
        val chunks = stream("""
            data: {"choices":[{"delta":{"reasoning_content":"r","content":"partial","tool_calls":[{"id":"x","function":{"name":"run","arguments":"{"}}]}}]}
        """.trimIndent() + "\n")
        assertTrue(chunks.any { it is LLMStreamChunk.ThinkingDelta })
        assertTrue(chunks.any { it is LLMStreamChunk.Text })
        assertTrue(chunks.none { it is LLMStreamChunk.Finished || it is LLMStreamChunk.ReasoningContent })
        assertEquals(0, chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().args.length())
    }

    @Test fun `inline stream error retains provider error mapping`() {
        try {
            stream("data: {\"error\":{\"code\":429,\"message\":\"slow down\"}}\n")
            fail("Expected rate limit failure")
        } catch (error: Exception) {
            assertTrue("Unexpected error $error",
                generateSequence<Throwable>(error) { it.cause }.any { it is LLMError.RateLimited })
        }
    }
}
