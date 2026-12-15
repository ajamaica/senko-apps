package com.usesenko.app.ui.chat

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.loop.IterationState
import com.usesenko.app.ui.chat.engine.loop.ReplyBlocks

// After an iteration that asked for tools: the calls run one after another
// (ChatAgentToolCall.kt), then the round is shown, stored and added to the
// history, and prompts queued meanwhile start a new turn.

/** Runs the iteration's calls in completion order, then stores the round. */
internal suspend fun ChatViewModel.runToolRound(run: AgentRunState, iteration: IterationState) {
    run.accumulatedText += iteration.text
    val meta = ReplyBlocks.toolUseMeta(run.blocks)
    val preview = buildTurnParts(run.blocks, iteration.start, run.inputs)
    if (preview.isNotEmpty()) {
        chatRepository.updateSessionPreview(realSessionId.ifEmpty { sessionId }, buildAssistantPartsJson(preview, meta))
    }

    val results = mutableListOf<AgentContentPart>()
    for (call in iteration.calls) results += runToolCall(run, call)

    publishBubbleText(run, run.accumulatedText, awaitingModel = true)

    val rowId = persistAssistantTurn(
        buildTurnParts(run.blocks, iteration.start, run.inputs),
        iteration.lastUsage,
        iteration.reasoning(),
        ReplyBlocks.toolUseMeta(run.blocks),
    )
    val resultsRowId = persistToolResultMessage(results)
    if (rowId != null) {
        val at = agentHistory.indexOfLast { it.role == LLMMessage.Role.ASSISTANT && it.dbMessageId == null }
        if (at >= 0) agentHistory[at] = agentHistory[at].copy(dbMessageId = rowId)
    }
    agentHistory += LLMMessage(role = LLMMessage.Role.USER, content = "", contentParts = results, dbMessageId = resultsRowId)
    run.guard.toolRoundStored()

    if (iteration.index == 0) generateSessionTitleIfNeeded()
    injectQueuedPrompts(run)
}

/** Prompts queued during the round become a new turn; the run continues in that turn's bubble. */
private suspend fun ChatViewModel.injectQueuedPrompts(run: AgentRunState) {
    if (_promptQueue.value.isEmpty()) return
    val injected = try {
        injectQueuedPromptsAsNewTurn(
            finishedAssistantId = run.bubbleId,
            finishedAccumulatedText = run.accumulatedText,
            finishedAllToolBlocks = run.blocks,
        )
    } catch (e: Exception) {
        AppLogger.warning(TAG, "[Loop] injecting queued prompts failed: ${e.message}")
        null
    } ?: return
    run.moveToBubble(injected.newAssistantId)
    _canResume.value = false
}
