package com.usesenko.app.ui.chat

import androidx.lifecycle.viewModelScope
import com.usesenko.app.ui.chat.engine.lifecycle.StreamPublishRule
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

// A streaming reply reaches the screen through the `_streamingById` side
// channel at a throttled rate; the message list itself is written once, when
// the stream ends. Main thread only. Trailing publishes run on
// viewModelScope, so Stop does not cancel them: only the stream's end, a
// flush of all deltas, or clearing the flush state does.

/**
 * Publishes (or, when [isStreaming] is false, commits) the reply [id]: its
 * text, blocks and whether it waits for the model.
 */
internal fun ChatViewModel.updateAssistantMessage(
    id: String,
    content: String,
    isStreaming: Boolean,
    toolBlocks: List<AssistantBlock>,
    isAwaitingModelResponse: Boolean = false,
) {
    if (!isStreaming) {
        clearStreamFlushState(id)
        val sealedBlocks = toolBlocks.toList()
        replaceLastWithId(id) { it.copy(content = content, isStreaming = false, toolBlocks = sealedBlocks, isAwaitingModelResponse = isAwaitingModelResponse) }
        _streamingById.update { it - id }
        return
    }
    clearStaleError(id)
    val existing = streamFlushStates[id]
    val state = existing ?: ChatViewModel.StreamFlushState().also { streamFlushStates[id] = it }
    val now = streamClock()
    val sinceLast = now - state.lastFlushMs
    val interval = streamFlushThrottleMs(content.length)
    val publishImmediately = StreamPublishRule.publishNow(
        content = content,
        blocks = toolBlocks,
        awaiting = isAwaitingModelResponse,
        published = _streamingById.value[id],
        firstUpdate = existing == null,
        sinceLastPublishMs = sinceLast,
        lastPublishedLength = state.lastFlushedLen,
        intervalMs = interval,
    )
    if (publishImmediately) {
        state.trailingJob?.cancel()
        state.trailingJob = null
        state.pendingContent = null
        publishDelta(id, state, content, toolBlocks, isAwaitingModelResponse)
        return
    }
    state.pendingContent = content
    state.pendingBlocks = toolBlocks.toList()
    state.pendingAwaiting = isAwaitingModelResponse
    if (state.trailingJob?.isActive == true) return
    val wait = StreamPublishRule.trailingDelayMs(interval, sinceLast)
    state.trailingJob = viewModelScope.launch {
        delay(wait)
        val pending = state.pendingContent ?: return@launch
        state.pendingContent = null
        state.trailingJob = null
        publishDelta(id, state, pending, state.pendingBlocks, state.pendingAwaiting)
    }
}

private fun ChatViewModel.publishDelta(
    id: String,
    state: ChatViewModel.StreamFlushState,
    content: String,
    blocks: List<AssistantBlock>,
    awaiting: Boolean,
) {
    _streamingById.update { it + (id to StreamingDelta(content, blocks.toList(), awaiting)) }
    state.lastFlushMs = streamClock()
    state.lastFlushedLen = content.length
}

/** A reply streaming again clears the error its last bubble still shows. */
private fun ChatViewModel.clearStaleError(id: String) {
    val list = _messages.value
    val at = list.indexOfLast { it.id == id }
    if (at < 0 || list[at].error == null) return
    _messages.value = list.toMutableList().also { it[at] = it[at].copy(error = null) }
}

/** Rewrites the last message with [id]; the list is left as it is when there is none. */
private inline fun ChatViewModel.replaceLastWithId(id: String, change: (ChatMessage) -> ChatMessage) {
    val list = _messages.value
    val at = list.indexOfLast { it.id == id }
    if (at < 0) return
    _messages.value = list.toMutableList().also { it[at] = change(it[at]) }
}

/**
 * Writes every pending delta into its message and empties the side channel;
 * all trailing publishes are cancelled first.
 */
internal fun ChatViewModel.flushAllStreamingDeltas() {
    clearAllStreamFlushStates()
    val deltas = _streamingById.value
    if (deltas.isEmpty()) return
    val list = _messages.value
    val updated = list.toMutableList()
    for ((id, delta) in deltas) {
        val at = updated.indexOfLast { it.id == id }
        if (at < 0) continue
        updated[at] = updated[at].copy(
            content = delta.content,
            isStreaming = false,
            toolBlocks = delta.toolBlocks,
            isAwaitingModelResponse = delta.isAwaitingModelResponse,
        )
    }
    if (updated != list) _messages.value = updated
    _streamingById.value = emptyMap()
}
