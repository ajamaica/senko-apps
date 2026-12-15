package com.usesenko.app.provider

import com.usesenko.app.data.model.*
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class ResponsesStreamTransportTest {
    private val added = """{"type":"response.output_item.added","item":{"type":"function_call","id":"fc_1","call_id":"c1","name":"lookup"}}"""
    private val arguments = """{"type":"response.function_call_arguments.delta","item_id":"fc_1","delta":"{\"x\":1}"}"""
    private val completed = """{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":5,"output_tokens":2,"total_tokens":7}}}"""
    private val incomplete = """{"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}"""

    private fun stream(vararg events: String): Pair<List<LLMStreamChunk>, Throwable?> {
        val server = MockWebServer(); server.start()
        try {
            server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream")
                .setBody(events.joinToString("\n\n", postfix = "\n") { "data:$it" }))
            val provider = OpenAIProvider(apiKey = "test", model = LLMModel.gpt4oMini,
                basePath = server.url("/v1").toString().trimEnd('/'), useResponsesAPI = true)
            val chunks = mutableListOf<LLMStreamChunk>()
            val failure = try {
                runBlocking { provider.streamMessageClamped(
                    messages = listOf(LLMMessage(LLMMessage.Role.USER, "hi")), systemPrompt = null,
                    maxTokens = 256, temperature = null, imageParts = emptyList(), tools = emptyList(),
                    thinkingLevel = ThinkingLevel.OFF).toList(chunks) }; null
            } catch (e: Exception) { e }
            assertEquals("/v1/responses", server.takeRequest().path)
            return chunks to failure
        } finally { server.shutdown() }
    }

    @Test fun sentinelFinishesBeforePendingToolsAndConvertsUsage() {
        val (chunks, error) = stream("malformed", added, arguments, completed, "[DONE]")
        assertNull(error)
        assertEquals(listOf("Started", "ToolUseStart", "ToolInputDelta", "Usage", "Finished", "ToolCallComplete"),
            chunks.map { it.javaClass.simpleName })
        assertEquals("tool_use", chunks.filterIsInstance<LLMStreamChunk.Finished>().single().stopReason)
        assertEquals(5, chunks.filterIsInstance<LLMStreamChunk.Usage>().single().usage.inputTokens)
        assertEquals(2, chunks.filterIsInstance<LLMStreamChunk.Usage>().single().usage.outputTokens)
        assertEquals(1, chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().args.getInt("x"))
    }

    @Test fun eofDrainsBeforeFinishedButTruncationNeverInventsFinished() {
        val (complete, error) = stream(added, arguments, completed)
        assertNull(error)
        assertEquals(listOf("ToolCallComplete", "Finished"), complete.takeLast(2).map { it.javaClass.simpleName })
        val (partial, partialError) = stream(added, """{"type":"response.function_call_arguments.delta","item_id":"fc_1","delta":"{"}""")
        assertNull(partialError); assertTrue(partial.none { it is LLMStreamChunk.Finished })
        assertEquals(0, partial.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().args.length())
    }

    @Test fun incompleteWithTextStopsBeforeLaterEventsAndDrainsTool() {
        val (chunks, error) = stream(added, """{"type":"response.output_text.delta","delta":"usable"}""",
            incomplete, """{"type":"response.output_text.delta","delta":"ignored"}""", completed)
        assertNull(error)
        assertEquals(listOf("usable"), chunks.filterIsInstance<LLMStreamChunk.Text>().map { it.text })
        assertEquals("length", chunks.filterIsInstance<LLMStreamChunk.Finished>().single().stopReason)
        assertTrue(chunks.none { it is LLMStreamChunk.Usage })
        assertEquals(listOf("ToolCallComplete", "Finished"), chunks.takeLast(2).map { it.javaClass.simpleName })
    }

    @Test fun mixedChatEnvelopeKeepsExistingIncompleteOutputClassification() {
        val (_, error) = stream("""{"type":"response.output_text.delta","delta":"visible","choices":[{"delta":{}}]}""", incomplete)
        assertNotNull(error)
        assertTrue(generateSequence(error) { it.cause }.any { it.message?.contains("Response ended incomplete") == true })
    }

    @Test fun failedPreservesTransientAndPermanentClassification() {
        for (code in listOf("server_error", "rate_limit_exceeded", "invalid_request")) {
            val (_, error) = stream("""{"type":"response.failed","response":{"error":{"code":"$code","message":"detail"}}}""")
            assertNotNull(error)
            val causes = generateSequence(error) { it.cause }.toList()
            if (code == "invalid_request") assertTrue(causes.any { it is LLMError.ProviderError })
            else assertTrue(causes.any { it is LLMError.TransientError })
            assertTrue(causes.any { it.message?.contains("[$code] detail") == true })
        }
    }

    @Test fun reasoningStreamsWithoutPersistedReplayAndDoneDoesNotDuplicateTool() {
        val (chunks, error) = stream(added, arguments,
            """{"type":"response.output_item.done","item":{"type":"function_call","id":"fc_1","arguments":"{\"x\":9}"}}""",
            """{"type":"response.reasoning_summary_text.delta","delta":"why"}""", completed, "[DONE]")
        assertNull(error); assertEquals(9, chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().args.getInt("x"))
        assertEquals(listOf(LLMStreamChunk.ThinkingDelta("why")), chunks.filterIsInstance<LLMStreamChunk.ThinkingDelta>())
        assertTrue(chunks.none { it is LLMStreamChunk.ReasoningContent })
        // A completed call is no longer pending; without response.output it does not force tool_use.
        assertEquals("stop", chunks.filterIsInstance<LLMStreamChunk.Finished>().single().stopReason)
    }
}
