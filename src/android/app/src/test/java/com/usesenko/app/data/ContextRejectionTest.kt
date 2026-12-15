package com.usesenko.app.data

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.managed.SenkoApiException
import com.usesenko.app.managed.asProviderError
import org.junit.Assert.*
import org.junit.Test

class ContextRejectionTest {
    @Test fun contextRejectionIsRecoverableWithoutModelFallback() {
        for (message in listOf("HTTP 400: context_too_large", "[400] Compact this conversation to continue in the same chat.")) {
            val error = LLMError.ProviderError(message)
            assertTrue(error.isContextTooLarge)
            assertFalse(error.isFallbackable)
            assertFalse(error.isRetryable)
        }
    }
    /** The gateway's rejection as the managed provider reports it: by code alone, or with the gateway's own text. */
    @Test fun managedContextRejectionReachesTheLoopAsOne() {
        for (failure in listOf(SenkoApiException(400, "context_too_large"),
            SenkoApiException(400, "context_too_large", "[context_too_large] Compact this conversation to continue in the same chat."))) {
            val error = failure.asProviderError()
            assertTrue(error.detail, error.isContextTooLarge)
            assertFalse(error.isFallbackable)
        }
        val other = SenkoApiException(402, "quota_exceeded").asProviderError()
        assertFalse(other.isContextTooLarge)
        assertEquals(SenkoApiException(402, "quota_exceeded").message, other.detail)
    }
    /** Providers reached directly word it their own way; each gets the same compaction. */
    @Test fun directProviderContextRejectionsAreRecoverableToo() {
        for (message in listOf(
            "HTTP 400: prompt (17227 tokens) + max tokens (16384) exceeds the context (32768); requests are never truncated",
            "HTTP 400: This model's maximum context length is 8192 tokens. However, your messages resulted in 9001 tokens.",
            "HTTP 400: context_length_exceeded",
            "HTTP 400: the request exceeds the available context size, try increasing it",
            "HTTP 400: Prompt is too long: 210000 tokens > 200000 maximum",
            "HTTP 400: input length and `max_tokens` exceed context limit: 190000 + 20000 > 200000",
            "HTTP 400: The input token count (1200000) exceeds the maximum number of tokens allowed (1048576).",
        )) {
            val error = LLMError.ProviderError(message)
            assertTrue(message, error.isContextTooLarge)
            assertFalse(message, error.isFallbackable)
            assertFalse(message, error.isRetryable)
        }
    }
    @Test fun unrelatedFailuresDoNotTriggerCompaction() {
        for (error in listOf(LLMError.ProviderError("400 invalid request"), LLMError.RateLimited(), LLMError.Cancelled(), LLMError.TransientError("503"),
            LLMError.ProviderError("HTTP 429: Request too large for gpt-4o: tokens per min (TPM) limit 30000"), LLMError.TransientError("context_too_large"))) {
            assertFalse(error.isContextTooLarge)
        }
    }
}
