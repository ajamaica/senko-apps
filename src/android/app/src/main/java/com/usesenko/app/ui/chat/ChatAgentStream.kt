package com.usesenko.app.ui.chat

import android.os.SystemClock
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.anthropic.AnthropicProvider
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG_STREAM
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TOOL_INPUT_CHUNK_RING_MAX
import com.usesenko.app.ui.chat.core.ContextMeasure
import com.usesenko.app.ui.chat.engine.loop.CompletedCall
import com.usesenko.app.ui.chat.engine.loop.IterationState
import com.usesenko.app.ui.chat.engine.loop.ReplyBlocks
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.yield

// One stream attempt: the request, then each chunk in order. A chunk's
// publish finishes before the next chunk is taken. The bubble shows the
// run's earlier text plus this iteration's, and the run's blocks.

/** Partial-response checkpoints of the run record are at least this far apart. */
private const val CHECKPOINT_INTERVAL_MS = 2_000L

/** Sends this iteration's request on the run's current provider and handles its stream to the end. */
internal suspend fun ChatViewModel.streamAttempt(run: AgentRunState, iteration: IterationState) {
    val provider = run.provider
    (provider as? AnthropicProvider)?.enhancedCache = _enhancedCacheEnabled.value
    val level = if (currentModelSupportsReasoning) _thinkingLevel.value else ThinkingLevel.OFF
    val messages = applyRequestImageBudget(requestHistory())
    val flow = provider.streamMessage(
        messages,
        run.systemPrompt,
        dynamicMaxTokens(provider, run.guard.reportedContextTokens),
        tools = agentTools(run.editor),
        thinkingLevel = level,
    )
    try {
        flow.collect { chunk -> onChunk(run, iteration, chunk) }
    } finally {
        ReplyBlocks.flushOpenText(run.blocks, iteration.openText)
    }
    if (iteration.publishedLength < iteration.text.length) publishBubble(run, iteration)
    iteration.resetGates()
}

private suspend fun ChatViewModel.onChunk(run: AgentRunState, iteration: IterationState, chunk: LLMStreamChunk) {
    when (chunk) {
        is LLMStreamChunk.ThinkingDelta -> {
            iteration.thinking.append(chunk.text)
            ReplyBlocks.showThinking(run.blocks, iteration.index, iteration.thinking.toString())
            publishBubble(run, iteration)
        }
        is LLMStreamChunk.ReasoningContent -> iteration.reasoningBlob = chunk.content
        is LLMStreamChunk.Text -> onText(run, iteration, chunk.text)
        is LLMStreamChunk.ToolUseStart -> onToolStart(run, iteration, chunk)
        is LLMStreamChunk.ToolInputDelta -> onToolInput(run, iteration, chunk)
        is LLMStreamChunk.ToolCallComplete -> onToolComplete(run, iteration, chunk)
        is LLMStreamChunk.Usage -> {
            iteration.lastUsage = chunk.usage
            // A usage without counts leaves the reported context as it was (P13).
            IterationState.reportedContext(chunk.usage).takeIf { it > 0 }?.let { run.guard.reportedContextTokens = it }
            val reported = run.guard.reportedContextTokens
            if (reported > 0) {
                _lastTurnContextTokens.value = reported
                val estimated = run.guard.requestEstimate
                if (estimated > 0) contextReading = ContextMeasure.Reading(reported, estimated)
            }
        }
        is LLMStreamChunk.Finished -> iteration.finishReason = chunk.stopReason
        LLMStreamChunk.Started, is LLMStreamChunk.MediaAttachment -> Unit
    }
}

private suspend fun ChatViewModel.onText(run: AgentRunState, iteration: IterationState, delta: String) {
    if (!run.readAloudStopped) {
        run.readAloudStopped = true
        _stopStaleReadAloud.tryEmit(Unit)
    }
    ReplyBlocks.finishThinking(run.blocks, iteration.index)
    iteration.text.append(delta)
    ReplyBlocks.appendText(
        run.blocks, iteration.index, iteration.start, iteration.openText, delta, run.provider.streamTextIsMonolithic,
    )
    checkpointPartial(run, iteration)
    val now = streamClock()
    val length = iteration.text.length
    if (iteration.textGate.opens(now, length, length - iteration.publishedLength, delta.contains('\n'))) {
        iteration.textGate.published(now)
        publishBubble(run, iteration)
    }
}

private suspend fun ChatViewModel.onToolStart(run: AgentRunState, iteration: IterationState, chunk: LLMStreamChunk.ToolUseStart) {
    val renamed = iteration.ids.start(chunk.id)
    if (renamed.repeated) AppLogger.warning(TAG_STREAM, "[Loop] tool call id ${chunk.id} started again; renamed ${renamed.id}")
    ReplyBlocks.finishThinking(run.blocks, iteration.index)
    if (iteration.text.isNotEmpty() && iteration.publishedLength < iteration.text.length) {
        iteration.textGate.published(streamClock())
        publishBubble(run, iteration)
        yield()
    }
    iteration.inputGate.reset()
    val added = ReplyBlocks.startTool(run.blocks, renamed.id, chunk.name, friendlyToolTitle(chunk.name), System.currentTimeMillis())
    if (added) publishBubble(run, iteration)
}

private suspend fun ChatViewModel.onToolInput(run: AgentRunState, iteration: IterationState, chunk: LLMStreamChunk.ToolInputDelta) {
    val id = iteration.ids.inputTarget(chunk.id)
    run.rememberInput(id, chunk.accumulated, TOOL_INPUT_CHUNK_RING_MAX)
    val partialTitle = extractPartialStringValue("tool_title", chunk.accumulated)
    if (!ReplyBlocks.showInput(run.blocks, id, chunk.accumulated, partialTitle, ::friendlyToolTitle)) return
    val toolName = run.blocks[ReplyBlocks.indexOf(run.blocks, id)].toolName
    val now = streamClock()
    if (iteration.inputGate.opens(now, toolName)) {
        iteration.inputGate.published(now, toolName)
        publishBubble(run, iteration)
    }
}

private suspend fun ChatViewModel.onToolComplete(run: AgentRunState, iteration: IterationState, chunk: LLMStreamChunk.ToolCallComplete) {
    val renamed = iteration.ids.complete(chunk.id)
    if (renamed.repeated) AppLogger.warning(TAG_STREAM, "[Loop] tool call id ${chunk.id} completed again; renamed ${renamed.id}")
    iteration.calls += CompletedCall(renamed.id, chunk.name, chunk.args, chunk.thoughtSignature)
    val shown = ReplyBlocks.completeTool(run.blocks, renamed.id, chunk.name, chunk.args, chunk.thoughtSignature, ::friendlyToolTitle)
    if (shown) publishBubble(run, iteration)
}

/**
 * Writes the bubble's text to the chat's current run record once two seconds
 * have passed since the iteration began or since the last write.
 */
private fun ChatViewModel.checkpointPartial(run: AgentRunState, iteration: IterationState) {
    val now = SystemClock.elapsedRealtime()
    if (now - iteration.lastCheckpointAt < CHECKPOINT_INTERVAL_MS) return
    iteration.lastCheckpointAt = now
    activeRunJournal?.checkpoint(run.accumulatedText + iteration.text)
}

/** Publishes the bubble: the run's text so far plus [iteration]'s, and the run's blocks (Main). */
internal suspend fun ChatViewModel.publishBubble(run: AgentRunState, iteration: IterationState) {
    ReplyBlocks.flushOpenText(run.blocks, iteration.openText)
    iteration.publishedLength = iteration.text.length
    publishBubbleText(run, run.accumulatedText + iteration.text)
}

/** Publishes the bubble with [text] and the run's blocks (Main). */
internal suspend fun ChatViewModel.publishBubbleText(run: AgentRunState, text: String, awaitingModel: Boolean = false) {
    withContext(Dispatchers.Main) {
        updateAssistantMessage(run.bubbleId, text, true, run.blocks, isAwaitingModelResponse = awaitingModel)
    }
}
