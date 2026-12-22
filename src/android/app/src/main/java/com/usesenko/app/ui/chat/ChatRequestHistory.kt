package com.usesenko.app.ui.chat

import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.data.AutoCompactPrefs
import com.usesenko.app.data.BPETokenizer
import com.usesenko.app.data.ContextPolicy
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.ImageBudget
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.core.ContextMeasure
import com.usesenko.app.ui.chat.engine.context.HistoryTokens
import com.usesenko.app.ui.chat.engine.context.RequestImages
import com.usesenko.app.ui.chat.engine.context.RequestView
import com.usesenko.app.ui.chat.engine.context.ToolPairing
import java.io.File

// What each request carries and how big it is: the history under the compact
// marker, its pairing repair, the image budget, the context estimate, the
// output budget and the pre-send threshold check. All synchronous, on the
// caller's thread.

/** Summary text used to size a compaction the chat has no summary for yet. */
private const val PROJECTED_SUMMARY = "(summary)"

/** Tokens of [history] as the context estimate counts them; [imageTokens] prices each image. */
internal fun estimateHistoryTokens(history: List<LLMMessage>, imageTokens: (ByteArray) -> Int): Int =
    HistoryTokens.estimate(history, imageTokens)

/** The request history under the current marker, without the pairing repair. */
private fun ChatViewModel.markerView(): List<LLMMessage> = RequestView.build(
    agentHistory.toList(), _cachedLatestMarker, _compactSummary.value, { effectiveContextWindowTokens() }, BPETokenizer::countImageTokens,
)

/** The history a model request carries: the marker's view with tool calls and results paired. Always a new list. */
internal fun ChatViewModel.effectiveAgentHistory(): List<LLMMessage> {
    val view = markerView()
    val repaired = ToolPairing.repairRequest(view)
    if (repaired !== view) AppLogger.warning(TAG, "[Context] request repaired: ${view.size} → ${repaired.size} messages, unpaired tool calls or results")
    return repaired
}

/** Pairs tool calls and results in the history itself, before a model call. */
internal fun ChatViewModel.sanitizeAgentHistory() {
    val sanitized = ToolPairing.sanitize(agentHistory)
    if (sanitized.size == agentHistory.size && sanitized.indices.all { sanitized[it] === agentHistory[it] }) return
    AppLogger.warning(TAG, "[Context] history repaired before the call: ${agentHistory.size} → ${sanitized.size} entries (placeholder results added or orphan results removed)")
    agentHistory.clear()
    agentHistory.addAll(sanitized)
}

/** The next request's tokens: the marker's view of the history plus the prompt and tool schemas. */
internal fun ChatViewModel.estimateContextTokens(): Int =
    estimateHistoryTokens(markerView(), BPETokenizer::countImageTokens) + requestOverheadTokens

/** [estimateContextTokens] corrected by the provider's last count. */
internal fun ChatViewModel.measuredContextTokens(): Int = ContextMeasure.measured(estimateContextTokens(), contextReading)

/** The request's images within the request budget; [messages] itself when nothing has to go. */
internal fun ChatViewModel.applyRequestImageBudget(messages: List<LLMMessage>): List<LLMMessage> {
    val managed = providerRepository.config.value.modelEntries.find { it.id == _activeEntryId.value }?.providerInstanceId == SenkoApiClient.INSTANCE_ID
    val outcome = RequestImages.apply(messages, if (managed) ImageBudget.MAX_SENKO_REQUEST_BYTES else ImageBudget.MAX_REQUEST_BYTES) { bytes, mime ->
        ImageBudget.ensureSpillover(File(context.filesDir, "senko-sessions/$activeSessionId/attachments"), bytes, mime)
    }
    val plan = outcome.plan ?: return messages
    _requestBudgetEvent.tryEmit(plan)
    AppLogger.info(TAG, "[ImageBudget] request: ${plan.droppedCount} of ${plan.totalCount} images elided, ${plan.keptBytes}B kept, ${plan.elidedBytes}B elided")
    return outcome.messages
}

/**
 * `max_tokens` for a request: the model's output cap, within what its own
 * window leaves after the prompt (the larger of the provider's last count
 * and the measured estimate).
 */
internal fun ChatViewModel.dynamicMaxTokens(provider: LLMProvider, lastContextTokens: Int = 0): Int {
    val model = currentModel ?: return minOf(ChatViewModel.GLOBAL_MAX_TOKENS_CEILING, provider.defaultMaxOutputTokens)
    val cap = minOf(ChatViewModel.GLOBAL_MAX_TOKENS_CEILING, provider.effectiveMaxOutputTokens(model))
    val window = model.contextWindowTokens
    var prompt = 0
    val maxTokens = OutputTokenBudget.maxTokens(cap, window) {
        prompt = maxOf(lastContextTokens, measuredContextTokens())
        prompt
    }
    if (maxTokens < cap) AppLogger.info(TAG, "[Context] max_tokens $maxTokens (cap $cap, window $window, prompt ~$prompt)")
    return maxTokens
}

/** What a send does about the context: go, compact first, or ask. Decides only; [sendMessage] acts. */
internal fun ChatViewModel.checkContextBeforeSend(): ChatViewModel.PreSendContextAction {
    val window = effectiveContextWindowTokens() ?: return ChatViewModel.PreSendContextAction.PROCEED
    val tokens = measuredContextTokens()
    if (tokens <= 0) return ChatViewModel.PreSendContextAction.PROCEED
    val policy = ContextPolicy.forContextWindow(window)
    if (policy.check(tokens) != ContextPolicy.CheckResult.NEEDS_COMPACT) return ChatViewModel.PreSendContextAction.PROCEED
    if (!compactionCanRelieve()) {
        AppLogger.info(TAG, "[Context] pre-send: $tokens of $window, compaction could not bring it under ${policy.compactThreshold}; sending as is")
        return ChatViewModel.PreSendContextAction.PROCEED
    }
    val action = if (AutoCompactPrefs.isEnabled()) ChatViewModel.PreSendContextAction.COMPACT_THEN_SEND else ChatViewModel.PreSendContextAction.ASK_USER
    AppLogger.info(TAG, "[Context] pre-send: $tokens of $window reaches ${policy.compactThreshold}: $action")
    return action
}

/**
 * Whether compacting now could bring the request under the compact line:
 * the request a version 2 marker on the last stored entry would leave
 * (with the current summary, or a placeholder for one), measured.
 */
internal fun ChatViewModel.compactionCanRelieve(): Boolean {
    val window = effectiveContextWindowTokens() ?: return true
    val line = ContextPolicy.forContextWindow(window).compactThreshold
    if (line <= 0) return true
    val history = agentHistory.toList()
    val anchor = history.indexOfLast { !it.dbMessageId.isNullOrEmpty() }
    if (anchor < 0) return true
    val summary = _compactSummary.value?.takeIf { it.isNotBlank() } ?: PROJECTED_SUMMARY
    val projected = RequestView.underAnchor(history, anchor, summary, { window }, BPETokenizer::countImageTokens)
    val estimate = estimateHistoryTokens(projected, BPETokenizer::countImageTokens) + requestOverheadTokens
    return ContextMeasure.measured(estimate, contextReading) < line
}
