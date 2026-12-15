package com.usesenko.app.data

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.core.CompactionBudget
import java.io.IOException
import kotlinx.coroutines.CancellationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The bounds that keep one compaction from hanging a chat: wall clock, call count and summary size. */
class CompactBudgetTest {
    private val base = ChatViewModel.COMPACT_TIMEOUT_BASE_MS
    private val step = ChatViewModel.COMPACT_TIMEOUT_PER_10K_CHARS_MS
    private val max = ChatViewModel.COMPACT_TIMEOUT_MAX_MS

    @Test fun shortTranscriptsGetTheBaseTimeout() {
        assertEquals(base, ChatViewModel.compactTimeoutMsFor(0))
        assertEquals(base, ChatViewModel.compactTimeoutMsFor(9_999))
    }

    @Test fun timeoutGrowsWithEachFullTenThousandCharacters() {
        assertTrue(ChatViewModel.compactTimeoutMsFor(5_000) < ChatViewModel.compactTimeoutMsFor(50_000))
        assertTrue(ChatViewModel.compactTimeoutMsFor(50_000) < ChatViewModel.compactTimeoutMsFor(120_000))
        assertEquals(base + step, ChatViewModel.compactTimeoutMsFor(10_000))
        assertEquals(base + 3 * step, ChatViewModel.compactTimeoutMsFor(35_000))
    }

    @Test fun timeoutIsCappedWellUnderTheProvidersReadTimeout() {
        assertEquals(max, ChatViewModel.compactTimeoutMsFor(10_000_000))
        assertTrue("at most six minutes", max <= 360_000L)
    }

    @Test fun callBudgetIsSmall() {
        assertTrue(ChatViewModel.MAX_COMPACT_LLM_CALLS in 5 until 15)
    }

    private data class SummaryCase(val window: Int, val chars: Int, val cap: Int?, val depth: Int, val expected: Int)

    @Test fun summaryOutputBudgetTable() {
        val cases = listOf(
            SummaryCase(128_000, 20_000, null, 0, 8_192),
            SummaryCase(65_536, 20_000, 4_096, 0, 4_096),
            SummaryCase(65_536, 20_000, 16_384, 0, 8_192),
            SummaryCase(65_536, 210_000, null, 0, 4_936),
            SummaryCase(65_536, 300_000, null, 0, 1_024),
            SummaryCase(65_536, 300_000, 512, 0, 512),
            SummaryCase(0, 300_000, null, 0, 4_096),
            SummaryCase(0, 300_000, 2_048, 0, 2_048),
            SummaryCase(200_000, 10, null, 1, 4_096),
            SummaryCase(200_000, 10, null, 2, 2_048),
            SummaryCase(200_000, 10, null, 5, 1_024),
            SummaryCase(200_000, 10, 512, 2, 512),
            SummaryCase(0, 10, null, 1, 4_096),
        )
        for (case in cases) {
            assertEquals(case.toString(), case.expected, CompactionBudget.summaryMaxOutputTokens(case.window, case.chars, case.cap, case.depth))
        }
    }

    @Test fun rateLimitsOutagesAndBadKeysMoveToTheNextModelWithoutSplitting() {
        for (error in listOf(LLMError.RateLimited(), LLMError.TransientError("503"), LLMError.InvalidApiKey())) {
            assertTrue(error.toString(), CompactionBudget.movesToNextModel(error))
            assertFalse(error.toString(), CompactionBudget.shouldSplitOnError(error))
        }
    }

    @Test fun offlineRejectionsAndCancellationStayOnThisModel() {
        val errors = listOf(
            LLMError.NetworkError(IOException("offline")), LLMError.ProviderError("too long"),
            LLMError.Cancelled(), CancellationException("stop"),
        )
        for (error in errors) assertFalse(error.toString(), CompactionBudget.movesToNextModel(error))
    }
}
