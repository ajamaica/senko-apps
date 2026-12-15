package com.usesenko.app.data

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.ui.chat.ChatViewModel.Companion.shouldSplitOnError
import java.io.IOException
import java.net.SocketTimeoutException
import kotlinx.coroutines.CancellationException
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A failed summary call is retried on two halves only when the failure could be about its size. */
class CompactSplitPredicateTest {
    @Test fun failuresNotAboutSizeAreNotSplit() {
        val errors = listOf(
            LLMError.RateLimited(),
            LLMError.TransientError("502 Bad Gateway"),
            LLMError.InvalidApiKey("bad key"),
            CancellationException("user stopped"),
            LLMError.Cancelled(),
            LLMError.NetworkError(IOException("offline")),
            IOException("connection reset"),
            SocketTimeoutException("read timed out"),
        )
        for (error in errors) assertFalse(error.toString(), shouldSplitOnError(error))
    }

    @Test fun rejectionsAndUnclassifiedFailuresAreSplit() {
        val errors = listOf(
            LLMError.ProviderError("[context_length_exceeded] Your input exceeds the context window of this model"),
            LLMError.ProviderError("400 request too large"),
            LLMError.Unknown(RuntimeException("???")),
            LLMError.DecodingError(RuntimeException("bad json")),
            IllegalStateException("something odd"),
        )
        for (error in errors) assertTrue(error.toString(), shouldSplitOnError(error))
    }
}
