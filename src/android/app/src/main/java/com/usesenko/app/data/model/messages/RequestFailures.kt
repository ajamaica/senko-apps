package com.usesenko.app.data.model

/**
 * What an error row says of [cause]: its message, or its kind when it has none (the row used to show the
 * word `null`), after [title] and a colon; [title] alone when there is no cause.
 */
private fun described(title: String, cause: Throwable?): String {
    if (cause == null) return title
    val detail = cause.message?.takeIf { it.isNotBlank() } ?: cause.javaClass.simpleName.ifEmpty { cause.javaClass.name }
    return "$title: $detail"
}

sealed class LLMError(message: String, cause: Throwable? = null) : Exception(message, cause) {
    class InvalidApiKey(val detail: String = "") : LLMError("Invalid API key" + if (detail.isBlank()) "" else ": $detail")
    class NetworkError(cause: Throwable) : LLMError(described("Network error", cause), cause)
    /**
     * [answer] is the provider's answer to the failed request, bounded and never shown: what
     * [isContextTooLarge] reads when the shown [detail] is the status alone.
     */
    class ProviderError(val detail: String, val answer: String = "") : LLMError("Provider error: $detail")
    class DecodingError(cause: Throwable) : LLMError(described("Decoding error", cause), cause)
    class RateLimited : LLMError("Rate limited — please try again later")
    class TransientError(val detail: String) : LLMError("Transient error: $detail")
    class Cancelled : LLMError("Request was cancelled")
    class Unknown(cause: Throwable?) : LLMError(described("Unknown error", cause), cause)
    /**
     * The server redirected a credential-bearing request to another [host], which was not
     * followed (`network/CredentialRedirects`). A setting to fix, not a failure to wait out: not
     * retried, not a server error, not handed to the next model by the default strategy.
     */
    class RedirectRefused(val host: String, detail: String) : LLMError(detail)

    /**
     * The request does not fit the model's context window. The chat answers
     * it with a compaction and a retry, so it is neither retried as it is nor
     * handed to the group's next model.
     *
     * The Senko gateway says `context_too_large`; providers reached directly
     * word it their own way ([CONTEXT_REJECTIONS]). Those used to count as
     * ordinary provider errors, so a local server's "prompt + max tokens
     * exceeds the context" ended the turn, and every later send with it,
     * where a compaction would have carried on. Same list as iOS `LLMError`.
     */
    val isContextTooLarge: Boolean get() = this is ProviderError &&
        listOf(detail, answer).any { text -> text.lowercase().let { lowered -> CONTEXT_REJECTIONS.any { lowered.contains(it) } } }
    val isNetworkError: Boolean get() = this is NetworkError
    val isRetryable: Boolean get() = this is NetworkError || this is TransientError
    val isFallbackable: Boolean get() = this is InvalidApiKey || this is RateLimited || (this is ProviderError && !isContextTooLarge)
    val fallbackReason: String get() = when (this) {
        is InvalidApiKey -> "Invalid API key"
        is NetworkError -> "Network error"
        is ProviderError -> "Provider error"
        is DecodingError -> "Decoding error"
        is RateLimited -> "Rate limited"
        is TransientError -> "Transient error"
        is Cancelled -> "Cancelled"
        is Unknown -> "Unknown error"
        is RedirectRefused -> "Redirect refused"
    }

    companion object {
        /**
         * How a too-large request is refused, in lower case: the Senko gateway
         * (code and sentence), OpenAI and compatible servers, llama.cpp,
         * Anthropic, Gemini and Ollama. Rate limits worded in tokens ("request
         * too large … tokens per min") are deliberately not here.
         */
        val CONTEXT_REJECTIONS = listOf(
            "context_too_large",
            "compact this conversation to continue in the same chat.",
            "context_length_exceeded",
            "maximum context length",
            "max context length",
            "exceeds the context",
            "exceed the context",
            "exceeds the available context size",
            "exceed_context_size",
            "exceed context limit",
            "prompt is too long",
            "exceeds the maximum number of tokens",
        )
    }
}
