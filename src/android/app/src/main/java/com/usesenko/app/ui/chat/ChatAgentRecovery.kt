package com.usesenko.app.ui.chat

import com.usesenko.app.R
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.ChatViewModel.Companion.AUTO_RETRY_DELAYS_SEC
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.lifecycle.ModelBinding
import com.usesenko.app.ui.chat.engine.loop.AttemptFailures
import com.usesenko.app.ui.chat.engine.loop.FallbackTrail
import com.usesenko.app.ui.chat.engine.loop.IterationState
import com.usesenko.app.ui.chat.engine.loop.ReplyBlocks
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

// A failed stream attempt: a context rejection hands over to the guard, a
// passing failure is retried on the same model after a countdown, and a
// rate limit, a server error (or anything, with the "always" strategy) moves
// to the group's next model. What is left is thrown to the run's caller.

/**
 * Streams the iteration until an attempt succeeds. False when the provider
 * rejected the context as too large: the iteration ends there and the next
 * one's guard check is forced. Throws what cannot be recovered.
 */
internal suspend fun ChatViewModel.streamWithRecovery(run: AgentRunState, iteration: IterationState): Boolean {
    while (true) {
        try {
            streamAttempt(run, iteration)
            break
        } catch (thrown: Exception) {
            val error = AttemptFailures.unwrap(thrown) ?: throw thrown
            if (AttemptFailures.isContextRejection(error)) {
                noteContextRejection(run)
                return false
            }
            if (AttemptFailures.isTransient(error) && iteration.retries < AttemptFailures.MAX_RETRIES) {
                retryAfterCountdown(run, iteration, error)
                continue
            }
            resetRetryCounters()
            withContext(Dispatchers.Main) { clearInlineError() }
            if (!AttemptFailures.fallsBack(error, run.strategy)) throw error
            if (run.fallbacks.isNotEmpty()) {
                switchToNextModel(run, iteration, error)
                continue
            }
            val unavailable = unavailableGroupMembers()
            if (run.fallbackTrail.isNotEmpty() || unavailable.isNotEmpty()) {
                throw LLMError.ProviderError(FallbackTrail.exhaustedDetail(run.fallbackTrail, unavailable, error))
            }
            throw error
        }
    }
    resetRetryCounters()
    return true
}

/** No retry is under way: the attempt number and its countdown read 0. */
private fun ChatViewModel.resetRetryCounters() {
    _autoRetryAttempt.value = 0
    _autoRetryCountdown.value = 0
}

/** The first rejection since the last tool round gets its rescue compaction; a later one ends the run. */
private fun noteContextRejection(run: AgentRunState) {
    val guard = run.guard
    if (!guard.recoveredRejection) {
        AppLogger.warning(TAG, "[Loop] context rejected by the provider; compacting before the next request")
        guard.recoveredRejection = true
    } else {
        AppLogger.warning(TAG, "[Loop] context rejected again after the rescue compaction")
        guard.rejectedAgain = true
    }
    run.forceContextCheck = true
}

/**
 * Waits out retry [IterationState.retries]'s delay with a visible countdown,
 * then clears the failed attempt from the bubble. A Stop during the wait
 * ends it; the countdown goes back to 0 either way.
 */
private suspend fun ChatViewModel.retryAfterCountdown(run: AgentRunState, iteration: IterationState, error: Throwable) {
    iteration.retries += 1
    val attempt = iteration.retries
    val seconds = AUTO_RETRY_DELAYS_SEC[attempt - 1]
    AppLogger.warning(TAG, "[Loop] attempt failed (${AttemptFailures.retryLabel(error)}); retry $attempt in ${seconds}s")
    _autoRetryAttempt.value = attempt
    val note = context.getString(R.string.chat_error_retrying, AttemptFailures.retryLabel(error), attempt, AUTO_RETRY_DELAYS_SEC.size)
    withContext(Dispatchers.Main) { setTransientInlineError(note) }
    try {
        for (left in seconds downTo 1) {
            _autoRetryCountdown.value = left
            delay(1_000L)
        }
    } finally {
        _autoRetryCountdown.value = 0
    }
    withContext(Dispatchers.Main) { clearInlineError() }
    if (run.blocks.size > iteration.start) {
        val failedText = iteration.text.toString()
        ReplyBlocks.truncate(run.blocks, iteration.start)
        publishBubbleText(run, run.accumulatedText + failedText)
    }
    iteration.forgetAttempt()
    iteration.resetGates()
}

/**
 * Hands the request to the group's next model: the view model's model,
 * entry and binding follow, the bubble notes the switch at its top, and the
 * failed attempt's blocks stay (spec known bug 3).
 */
private suspend fun ChatViewModel.switchToNextModel(run: AgentRunState, iteration: IterationState, error: Throwable) {
    val candidate = run.fallbacks.removeAt(0)
    val failed = run.provider
    val reason = AttemptFailures.fallbackReason(
        error,
        rateLimited = context.getString(R.string.chat_fallback_reason_rate_limited),
        noMessage = context.getString(R.string.filebrowser_error_title),
    )
    run.fallbackTrail += FallbackTrail.line(failed.model.displayName, reason)

    val next = candidate.provider
    run.provider = next
    currentProvider = next
    _modelName.value = next.model.displayName
    val entry = configEntry(candidate.entryId)
    if (entry != null) {
        _activeEntryId.value = entry.id
        currentModel = entry.model
        providerRepository.instance(entry.providerInstanceId)?.let { instance -> _providerName.value = providerLabel(instance, entry) }
    }
    if (next.model.id != failed.model.id) _fallbackTrigger.value += 1
    AppLogger.warning(TAG, "[Loop] falling back from ${failed.model.id} to ${next.model.id} (entry ${candidate.entryId}): $reason")
    if (entry != null) {
        val group = _selectedGroupId.value
        val binding = if (group != null) ModelBinding.Group(group, entry.id) else ModelBinding.Entry(entry.id)
        persistBinding(binding.toJson())
    }

    run.blocks.removeAll { it.kind == "info" }
    run.blocks.add(
        0,
        AssistantBlock(
            id = "fallback_info_${iteration.index}",
            kind = "info",
            content = FallbackTrail.switchedNote(
                run.fallbackTrail,
                context.getString(R.string.chat_fallback_switched_to, next.model.displayName),
            ),
            toolStatus = ToolBlockStatus.SUCCESS,
            toolTitle = FallbackTrail.NOTE_TITLE,
        ),
    )
    publishBubbleText(run, run.accumulatedText + iteration.text)
    iteration.forgetAttempt()
}
