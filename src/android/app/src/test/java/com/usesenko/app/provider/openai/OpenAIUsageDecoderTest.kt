package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMUsage
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenAIUsageDecoderTest {
    private fun both(input: Any, cached: Any, output: Any = 9): List<LLMUsage> {
        val chat = JSONObject().put("prompt_tokens", input).put("completion_tokens", output)
            .put("prompt_tokens_details", JSONObject().put("cached_tokens", cached))
        val responses = JSONObject().put("input_tokens", input).put("output_tokens", output)
            .put("input_tokens_details", JSONObject().put("cached_tokens", cached))
        return listOf(OpenAIUsageDecoder.chat(chat), OpenAIUsageDecoder.responses(responses))
    }

    @Test fun emptyUsageDefaultsToZeroWithoutInventingCache() {
        assertEquals(LLMUsage(0, 0), OpenAIUsageDecoder.chat(JSONObject()))
        assertEquals(LLMUsage(0, 0), OpenAIUsageDecoder.responses(JSONObject()))
    }

    @Test fun fullAndPartialCacheKeepFullContextCount() {
        for (cache in listOf(1, 30, 100)) for (value in both(100, cache)) {
            assertEquals(LLMUsage(100 - cache, 9, cacheReadInputTokens = cache, latestContextTokens = 100), value)
        }
    }

    @Test fun zeroNegativeAndMissingCacheRemainAbsent() {
        for (cache in listOf(0, -1, Int.MIN_VALUE, JSONObject.NULL, "bad")) for (value in both(10, cache)) {
            assertEquals(LLMUsage(10, 9, latestContextTokens = 10), value)
        }
    }

    @Test fun excessiveCacheRetainsTotalAndReportedCacheSeparately() {
        for (value in both(10, 11)) assertEquals(LLMUsage(10, 9, cacheReadInputTokens = 11, latestContextTokens = 10), value)
    }

    @Test fun subtractionAtIntegerLimitsNeverWraps() {
        val cases = listOf(
            Triple(Int.MIN_VALUE, 1, Int.MIN_VALUE), Triple(-2, Int.MAX_VALUE, -2),
            Triple(-1, Int.MAX_VALUE, -1), Triple(0, Int.MAX_VALUE, 0),
            Triple(Int.MAX_VALUE, 1, Int.MAX_VALUE - 1), Triple(Int.MAX_VALUE, Int.MAX_VALUE, 0))
        for ((input, cache, fresh) in cases) for (value in both(input, cache)) {
            assertEquals(fresh, value.inputTokens); assertEquals(input, value.latestContextTokens)
            assertEquals(cache, value.cacheReadInputTokens)
        }
    }

    @Test fun jsonNumberAndStringCoercionsArePreserved() {
        for (value in both("100", "30", "9")) assertEquals(LLMUsage(70, 9, cacheReadInputTokens = 30, latestContextTokens = 100), value)
        for (value in both(100.9, 30.9, 9.9)) assertEquals(LLMUsage(70, 9, cacheReadInputTokens = 30, latestContextTokens = 100), value)
        for (value in both("bad", false, JSONObject.NULL)) assertEquals(LLMUsage(0, 0), value)
    }

    @Test fun nativeCacheTakesPrecedenceOverDeepSeekFallback() {
        val usage = JSONObject("""{"prompt_tokens":100,"prompt_cache_hit_tokens":20,"prompt_tokens_details":{"cached_tokens":30}}""")
        assertEquals(30, OpenAIUsageDecoder.chat(usage).cacheReadInputTokens)
    }

    @Test fun nonpositiveOrMalformedNativeCacheAllowsPositiveDeepSeekFallback() {
        for (details in listOf<Any>(JSONObject.NULL, 3, JSONObject(), JSONObject().put("cached_tokens", 0),
            JSONObject().put("cached_tokens", -1), JSONObject().put("cached_tokens", "bad"))) {
            val usage = JSONObject().put("prompt_tokens", 100).put("prompt_cache_hit_tokens", "20").put("prompt_tokens_details", details)
            assertEquals(LLMUsage(80, 0, cacheReadInputTokens = 20, latestContextTokens = 100), OpenAIUsageDecoder.chat(usage))
        }
    }

    @Test fun responsesNeverUsesChatFieldsOrDeepSeekFallback() {
        val usage = JSONObject("""{"prompt_tokens":100,"completion_tokens":9,"prompt_cache_hit_tokens":20,"prompt_tokens_details":{"cached_tokens":30}}""")
        assertEquals(LLMUsage(0, 0), OpenAIUsageDecoder.responses(usage))
        assertEquals(LLMUsage(0, 0), OpenAIUsageDecoder.chat(JSONObject("""{"input_tokens":100,"output_tokens":9,"input_tokens_details":{"cached_tokens":30}}""")))
    }

    @Test fun decodingDoesNotMutateTheUsageObject() {
        val usage = JSONObject("""{"input_tokens":100,"output_tokens":9,"input_tokens_details":{"cached_tokens":30},"other":{"x":1}}""")
        val before = JSONObject(usage.toString())
        OpenAIUsageDecoder.responses(usage); OpenAIUsageDecoder.chat(usage)
        assertTrue(before.similar(usage))
    }
}
