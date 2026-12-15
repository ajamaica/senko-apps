package com.usesenko.app.ui.chat.engine.loop

import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.LLMError
import kotlinx.coroutines.CancellationException

/**
 * How the loop reads a failed stream attempt: what the failure really is,
 * and whether it is retried on the same model, handed to the next model of
 * the group, or ends the run.
 */
internal object AttemptFailures {

    /** Retries per iteration, one per entry of the delay table. */
    const val MAX_RETRIES = 3

    private val FIVE_XX = Regex("5[0-9]{2}")

    /**
     * The failure an attempt's exception stands for: the first [LLMError] in
     * its cause chain (itself included), else the exception. Null for a
     * cancellation without a cause, which the caller rethrows as it is. A
     * cancellation with a cause but no [LLMError] in it stays itself (spec
     * known bug 6).
     */
    fun unwrap(thrown: Exception): Throwable? {
        if (thrown is CancellationException && thrown.cause == null) return null
        var current: Throwable? = thrown
        val seen = HashSet<Throwable>()
        while (current != null && seen.add(current)) {
            if (current is LLMError) return current
            current = current.cause
        }
        return thrown
    }

    /** The provider refused the request as too large for the context window. */
    fun isContextRejection(error: Throwable): Boolean = error is LLMError && error.isContextTooLarge

    /** A provider error whose detail has three digits from 500 to 599 anywhere (spec known bug 5). */
    fun isServerError(error: Throwable): Boolean = error is LLMError.ProviderError && FIVE_XX.containsMatchIn(error.detail)

    /** Worth trying again on the same model. A rate limit is not. */
    fun isTransient(error: Throwable): Boolean =
        error is LLMError.NetworkError || error is LLMError.TransientError || isServerError(error)

    /**
     * Whether the next model of the group gets the request. A refused redirect never does, under
     * any strategy: the credential would go to the next model's server only to name the same
     * setting, and the refusal is the user's to see.
     */
    fun fallsBack(error: Throwable, strategy: FallbackStrategy): Boolean = error !is LLMError.RedirectRefused &&
        (error is LLMError.RateLimited || isServerError(error) || strategy == FallbackStrategy.always)

    /** What the retry note calls the failure. */
    fun retryLabel(error: Throwable): String = error.message ?: error.javaClass.simpleName

    /** Why a model was given up, for the fallback trail. */
    fun fallbackReason(error: Throwable, rateLimited: String, noMessage: String): String = when (error) {
        is LLMError.RateLimited -> rateLimited
        is LLMError.ProviderError -> error.detail
        else -> error.message ?: noMessage
    }
}

/** The text of the model switches a run made (FS11). */
internal object FallbackTrail {

    const val NOTE_TITLE = "Switched model"

    fun line(failedModel: String, reason: String): String = "⚠️ $failedModel: $reason"

    /** The note shown at the top of the reply: the trail, then the switch. */
    fun switchedNote(trail: List<String>, switchedTo: String): String = trail.joinToString("\n") + "\n🔄 " + switchedTo

    /** The error detail once no model is left: what was tried, what could not be, then the last failure. */
    fun exhaustedDetail(trail: List<String>, unavailable: List<String>, last: Throwable): String =
        (trail + unavailable).joinToString("\n") + "\n" + (last.message ?: last.toString())
}
