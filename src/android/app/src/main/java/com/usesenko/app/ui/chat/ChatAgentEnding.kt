package com.usesenko.app.ui.chat

import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.loop.IterationState
import com.usesenko.app.ui.chat.engine.loop.ReplyBlocks
import com.usesenko.app.ui.chat.engine.loop.ReplyEnd
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext

// How a run's bubble ends: the final iteration (no tool calls), the
// iteration limit, a mid-run compaction that continues in a new bubble, and a
// context nothing can relieve.

/**
 * The iteration asked for no tools, so the run ends: the bubble is committed
 * and the reply stored, then a cut-off reply is offered for resume, an empty
 * one gets a hint (or, once, a reminder and another iteration).
 */
internal suspend fun ChatViewModel.finishWithoutTools(run: AgentRunState, iteration: IterationState): IterationEnd {
    commitBubble(run, run.accumulatedText + iteration.text)
    persistAssistantTurn(
        buildTurnParts(run.blocks, iteration.start, run.inputs),
        iteration.lastUsage,
        iteration.reasoning(),
        ReplyBlocks.toolUseMeta(run.blocks),
    )

    val visible = ReplyEnd.hasVisibleContent(run.accumulatedText, run.blocks)
    val finish = iteration.finishReason
    if (ReplyEnd.isCutOff(finish, visible)) {
        AppLogger.warning(TAG, "[Loop] reply cut off without a finish reason; offering resume")
        withContext(Dispatchers.Main) { setInlineError(context.getString(R.string.chat_error_stream_dropped_partial)) }
        markLiveInterruption()
        _canResume.value = true
        return IterationEnd.RUN_OVER
    }
    if (ReplyEnd.isHintedEmpty(finish, visible)) {
        if (!run.emptyReplyReminderSent && ReplyEnd.remindAfterToolResult(agentHistory)) {
            AppLogger.info(TAG, "[Loop] empty reply after a tool result; reminding the model once")
            run.emptyReplyReminderSent = true
            return IterationEnd.NEXT
        }
        val hint = when (ReplyEnd.hint(run.emptyReplyReminderSent, iteration.lastUsage, effectiveContextWindowTokens())) {
            ReplyEnd.EmptyHint.AFTER_TOOL -> R.string.error_empty_response_after_tool
            ReplyEnd.EmptyHint.CONTEXT_LARGE -> R.string.error_empty_response_context_large
            ReplyEnd.EmptyHint.GENERIC -> R.string.error_empty_response_generic
        }
        withContext(Dispatchers.Main) { setInlineError(context.getString(hint)) }
    }
    if (iteration.index == 0) generateSessionTitleIfNeeded()
    return IterationEnd.RUN_OVER
}

/** The run used all its iterations and still had tool calls: the bubble ends resumable, with the limit error. */
internal suspend fun ChatViewModel.finishAtTurnLimit(run: AgentRunState) {
    AppLogger.warning(TAG, "[Loop] stopped after ${ChatViewModel.MAX_AGENT_TURNS} iterations")
    run.editor.hitTurnLimit = true
    val limit = ChatViewModel.MAX_AGENT_TURNS
    withContext(Dispatchers.Main) {
        updateAssistantMessage(run.bubbleId, run.accumulatedText, false, run.blocks, isAwaitingModelResponse = false)
        dropLiveState(run.bubbleId)
        setInlineError(context.resources.getQuantityString(R.plurals.chat_error_max_agent_turns, limit, limit))
        markLiveInterruption()
        _canResume.value = true
    }
}

/**
 * The guard compacted the history mid-run: the bubble so far is sealed (or
 * dropped when it shows nothing), and the run goes on in a new bubble below
 * the compaction's divider.
 */
internal suspend fun ChatViewModel.continueInNewBubble(run: AgentRunState) {
    val old = run.bubbleId
    val newId = withContext(Dispatchers.Main) {
        updateAssistantMessage(old, run.accumulatedText, false, run.blocks)
        val sealed = _messages.value.lastOrNull { it.id == old }
        if (sealed != null && sealed.content.isEmpty() && sealed.toolBlocks.isEmpty()) {
            _messages.update { list -> list.filterNot { it === sealed } }
        }
        val bubble = newReplyBubble(run.startThinkingLevel)
        _messages.update { it + bubble }
        dropLiveState(old)
        bubble.id
    }
    run.moveToBubble(newId)
}

/** Nothing can make the context fit: the bubble ends, a notice says why, and the run is resumable. */
internal suspend fun ChatViewModel.stopForFullContext(run: AgentRunState) {
    AppLogger.warning(TAG, "[Loop] context full and cannot be reduced; stopping resumable")
    withContext(Dispatchers.Main) {
        updateAssistantMessage(run.bubbleId, run.accumulatedText, false, run.blocks)
        dropLiveState(run.bubbleId)
    }
    appendSystemInfo(text = context.getString(R.string.chat_context_full_cannot_reduce), iconKind = "compact")
    markLiveInterruption()
    _canResume.value = true
}

/** Writes the bubble as it stands, no longer streaming (Main). */
internal suspend fun ChatViewModel.commitBubble(run: AgentRunState, text: String) {
    withContext(Dispatchers.Main) { updateAssistantMessage(run.bubbleId, text, false, run.blocks) }
}

/** Forgets the bubble's throttle state and its side-channel entry (Main only). */
private fun ChatViewModel.dropLiveState(id: String) {
    clearStreamFlushState(id)
    _streamingById.update { it - id }
}
