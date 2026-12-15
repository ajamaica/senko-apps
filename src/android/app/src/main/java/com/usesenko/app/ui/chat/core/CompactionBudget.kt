package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.LLMError
import kotlinx.coroutines.CancellationException

/**
 * Ceilings that keep one compaction from hanging the chat
 * ([T-android-compact-runaway]: the split-retry path once added up to ~20
 * minutes of slow sequential calls). Three independent bounds, each catching
 * what the others miss: a call budget against fan-out, a wall clock against
 * slow-but-few calls, and the recursion depth cap in the compaction code.
 */
internal object CompactionBudget {

    /** Leaf LLM calls per compaction (the depth cap alone would allow 15). */
    const val MAX_LLM_CALLS = 6

    /** Floor of the wall-clock budget. */
    const val TIMEOUT_BASE_MS = 90_000L

    /** Added for each FULL 10k characters of transcript. */
    const val TIMEOUT_PER_10K_CHARS_MS = 30_000L

    /** Hard ceiling, below the providers' 10-minute read timeout. */
    const val TIMEOUT_MAX_MS = 300_000L

    /** Wall-clock budget for compacting [transcriptChars] characters. */
    fun timeoutMsFor(transcriptChars: Int): Long =
        minOf(TIMEOUT_BASE_MS + (transcriptChars / 10_000L) * TIMEOUT_PER_10K_CHARS_MS, TIMEOUT_MAX_MS)

    /** Ceiling of the summary's output budget. */
    const val SUMMARY_MAX_OUTPUT_TOKENS = 8_192

    /**
     * Output budget for one summary request: up to [SUMMARY_MAX_OUTPUT_TOKENS],
     * within the model's own cap and what the window leaves after the
     * transcript (about 3.5 characters a token, as the context estimate
     * counts, plus framing). At least 1,024, or the cap when that is lower;
     * 4,096 when the window is unknown. Same arithmetic as iOS
     * `CompactionPrompt.maxOutputTokens`.
     *
     * The cap matters at the Senko gateway, which refuses any `max_tokens`
     * above the model limit outright — a failure that splitting the
     * transcript then repeated on every segment.
     *
     * Under 64K the summary may take an eighth of the window at most (512 at
     * least): what an on-device model may write is a quarter of its window
     * or more, and with the prompt and the kept turns beside it the
     * compacted request was back at the compact line.
     */
    fun summaryMaxOutputTokens(contextWindow: Int, transcriptChars: Int, modelCap: Int?, depth: Int = 0): Int {
        val share = if (contextWindow in 1 until 64_000) maxOf(512, contextWindow / 8) else SUMMARY_MAX_OUTPUT_TOKENS
        val whole = minOf(SUMMARY_MAX_OUTPUT_TOKENS, share, modelCap ?: SUMMARY_MAX_OUTPUT_TOKENS)
        // A summary retried in halves is the halves' summaries joined, so each
        // level of splitting halves the cap, down to 1,024: the joined summary
        // then stays near what one call may write, instead of several times
        // that riding in every later request.
        val cap = if (depth > 0) maxOf(minOf(1_024, whole), whole shr minOf(depth, 8)) else whole
        if (contextWindow <= 0) return minOf(4_096, cap)
        return maxOf(minOf(1_024, cap), minOf(cap, contextWindow - ((transcriptChars / 3.5).toInt() + 600)))
    }

    /**
     * Whether a failed summary call is worth asking the next model of the
     * chat's group for: a rate limit, an outage or a bad key is this model's
     * trouble, and a smaller request would not help (so these are not split,
     * either). Not for offline, which no model escapes, nor for a rejection,
     * which splitting answers. Same rule as iOS
     * `CompactionMath.summaryMovesToNextModel`.
     */
    fun movesToNextModel(error: Throwable): Boolean =
        error is LLMError.RateLimited || error is LLMError.TransientError || error is LLMError.InvalidApiKey

    /**
     * Whether a failed summary call is worth retrying on two halves. Only
     * size-related failures are: cancellation, network, rate-limit, 5xx, auth
     * and raw I/O errors are not, and splitting them just multiplies slow
     * failures. Unclassified errors still split, because most providers
     * report an over-length request as a plain ProviderError.
     */
    fun shouldSplitOnError(error: Throwable): Boolean {
        if (error is java.io.IOException || error is CancellationException) return false
        return !(error is LLMError && error.isNotAboutSize())
    }

    /** The model errors that say something about the request's route or credentials, never its length. */
    private fun LLMError.isNotAboutSize(): Boolean =
        this is LLMError.InvalidApiKey || this is LLMError.TransientError || this is LLMError.RateLimited ||
            this is LLMError.NetworkError || this is LLMError.Cancelled
}
