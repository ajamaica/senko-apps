package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenAIUsageTransportTest {
    private fun usage(responses: Boolean, input: Any, cached: Any, output: Any = 7): JSONObject = JSONObject()
        .put(if (responses) "input_tokens" else "prompt_tokens", input)
        .put(if (responses) "output_tokens" else "completion_tokens", output)
        .put(if (responses) "input_tokens_details" else "prompt_tokens_details", JSONObject().put("cached_tokens", cached))

    private fun receive(responses: Boolean, usage: JSONObject, aggregate: Boolean = false): LLMUsage {
        val server = MockWebServer(); server.start()
        try {
            val body = if (responses) {
                "data: {\"type\":\"response.output_text.delta\",\"delta\":\"ok\"}\n\n" +
                    "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"usage\":$usage}}\n\n"
            } else "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}],\"usage\":$usage}\n\ndata: [DONE]\n\n"
            server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream").setBody(body))
            val provider = OpenAIProvider(apiKey = "test", model = LLMModel.gpt4oMini,
                basePath = server.url("/v1").toString().trimEnd('/'), useResponsesAPI = responses)
            val messages = listOf(LLMMessage(LLMMessage.Role.USER, "hi"))
            val result = runBlocking {
                if (aggregate) provider.sendMessage(messages, null, 256).usage!!
                else provider.streamMessageClamped(messages, null, 256, null, emptyList(), emptyList(), ThinkingLevel.OFF)
                    .toList().filterIsInstance<LLMStreamChunk.Usage>().single().usage
            }
            assertEquals(if (responses) "/v1/responses" else "/v1/chat/completions", server.takeRequest().path)
            return result
        } finally { server.shutdown() }
    }

    private fun assertOverflowFallback(responses: Boolean, aggregate: Boolean) {
        for ((input, cache) in listOf(Int.MIN_VALUE to 1, -2 to Int.MAX_VALUE)) {
            val value = receive(responses, usage(responses, input, cache), aggregate)
            assertEquals("Invalid subtraction must retain the reported total", input, value.inputTokens)
            assertEquals(input, value.latestContextTokens)
            assertEquals(cache, value.cacheReadInputTokens)
            assertEquals(7, value.outputTokens)
        }
    }

    @Test fun chatStreamDoesNotWrapInvalidCachedSubtraction() = assertOverflowFallback(false, false)
    @Test fun responsesStreamDoesNotWrapInvalidCachedSubtraction() = assertOverflowFallback(true, false)
    @Test fun chatSendMessageDoesNotWrapInvalidCachedSubtraction() = assertOverflowFallback(false, true)
    @Test fun responsesSendMessageDoesNotWrapInvalidCachedSubtraction() = assertOverflowFallback(true, true)

    @Test fun validCachedUsageReachesBothStreamAndAggregatedResponse() {
        for (responses in listOf(false, true)) for (aggregate in listOf(false, true)) {
            assertEquals(LLMUsage(70, 7, cacheReadInputTokens = 30, latestContextTokens = 100),
                receive(responses, usage(responses, 100, 30), aggregate))
        }
    }

    @Test fun deepSeekFallbackBelongsOnlyToChatAndNativeCacheWins() {
        val chat = usage(false, 100, 0).put("prompt_cache_hit_tokens", 20)
        assertEquals(20, receive(false, chat).cacheReadInputTokens)
        chat.put("prompt_tokens_details", JSONObject().put("cached_tokens", 30))
        assertEquals(30, receive(false, chat).cacheReadInputTokens)
        val responses = usage(true, 100, 0).put("prompt_cache_hit_tokens", 20)
        assertNull(receive(true, responses).cacheReadInputTokens)
    }

    @Test fun largerCacheAndNoCachePreserveReportedTotal() {
        for (responses in listOf(false, true)) {
            assertEquals(LLMUsage(10, 7, cacheReadInputTokens = 30, latestContextTokens = 10),
                receive(responses, usage(responses, 10, 30)))
            assertEquals(LLMUsage(10, 7, latestContextTokens = 10), receive(responses, usage(responses, 10, 0)))
        }
    }
}
