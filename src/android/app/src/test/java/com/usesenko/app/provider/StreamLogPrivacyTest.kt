package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.logging.AppLogCapture
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the real stream decoders write to the app log while a reply arrives:
 * the kind and the size of each event, never its text. Each test sends a
 * made-up marker as reply text, as thinking text, inside tool arguments and in
 * an event that does not parse, through the real provider and a local stub,
 * and reads back every line the logger wrote.
 */
class StreamLogPrivacyTest {
    private val marker = "MADE-UP-MARKER-7391"

    private fun served(body: String, run: (String) -> List<LLMStreamChunk>): Pair<List<LLMStreamChunk>, List<String>> {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(body))
            return AppLogCapture.during { run(server.url("/v1").toString().trimEnd('/')) }
        } finally { server.shutdown() }
    }

    private fun assertNoMarker(chunks: List<LLMStreamChunk>, lines: List<String>) {
        // The marker did arrive: the reply, the thinking and the tool call all carry it.
        assertTrue(chunks.toString(), chunks.count { it.toString().contains(marker) } >= 3)
        assertTrue("the logger was not captured", lines.any { "SSE event" in it })
        assertEquals("no line of the log may carry stream text", emptyList<String>(), lines.filter { marker in it })
    }

    @Test fun theChatCompletionsStreamIsLoggedByKindAndSizeOnly() {
        val (chunks, lines) = served("""
            data: {"choices":[{"delta":{"role":"assistant","reasoning_content":"think $marker","content":"say $marker"}}]}
            data: {"broken": "$marker
            data: {"choices":[{"delta":{"tool_calls":[{"id":"t1","function":{"name":"file_write","arguments":"{\"content\":\"$marker\"}"}}]},"finish_reason":"tool_calls"}]}
            data: [DONE]
        """.trimIndent() + "\n") { base ->
            val provider = OpenAIProvider(apiKey = "made-up", model = LLMModel.gpt4oMini, basePath = base)
            runBlocking { provider.streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 1024).toList() }
        }
        assertNoMarker(chunks, lines)
        assertTrue(lines.joinToString("\n"), lines.any { "SSE JSON parse failed: JSONException" in it && "payloadLen=" in it })
        assertTrue(lines.joinToString("\n"), lines.any { "ToolCallComplete" in it && "args=[content:string(${marker.length})]" in it })
    }

    @Test fun theOrganisationAndProjectHeadersAreLoggedByNameNotValue() {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream")
                .setHeader("openai-organization", "org-$marker").setHeader("openai-project", "proj_$marker")
                .setBody("data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"))
            val (_, lines) = AppLogCapture.during {
                runBlocking {
                    OpenAIProvider(apiKey = "made-up", model = LLMModel.gpt4oMini, basePath = server.url("/v1").toString().trimEnd('/'))
                        .streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 1024).toList()
                }
            }
            val line = lines.firstOrNull { "openAiHeaders=" in it }
            assertTrue(lines.joinToString("\n"), line != null && "openai-organization" in line && "openai-project" in line)
            assertEquals(emptyList<String>(), lines.filter { marker in it })
        } finally { server.shutdown() }
    }

    @Test fun theResponsesStreamIsLoggedByKindAndSizeOnly() {
        val events = listOf(
            """{"type":"response.reasoning_summary_text.delta","delta":"think $marker"}""",
            """{"type":"response.output_text.delta","delta":"say $marker"}""",
            """{"broken": "$marker""",
            """{"type":"response.output_item.added","item":{"type":"function_call","id":"fc_1","call_id":"c1","name":"file_write"}}""",
            """{"type":"response.function_call_arguments.delta","item_id":"fc_1","delta":"{\"content\":\"$marker\"}"}""",
            """{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":5,"output_tokens":2,"total_tokens":7}}}""",
            "[DONE]",
        )
        val (chunks, lines) = served(events.joinToString("\n\n", postfix = "\n") { "data:$it" }) { base ->
            val provider = OpenAIProvider(apiKey = "made-up", model = LLMModel.gpt4oMini, basePath = base, useResponsesAPI = true)
            runBlocking {
                provider.streamMessageClamped(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 256, null, emptyList(), emptyList(), ThinkingLevel.OFF).toList()
            }
        }
        assertNoMarker(chunks, lines)
        assertTrue(lines.joinToString("\n"), lines.any { "SSE event type=response.output_text.delta" in it })
    }

    @Test fun theAnthropicStreamIsLoggedByKindAndSizeOnly() {
        val (chunks, lines) = served(listOf(
            """data: {"type":"message_start","message":{"usage":{"input_tokens":8}}}""",
            """data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"think $marker"}}""",
            """data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"say $marker"}}""",
            """data: {"broken": "$marker""",
            """data: {"type":"content_block_start","content_block":{"type":"tool_use","id":"call","name":"file_write"}}""",
            """data: {"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{\"content\":\"$marker\"}"}}""",
            """data: {"type":"content_block_stop"}""",
            """data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":5}}""",
        ).joinToString("\n", postfix = "\n\n")) { base ->
            runBlocking {
                AnthropicProvider("made-up", basePath = base).streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 1024).toList()
            }
        }
        assertNoMarker(chunks, lines)
        assertTrue(lines.joinToString("\n"), lines.any { "SSE event type=content_block_delta" in it })
        assertTrue(lines.joinToString("\n"), lines.any { "ToolCallComplete" in it && "args=[content:string(${marker.length})]" in it })
    }

    @Test fun aTypeTheServerMadeUpIsLoggedAsAPlainShortWord() {
        val (_, lines) = served("""data: {"type":"${"x".repeat(200)} $marker"}""" + "\n\n") { base ->
            // A stream without any content ends in an error of its own; only what was logged matters here.
            runCatching {
                runBlocking {
                    AnthropicProvider("made-up", basePath = base).streamMessage(listOf(LLMMessage(LLMMessage.Role.USER, "hi")), null, 1024).toList()
                }
            }.getOrDefault(emptyList())
        }
        assertEquals(emptyList<String>(), lines.filter { marker in it })
        assertTrue(lines.joinToString("\n"), lines.any { "SSE event type=${"x".repeat(48)} " in it })
    }
}
