package com.usesenko.app.provider

import com.usesenko.app.data.model.*
import com.usesenko.app.provider.gemini.GeminiProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class GeminiResultTransportTest {
    private fun <T> withProvider(body: String, action: (GeminiProvider) -> T): T {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setBody(body))
            return action(GeminiProvider("test", basePath = server.url("/").toString().trimEnd('/')))
        } finally {
            server.shutdown()
        }
    }
    private val messages = listOf(LLMMessage(LLMMessage.Role.USER, "hello"))

    @Test fun streamKeepsThinkingTextToolsAndUsageInOrder() {
        val body = """
            data: {"candidates":[{"content":{"parts":[{"text":"answer"},{"text":"reason","thought":true},{"functionCall":{"name":"run","args":{"x":1}},"thoughtSignature":"sig"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":3,"candidatesTokenCount":2}}

        """.trimIndent()
        val events = withProvider(body) { provider ->
            runBlocking { provider.streamMessage(messages, null, 100).toList() }
        }
        assertEquals(listOf("Started", "ThinkingDelta", "Text", "ToolUseStart", "ToolCallComplete", "Usage", "Finished"),
            events.map { it::class.simpleName })
        assertEquals("reason", (events[1] as LLMStreamChunk.ThinkingDelta).text)
        assertEquals("answer", (events[2] as LLMStreamChunk.Text).text)
        val start = events[3] as LLMStreamChunk.ToolUseStart
        val complete = events[4] as LLMStreamChunk.ToolCallComplete
        assertEquals(start.id, complete.id)
        assertEquals("run", complete.name)
        assertEquals("sig", complete.thoughtSignature)
        assertEquals(1, complete.args.getInt("x"))
        assertEquals("end_turn", (events.last() as LLMStreamChunk.Finished).stopReason)
    }

    @Test fun streamIgnoresInlineMediaAndKeepsLastNonemptyFinishReason() {
        val body = """
            data: {"candidates":[{"content":{"parts":[{"text":"answer","inlineData":{"mimeType":"image/png","data":"invalid"}}]},"finishReason":"MAX_TOKENS"}]}
            data: {"candidates":[{"content":{"parts":[]},"finishReason":null}],"usageMetadata":{"promptTokenCount":5}}

        """.trimIndent()
        val events = withProvider(body) { provider ->
            runBlocking { provider.streamMessage(messages, null, 100).toList() }
        }
        assertEquals("answer", events.filterIsInstance<LLMStreamChunk.Text>().single().text)
        assertEquals("max_tokens", (events.last() as LLMStreamChunk.Finished).stopReason)
        assertEquals(5, events.filterIsInstance<LLMStreamChunk.Usage>().single().usage.inputTokens)
    }

    @Test fun nonstreamUsesFirstCandidateExcludesThoughtsAndKeepsMetadata() {
        val body = """{"candidates":[{"content":{"parts":[{"text":"secret","thought":true},{"text":"answer"},{"functionCall":{"name":"run"}}]},"finishReason":"SAFETY"},{"content":{"parts":[{"text":"ignored"}]}}],"usageMetadata":{"promptTokenCount":8,"candidatesTokenCount":4}}"""
        val result = withProvider(body) { provider -> runBlocking { provider.sendMessage(messages, null, 100) } }
        assertEquals("answer", result.text)
        assertEquals("safety", result.stopReason)
        assertEquals(8, result.usage?.inputTokens)
        assertEquals(4, result.usage?.outputTokens)
    }
}
