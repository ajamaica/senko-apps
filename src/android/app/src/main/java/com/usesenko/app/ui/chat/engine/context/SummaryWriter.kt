package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.ui.chat.COMPACT_MID_RUN_DETAILED_RESULTS
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.compactSummaryUserMessage
import com.usesenko.app.ui.chat.formatTranscriptForSummary
import java.util.concurrent.atomic.AtomicInteger

/**
 * Writes the summary of one compaction. A request the model fails on for a
 * reason a smaller request could fix is retried as two halves, each
 * summarised the same way, and the two summaries are joined. Bounded by a
 * call budget and a depth cap, so a model that keeps failing cannot hold the
 * chat for long.
 *
 * @param midRun the agent loop goes on right after this compaction.
 * @param calls the leaf calls made so far (shared with the progress shown).
 * @param beforeCall told the depth and number of each call before it is made.
 * @param ask makes one summary request for a user message at a depth and returns its text.
 */
internal class SummaryWriter(
    private val midRun: Boolean,
    private val calls: AtomicInteger,
    private val beforeCall: (depth: Int, number: Int) -> Unit,
    private val ask: suspend (userMessage: String, depth: Int) -> String,
) {

    suspend fun write(entries: List<LLMMessage>, previousSummary: String?): String =
        segment(entries, previousSummary, depth = 0, newest = true)

    /** [newest]: the segment ends the folded range, so its last results are given at length in a mid-run compaction. */
    private suspend fun segment(entries: List<LLMMessage>, previous: String?, depth: Int, newest: Boolean): String {
        try {
            return leaf(entries, previous, depth, newest)
        } catch (e: Exception) {
            if (!ChatViewModel.shouldSplitOnError(e) || entries.size < 2 || depth >= MAX_SPLIT_DEPTH) throw e
            // Both halves must fit the budget, or the split only adds slow failures.
            if (calls.get() + 2 > ChatViewModel.MAX_COMPACT_LLM_CALLS) throw e
            val middle = entries.size / 2
            val first = segment(entries.subList(0, middle), previous, depth + 1, newest = false)
            val second = segment(entries.subList(middle, entries.size), null, depth + 1, newest)
            return first + "\n\n" + second
        }
    }

    private suspend fun leaf(entries: List<LLMMessage>, previous: String?, depth: Int, newest: Boolean): String {
        // The call that would pass the budget is counted, then not sent.
        val number = calls.incrementAndGet()
        if (number > ChatViewModel.MAX_COMPACT_LLM_CALLS) {
            throw IllegalStateException("compaction exceeded its budget of ${ChatViewModel.MAX_COMPACT_LLM_CALLS} model calls")
        }
        beforeCall(depth, number)
        val transcript = formatTranscriptForSummary(entries, if (midRun && newest) COMPACT_MID_RUN_DETAILED_RESULTS else 0)
        return ask(compactSummaryUserMessage(framed(previous, transcript), midRun), depth)
    }

    companion object {
        /** No split below this depth. */
        const val MAX_SPLIT_DEPTH = 3

        /** The transcript with the summary it is merged into, when there is one. */
        fun framed(previousSummary: String?, transcript: String): String =
            if (previousSummary.isNullOrBlank()) {
                transcript
            } else {
                "Previous context summary:\n$previousSummary\n\nNew conversation to merge:\n$transcript"
            }
    }
}
