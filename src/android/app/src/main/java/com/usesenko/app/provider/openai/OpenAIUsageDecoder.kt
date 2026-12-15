package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMUsage
import org.json.JSONObject

/** Convert reported input totals to fresh input while retaining the full context count. */
internal object OpenAIUsageDecoder {
    private enum class Format(val input: String, val output: String, val fallbackCache: String? = null) {
        CHAT("prompt_tokens", "completion_tokens", "prompt_cache_hit_tokens"),
        RESPONSES("input_tokens", "output_tokens"),
    }

    fun chat(usage: JSONObject): LLMUsage = decode(usage, Format.CHAT)
    fun responses(usage: JSONObject): LLMUsage = decode(usage, Format.RESPONSES)

    private fun decode(usage: JSONObject, format: Format): LLMUsage {
        val total = usage.optInt(format.input, 0)
        val cached = usage.optJSONObject("${format.input}_details")?.positiveInt("cached_tokens")
            ?: format.fallbackCache?.let { usage.positiveInt(it) }
        // A positive cache can only be subtracted when it fits within the reported total.
        // Checking first also prevents malformed negative totals from wrapping to positive Ints.
        val fresh = if (cached != null && total >= cached) total - cached else total
        return LLMUsage(
            inputTokens = fresh,
            outputTokens = usage.optInt(format.output, 0),
            cacheReadInputTokens = cached,
            latestContextTokens = total,
        )
    }

    private fun JSONObject.positiveInt(key: String): Int? = optInt(key, 0).takeIf { it > 0 }
}
